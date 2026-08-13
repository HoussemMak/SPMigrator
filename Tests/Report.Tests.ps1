#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Le rapport dérive du fichier d'état : il dit ce que le moteur CROIT avoir
    fait. C'est acceptable, à condition qu'il ne présente pas une absence de
    mesure comme une mesure. Trois travers réels, corrigés ici :

      * « Durée moyenne : 0,0 s » quand rien n'a été chronométré, ce qui se lit
        comme un transfert instantané ;
      * une carte « Échecs » VERTE dès Failed = 0, y compris sur zéro unité
        terminée — un bilan tout vert sur une destination vide ;
      * des unités restées « Running » ou « Submitted » comptées nulle part.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false

    function New-StateFile {
        param([object[]]$Records)
        $path = Join-Path ([System.IO.Path]::GetTempPath()) "spm-state-$([guid]::NewGuid()).ndjson"
        $Records | ForEach-Object { $_ | ConvertTo-Json -Compress } | Set-Content -LiteralPath $path -Encoding utf8
        $path
    }
}

Describe 'Get-SPMigrationReport — ne pas confondre « rien » et « zéro »' {

    It 'signale que RIEN n''a été transféré plutôt que 0 échec' {
        $state = New-StateFile @(
            @{ ts = '2026-08-13T10:00:00'; key = 'a'; status = 'Skipped'; sourceUrl = '/a'; targetUrl = '/b' }
            @{ ts = '2026-08-13T10:00:01'; key = 'c'; status = 'Skipped'; sourceUrl = '/c'; targetUrl = '/d' }
        )
        try {
            $r = Get-SPMigrationReport -StatePath $state

            $r.Failed | Should -Be 0
            $r.NothingTransferred | Should -BeTrue
            ($r.Alerts -join ' ') | Should -BeLike "*RIEN N'A ÉTÉ TRANSFÉRÉ*"
        }
        finally { Remove-Item -LiteralPath $state -Force }
    }

    It 'rend « non mesuré » et non 0 quand aucune durée n''a été relevée' {
        $state = New-StateFile @(
            @{ ts = '2026-08-13T10:00:00'; key = 'a'; status = 'Completed'; sourceUrl = '/a'; targetUrl = '/b' }
        )
        try {
            $r = Get-SPMigrationReport -StatePath $state

            $r.AvgDurationMs | Should -BeNullOrEmpty
            $r.MaxDurationMs | Should -BeNullOrEmpty
            $r.MeasuredUnits | Should -Be 0
            $r.NothingTransferred | Should -BeFalse
        }
        finally { Remove-Item -LiteralPath $state -Force }
    }

    It 'compte les unités SOUMISES à part : acceptées n''est pas exécutées' {
        $state = New-StateFile @(
            @{ ts = '2026-08-13T10:00:00'; key = 'a'; status = 'Submitted'; sourceUrl = '/a'; targetUrl = '/b'; jobId = 'J1' }
        )
        try {
            $r = Get-SPMigrationReport -StatePath $state

            $r.Submitted | Should -Be 1
            $r.Completed | Should -Be 0
            ($r.Alerts -join ' ') | Should -BeLike '*SOUMIS*'
        }
        finally { Remove-Item -LiteralPath $state -Force }
    }

    It 'dénonce une exécution interrompue, unités restées en cours' {
        $state = New-StateFile @(
            @{ ts = '2026-08-13T10:00:00'; key = 'a'; status = 'Completed'; sourceUrl = '/a'; targetUrl = '/b'; durationMs = 1200 }
            @{ ts = '2026-08-13T10:00:05'; key = 'b'; status = 'Running'; sourceUrl = '/c'; targetUrl = '/d' }
        )
        try {
            $r = Get-SPMigrationReport -StatePath $state

            $r.Running | Should -Be 1
            $r.AvgDurationMs | Should -Be 1200
            ($r.Alerts -join ' ') | Should -BeLike '*interrompue*'
        }
        finally { Remove-Item -LiteralPath $state -Force }
    }

    It 'ne pose aucune réserve sur une exécution complète et mesurée' {
        $state = New-StateFile @(
            @{ ts = '2026-08-13T10:00:00'; key = 'a'; status = 'Completed'; sourceUrl = '/a'; targetUrl = '/b'; durationMs = 900 }
            @{ ts = '2026-08-13T10:00:02'; key = 'b'; status = 'Completed'; sourceUrl = '/c'; targetUrl = '/d'; durationMs = 1100 }
        )
        try {
            $r = Get-SPMigrationReport -StatePath $state

            $r.Alerts.Count | Should -Be 0
            $r.SuccessRate | Should -Be 100
            $r.MeasuredUnits | Should -Be 2
        }
        finally { Remove-Item -LiteralPath $state -Force }
    }
}

Describe 'Rapport HTML — le bandeau prime sur les cartes' {

    It 'écrit le bandeau de réserves et une carte Échecs ROUGE sur zéro transfert' {
        $state = New-StateFile @(
            @{ ts = '2026-08-13T10:00:00'; key = 'a'; status = 'Skipped'; sourceUrl = '/a'; targetUrl = '/b' }
        )
        $html = Join-Path ([System.IO.Path]::GetTempPath()) "spm-report-$([guid]::NewGuid()).html"
        try {
            Get-SPMigrationReport -StatePath $state -HtmlPath $html | Out-Null
            $contenu = Get-Content -LiteralPath $html -Raw

            # Le texte des réserves passe par HtmlEncode : les accents y sont
            # des entités. On vérifie donc le libellé du bandeau, qui est
            # littéral, et la trace non ambiguë de l'alerte.
            $contenu | Should -BeLike '*Ce rapport doit être lu avec ces réserves*'
            $contenu | Should -BeLike '*RIEN N&#39;A*TRANSF*'
            $contenu | Should -BeLike '*non mesuré*'
            # La carte Échecs ne peut pas être verte ici.
            $contenu | Should -BeLike "*aucun — mais rien n'a abouti*"
            $contenu | Should -Not -BeLike '*<div class="value" style="color:#1a7f37">0</div>*'
        }
        finally {
            Remove-Item -LiteralPath $state -Force
            Remove-Item -LiteralPath $html -Force -ErrorAction SilentlyContinue
        }
    }
}
