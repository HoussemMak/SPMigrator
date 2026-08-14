#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Trois défauts de journalisation, dont un qui vidait le mode le plus utile.

    `Add-Content` est une cmdlet : elle est soumise à ShouldProcess. Sous -WhatIf,
    elle n'écrivait NI journal NI état, annonçait « What if: Performing the
    operation "Add Content" » à chaque ligne, et `Get-SPMigrationReport` échouait
    ensuite sur « Fichier d'état introuvable ». Le mode conçu pour éprouver sans
    risque était le seul à ne laisser aucune trace exploitable.

    S'y ajoutaient un journal partagé entre exécutions — le rapport additionnait
    le throttling de toutes — et des compteurs jamais remis à zéro.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    $script:Module = Get-Module SPMigrator

    function New-TempPath {
        param([string]$Extension = 'log')
        Join-Path ([System.IO.Path]::GetTempPath()) "spm-journal-$([guid]::NewGuid()).$Extension"
    }
}

Describe 'Journaliser sous simulation' {

    AfterEach { Set-SPMConfiguration -LogPath '' -JsonLogPath '' -ConsoleOutput $false }

    It 'ECRIT le journal alors que -WhatIf est actif' {
        $chemin = New-TempPath
        Set-SPMConfiguration -LogPath $chemin -ConsoleOutput $false
        try {
            $WhatIfPreference = $true
            Write-SPMLog -Level INFO -Operation 'test' -Message 'sous simulation'
            $WhatIfPreference = $false

            Test-Path -LiteralPath $chemin | Should -BeTrue
            (Get-Content -LiteralPath $chemin -Raw) | Should -BeLike '*sous simulation*'
        }
        finally { if (Test-Path $chemin) { Remove-Item $chemin -Force } }
    }

    It 'n''annonce aucun « What if » : journaliser n''est pas une ecriture metier' {
        $chemin = New-TempPath
        Set-SPMConfiguration -LogPath $chemin -ConsoleOutput $false
        try {
            $WhatIfPreference = $true
            $sortie = Write-SPMLog -Level INFO -Operation 'test' -Message 'silencieux' 3>&1 6>&1 | Out-String
            $WhatIfPreference = $false

            $sortie | Should -Not -BeLike '*What if*'
        }
        finally { if (Test-Path $chemin) { Remove-Item $chemin -Force } }
    }

    It 'ecrit l''etat sous simulation, sans quoi le rapport n''a rien a relire' {
        $chemin = New-TempPath 'ndjson'
        try {
            $WhatIfPreference = $true
            & $script:Module { param($p)
                Initialize-SPMState -Path $p | Out-Null
                Write-SPMStateRecord -Key 'k1' -Status Completed -SourceUrl '/a' -TargetUrl '/b'
            } $chemin
            $WhatIfPreference = $false

            Test-Path -LiteralPath $chemin | Should -BeTrue
            $r = Get-Content -LiteralPath $chemin -Raw | ConvertFrom-Json
            $r.status | Should -Be 'Completed'
        }
        finally { if (Test-Path $chemin) { Remove-Item $chemin -Force } }
    }
}

Describe 'runId — un journal peut porter plusieurs executions' {

    It 'inscrit un identifiant d''execution dans chaque enregistrement d''etat' {
        $chemin = New-TempPath 'ndjson'
        try {
            & $script:Module { param($p)
                Initialize-SPMState -Path $p | Out-Null
                Write-SPMStateRecord -Key 'k1' -Status Completed -SourceUrl '/a' -TargetUrl '/b'
            } $chemin

            $r = Get-Content -LiteralPath $chemin -Raw | ConvertFrom-Json
            $r.runId | Should -Not -BeNullOrEmpty
        }
        finally { if (Test-Path $chemin) { Remove-Item $chemin -Force } }
    }

    It 'change d''identifiant et remet les compteurs a zero a chaque execution' {
        & $script:Module {
            $premier = New-SPMRunId
            $script:SPMStats.Retries = 7
            $second = New-SPMRunId
            [pscustomobject]@{ Premier = $premier; Second = $second; Reprises = (Get-SPMStatistics).Retries }
        } | ForEach-Object {
            # Deux migrations dans une meme session partageaient leurs
            # statistiques : la seconde heritait des reprises de la premiere.
            $_.Premier | Should -Not -Be $_.Second
            $_.Reprises | Should -Be 0
        }
    }

    It 'n''attribue pas a cette execution le throttling d''une autre' {
        $etat = New-TempPath 'ndjson'
        $journal = New-TempPath 'ndjson'
        try {
            @(
                @{ ts = '2026-08-14T10:00:00'; runId = 'RUN-A'; key = 'k'; status = 'Completed'; sourceUrl = '/a'; targetUrl = '/b'; durationMs = 100 }
            ) | ForEach-Object { $_ | ConvertTo-Json -Compress } | Set-Content -LiteralPath $etat -Encoding utf8

            @(
                @{ ts = '2026-08-14T10:00:00'; runId = 'RUN-A'; throttled = $true; delayMs = 1000 }
                @{ ts = '2026-08-14T09:00:00'; runId = 'RUN-VIEUX'; throttled = $true; delayMs = 60000 }
                @{ ts = '2026-08-14T08:00:00'; runId = 'RUN-VIEUX'; throttled = $true; delayMs = 60000 }
            ) | ForEach-Object { $_ | ConvertTo-Json -Compress } | Set-Content -LiteralPath $journal -Encoding utf8

            $rapport = Get-SPMigrationReport -StatePath $etat -LogPath $journal

            $rapport.Throttling.Events | Should -Be 1
            $rapport.Throttling.WaitedSec | Should -Be 1
            # Ce qui est ecarte est COMPTE, jamais silencieusement perdu.
            $rapport.Throttling.OtherRunEvents | Should -Be 2
        }
        finally { foreach ($f in $etat, $journal) { if (Test-Path $f) { Remove-Item $f -Force } } }
    }
}
