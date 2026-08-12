#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false

    $script:TempDir = Join-Path ([System.IO.Path]::GetTempPath()) "spm-tests-$([guid]::NewGuid().ToString('N').Substring(0,8))"
    New-Item -ItemType Directory -Path $script:TempDir -Force | Out-Null

    function New-TestPlanFile {
        param([hashtable]$Plan, [string]$Name = 'plan.json')
        $path = Join-Path $script:TempDir $Name
        $Plan | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $path -Encoding utf8
        $path
    }
}

AfterAll {
    if ($script:TempDir -and (Test-Path $script:TempDir)) {
        Remove-Item -LiteralPath $script:TempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe 'New-SPMigrationPlan' {

    It 'charge un plan minimal valide' {
        $path = New-TestPlanFile @{
            source = @{ type = 'sharepoint'; url = 'https://contoso.sharepoint.com/sites/A/Documents' }
            destination = @{ url = 'https://contoso.sharepoint.com/sites/B/Documents' }
            auth = @{ mode = 'interactive'; clientId = '11111111-1111-1111-1111-111111111111' }
        }
        $plan = New-SPMigrationPlan -Path $path
        $plan.Source.Type | Should -Be 'sharepoint'
        $plan.Destination.Url | Should -Be 'https://contoso.sharepoint.com/sites/B/Documents'
    }

    It 'applique les valeurs par défaut des options' {
        $path = New-TestPlanFile @{
            source = @{ url = 'https://contoso.sharepoint.com/sites/A/Documents' }
            destination = @{ url = 'https://contoso.sharepoint.com/sites/B/Documents' }
            auth = @{ mode = 'interactive'; clientId = 'x' }
        } 'defaults.json'
        $plan = New-SPMigrationPlan -Path $path
        $plan.Options.preserveVersions | Should -BeTrue
        $plan.Options.incremental | Should -BeFalse
        $plan.Throttle.maxRetries | Should -Be 6
        $plan.Validation.maxUrlLength | Should -Be 400
    }

    It 'refuse un plan sans destination' {
        $path = New-TestPlanFile @{ source = @{ url = 'https://x/sites/A' } } 'nodest.json'
        { New-SPMigrationPlan -Path $path } | Should -Throw '*destination*'
    }

    It 'refuse le mode interactif sans clientId' {
        $path = New-TestPlanFile @{
            source = @{ url = 'https://contoso.sharepoint.com/sites/A' }
            destination = @{ url = 'https://contoso.sharepoint.com/sites/B' }
            auth = @{ mode = 'interactive' }
        } 'noclient.json'
        { New-SPMigrationPlan -Path $path } | Should -Throw '*clientId*'
    }

    It 'refuse le mode certificate sans empreinte ni chemin de certificat' {
        $path = New-TestPlanFile @{
            source = @{ url = 'https://contoso.sharepoint.com/sites/A' }
            destination = @{ url = 'https://contoso.sharepoint.com/sites/B' }
            auth = @{ mode = 'certificate'; clientId = 'x'; tenant = 'contoso.onmicrosoft.com' }
        } 'nocert.json'
        { New-SPMigrationPlan -Path $path } | Should -Throw '*thumbprint*'
    }

    It 'refuse fileshare sans chemin source' {
        $path = New-TestPlanFile @{
            source = @{ type = 'fileshare' }
            destination = @{ url = 'https://contoso.sharepoint.com/sites/B' }
            auth = @{ mode = 'interactive'; clientId = 'x' }
        } 'nopath.json'
        { New-SPMigrationPlan -Path $path } | Should -Throw '*source.path*'
    }

    It 'résout les variables d''environnement' {
        $env:SPM_TEST_CLIENT = 'abc-123'
        try {
            $path = New-TestPlanFile @{
                source = @{ url = 'https://contoso.sharepoint.com/sites/A' }
                destination = @{ url = 'https://contoso.sharepoint.com/sites/B' }
                auth = @{ mode = 'interactive'; clientId = '${SPM_TEST_CLIENT}' }
            } 'envvar.json'
            (New-SPMigrationPlan -Path $path).Auth.ClientId | Should -Be 'abc-123'
        }
        finally { Remove-Item Env:SPM_TEST_CLIENT -ErrorAction SilentlyContinue }
    }

    It 'échoue explicitement si une variable référencée est absente' {
        $path = New-TestPlanFile @{
            source = @{ url = 'https://contoso.sharepoint.com/sites/A' }
            destination = @{ url = 'https://contoso.sharepoint.com/sites/B' }
            auth = @{ mode = 'interactive'; clientId = '${SPM_TEST_ABSENTE}' }
        } 'missingenv.json'
        { New-SPMigrationPlan -Path $path } | Should -Throw '*SPM_TEST_ABSENTE*'
    }

    It 'refuse une extension de fichier inconnue' {
        $path = Join-Path $script:TempDir 'plan.txt'
        'peu importe' | Set-Content -LiteralPath $path
        { New-SPMigrationPlan -Path $path } | Should -Throw '*non prise en charge*'
    }
}

Describe 'Test-SPMigrationPlan (hors ligne)' {

    BeforeAll {
        $script:BasePlan = New-SPMigrationPlan -InputObject @{
            source = @{ type = 'sharepoint'; url = 'https://contoso.sharepoint.com/sites/A/Documents' }
            destination = @{ url = 'https://contoso.sharepoint.com/sites/B/Documents' }
            auth = @{ mode = 'interactive'; clientId = 'x' }
        }
    }

    It 'est valide sans connexion' {
        $r = Test-SPMigrationPlan -Plan $script:BasePlan
        $r.Ok | Should -BeTrue
        $r.Online | Should -BeFalse
    }

    It 'avertit sur le mode interactif' {
        $r = Test-SPMigrationPlan -Plan $script:BasePlan
        ($r.Findings | Where-Object Rule -eq 'auth.mode') | Should -Not -BeNullOrEmpty
    }

    It 'avertit quand preserveVersions est désactivé' {
        $plan = New-SPMigrationPlan -InputObject @{
            source = @{ url = 'https://contoso.sharepoint.com/sites/A' }
            destination = @{ url = 'https://contoso.sharepoint.com/sites/B' }
            auth = @{ mode = 'interactive'; clientId = 'x' }
            options = @{ preserveVersions = $false }
        }
        $r = Test-SPMigrationPlan -Plan $plan
        ($r.Findings | Where-Object Rule -eq 'options.preserveVersions').Severity | Should -Be 'Warning'
    }

    It 'signale un chemin de partage inexistant comme erreur bloquante' {
        $plan = New-SPMigrationPlan -InputObject @{
            source = @{ type = 'fileshare'; path = 'Z:\chemin\qui\nexiste\pas' }
            destination = @{ url = 'https://contoso.sharepoint.com/sites/B' }
            auth = @{ mode = 'interactive'; clientId = 'x' }
        }
        $r = Test-SPMigrationPlan -Plan $plan
        $r.Ok | Should -BeFalse
        $r.ErrorCount | Should -BeGreaterThan 0
    }
}

Describe 'Magasin d''état' {

    BeforeEach {
        $script:StateFile = Join-Path $script:TempDir "state-$([guid]::NewGuid().ToString('N').Substring(0,6)).ndjson"
        $script:Module = Get-Module SPMigrator
    }

    It 'construit une clé stable et insensible à la casse' {
        $a = & $script:Module { Get-SPMStateKey -SourceUrl '/sites/A/Doc/' -TargetUrl '/sites/B/Doc' }
        $b = & $script:Module { Get-SPMStateKey -SourceUrl '/SITES/a/DOC' -TargetUrl '/sites/B/Doc/' }
        $a | Should -Be $b
    }

    It 'enregistre puis relit un état terminé' {
        & $script:Module { param($f)
            Initialize-SPMState -Path $f -Fresh | Out-Null
            Write-SPMStateRecord -Key 'u1' -Status Completed -SourceUrl '/a' -TargetUrl '/b'
        } $script:StateFile

        $completed = & $script:Module { param($f)
            Initialize-SPMState -Path $f | Out-Null
            Test-SPMUnitCompleted -Key 'u1'
        } $script:StateFile

        $completed | Should -BeTrue
    }

    It 'ne considère pas comme terminée une unité en échec' {
        $r = & $script:Module { param($f)
            Initialize-SPMState -Path $f -Fresh | Out-Null
            Write-SPMStateRecord -Key 'u2' -Status Failed -ErrorMessage 'boom'
            Test-SPMUnitCompleted -Key 'u2'
        } $script:StateFile
        $r | Should -BeFalse
    }

    It 'invalide une unité terminée dont la signature source a changé' {
        $r = & $script:Module { param($f)
            Initialize-SPMState -Path $f -Fresh | Out-Null
            Write-SPMStateRecord -Key 'u3' -Status Completed -SourceSignature 's=100|m=20260101000000|n=5'
            Test-SPMUnitCompleted -Key 'u3' -SourceSignature 's=200|m=20260601000000|n=7'
        } $script:StateFile
        $r | Should -BeFalse
    }

    It 'conserve une unité terminée dont la signature est identique' {
        $sig = 's=100|m=20260101000000|n=5'
        $r = & $script:Module { param($f, $s)
            Initialize-SPMState -Path $f -Fresh | Out-Null
            Write-SPMStateRecord -Key 'u4' -Status Completed -SourceSignature $s
            Test-SPMUnitCompleted -Key 'u4' -SourceSignature $s
        } $script:StateFile $sig
        $r | Should -BeTrue
    }

    It 'le dernier événement d''une clé fait foi' {
        $summary = & $script:Module { param($f)
            Initialize-SPMState -Path $f -Fresh | Out-Null
            Write-SPMStateRecord -Key 'u5' -Status Failed -ErrorMessage 'premier essai'
            Write-SPMStateRecord -Key 'u5' -Status Completed
            Get-SPMStateSummary
        } $script:StateFile

        $summary.Completed | Should -Be 1
        $summary.Failed | Should -Be 0
    }
}

Describe 'Get-SPMigrationReport' {

    It 'calcule le rapport depuis l''état structuré, pas depuis du texte' {
        $stateFile = Join-Path $script:TempDir 'report-state.ndjson'
        $module = Get-Module SPMigrator
        & $module { param($f)
            Initialize-SPMState -Path $f -Fresh | Out-Null
            Write-SPMStateRecord -Key 'a' -Status Completed -SourceUrl '/a' -TargetUrl '/A' -Data @{ durationMs = 1000 }
            Write-SPMStateRecord -Key 'b' -Status Completed -SourceUrl '/b' -TargetUrl '/B' -Data @{ durationMs = 3000 }
            Write-SPMStateRecord -Key 'c' -Status Failed -SourceUrl '/c' -TargetUrl '/C' -ErrorMessage 'refusé'
        } $stateFile

        $report = Get-SPMigrationReport -StatePath $stateFile
        $report.TotalUnits | Should -Be 3
        $report.Completed | Should -Be 2
        $report.Failed | Should -Be 1
        $report.SuccessRate | Should -Be 66.7
        $report.AvgDurationMs | Should -Be 2000
        $report.Failures[0].Error | Should -Be 'refusé'
    }

    It 'génère un rapport HTML autonome' {
        $stateFile = Join-Path $script:TempDir 'html-state.ndjson'
        $htmlFile = Join-Path $script:TempDir 'rapport.html'
        $module = Get-Module SPMigrator
        & $module { param($f)
            Initialize-SPMState -Path $f -Fresh | Out-Null
            Write-SPMStateRecord -Key 'a' -Status Completed -SourceUrl '/a' -TargetUrl '/A'
        } $stateFile

        Get-SPMigrationReport -StatePath $stateFile -HtmlPath $htmlFile | Out-Null
        Test-Path $htmlFile | Should -BeTrue
        $html = Get-Content $htmlFile -Raw
        $html | Should -Match '<!doctype html>'
        $html | Should -Not -Match 'src="http'   # aucune ressource externe
    }
}
