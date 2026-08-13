#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Chemins et unités de travail.

    Le défaut le plus coûteux du moteur était invisible : `[Uri]::AbsolutePath`
    renvoie un chemin percent-encodé, `Get-PnPFolderItem` ne lève rien sur un
    tel chemin, et retourne zéro élément. Un pré-vol concluait « 0 erreur » sur
    une énumération vide. Sur un tenant francophone — « Documents partages »,
    « Frais de déplacement » — cela concernait la quasi-totalité des chemins.

    Ces tests coûtent quelques millisecondes et n'ouvrent aucune connexion.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator

    function New-Plan {
        param([string]$SourceUrl, [string]$DestinationUrl)
        New-SPMigrationPlan -InputObject @{
            source = @{ type = 'sharepoint'; url = $SourceUrl }
            destination = @{ url = $DestinationUrl }
            auth = @{ mode = 'interactive'; clientId = '00000000-0000-0000-0000-000000000000' }
        }
    }
}

Describe 'Get-SPMServerRelativePath — les chemins sortent DÉCODÉS' {

    It 'décode <Cas>' -ForEach @(
        @{
            Cas = 'un espace'
            Url = 'https://contoso.sharepoint.com/sites/RH/Documents partages'
            Attendu = '/sites/RH/Documents partages'
        }
        @{
            Cas = 'un accent'
            Url = 'https://contoso.sharepoint.com/sites/RH/Frais de déplacement'
            Attendu = '/sites/RH/Frais de déplacement'
        }
        @{
            Cas = 'une forme déjà encodée'
            Url = 'https://contoso.sharepoint.com/sites/RH/Documents%20partages'
            Attendu = '/sites/RH/Documents partages'
        }
        @{
            Cas = 'une apostrophe et une virgule'
            Url = "https://contoso.sharepoint.com/sites/RH/Rapports d'activité, 2026"
            Attendu = "/sites/RH/Rapports d'activité, 2026"
        }
        @{
            Cas = 'un chemin déjà serveur-relatif'
            Url = '/sites/RH/Documents partages'
            Attendu = '/sites/RH/Documents partages'
        }
    ) {
        & $script:Module { param($u) Get-SPMServerRelativePath -Url $u } $Url | Should -BeExactly $Attendu
    }

    It 'ne laisse jamais passer un %20' {
        $r = & $script:Module {
            Get-SPMServerRelativePath -Url 'https://contoso.sharepoint.com/sites/RH/Documents partages/Sous dossier'
        }
        $r | Should -Not -Match '%'
    }

    It 'retire la barre oblique finale' {
        $r = & $script:Module {
            Get-SPMServerRelativePath -Url 'https://contoso.sharepoint.com/sites/RH/Documents/'
        }
        $r | Should -BeExactly '/sites/RH/Documents'
    }
}

Describe 'Build-SPMWorkUnit — source SharePoint' {

    It 'produit une unité dont la source et la cible sont décodées' {
        $plan = New-Plan -SourceUrl 'https://contoso.sharepoint.com/sites/A/Documents partages' `
            -DestinationUrl 'https://contoso.sharepoint.com/sites/B/Documents partages/Archives'

        $units = & $script:Module { param($p) Build-SPMWorkUnit -Plan $p } $plan

        @($units).Count | Should -Be 1
        $units[0].SourceUrl | Should -BeExactly '/sites/A/Documents partages'
        $units[0].Target | Should -BeExactly '/sites/B/Documents partages/Archives'
        $units[0].Kind | Should -Be 'Folder'
    }

    It 'ne transmet aucun chemin encodé à la couche de transfert' {
        $plan = New-Plan -SourceUrl 'https://contoso.sharepoint.com/sites/A/Frais de déplacement' `
            -DestinationUrl 'https://contoso.sharepoint.com/sites/B/Frais de déplacement'

        $units = & $script:Module { param($p) Build-SPMWorkUnit -Plan $p } $plan

        $units[0].SourceUrl | Should -Not -Match '%'
        $units[0].Target | Should -Not -Match '%'
    }
}

Describe 'Options du plan — valeurs par défaut qui engagent le résultat' {

    It 'async vaut FAUX par défaut' {
        # Une soumission asynchrone ne peut pas être confirmée tant que le suivi
        # de travail n'est pas branché : un défaut à vrai faisait rapporter comme
        # migré ce qui n'était que soumis.
        $plan = New-Plan -SourceUrl 'https://contoso.sharepoint.com/sites/A/Documents' `
            -DestinationUrl 'https://contoso.sharepoint.com/sites/B/Documents'
        $plan.Options.async | Should -BeFalse
    }

    It 'preserveVersions vaut VRAI par défaut' {
        $plan = New-Plan -SourceUrl 'https://contoso.sharepoint.com/sites/A/Documents' `
            -DestinationUrl 'https://contoso.sharepoint.com/sites/B/Documents'
        $plan.Options.preserveVersions | Should -BeTrue
    }

    It 'un plan peut redemander explicitement le mode asynchrone' {
        $plan = New-SPMigrationPlan -InputObject @{
            source = @{ type = 'sharepoint'; url = 'https://contoso.sharepoint.com/sites/A/Documents' }
            destination = @{ url = 'https://contoso.sharepoint.com/sites/B/Documents' }
            auth = @{ mode = 'interactive'; clientId = '00000000-0000-0000-0000-000000000000' }
            options = @{ async = $true }
        }
        $plan.Options.async | Should -BeTrue
    }
}
