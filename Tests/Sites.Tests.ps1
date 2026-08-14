#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Toutes les entrées du menu demandaient des URL au clavier, sans rien
    vérifier avant l'authentification. Une faute de frappe ne se découvrait
    qu'après la connexion, sous la forme d'un « zéro élément » qui se lit comme
    un dossier vide — le symptôme le plus coûteux du projet.

    Ces tests portent sur ce que la découverte fait quand elle ne peut pas
    répondre : elle rend une liste vide et le dit, elle ne lève pas.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator

    function New-SearchResult {
        param([hashtable[]]$Rows)
        [pscustomobject]@{ ResultRows = @($Rows) }
    }
}

Describe 'Get-SPMSite — choisir plutôt que saisir' {

    It 'rend les sites, dédoublonnés et triés par titre' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            New-SearchResult @(
                @{ Title = 'Ventes'; Path = 'https://c.sharepoint.com/sites/Ventes' }
                @{ Title = 'Achats'; Path = 'https://c.sharepoint.com/sites/Achats/' }
                @{ Title = 'Ventes'; Path = 'https://c.sharepoint.com/sites/Ventes' }
            )
        } -ParameterFilter { $Operation -eq 'Submit-PnPSearchQuery/sites' }

        $r = @(& $script:Module { Get-SPMSite -SiteUrl 'https://c.sharepoint.com' -Connection 'CX' })

        $r.Count | Should -Be 2
        $r[0].Title | Should -Be 'Achats'
        # La barre finale est retirée : deux URL qui ne diffèrent que par elle
        # désignent le même site, et le doublon se glisserait dans le sélecteur.
        $r[0].Url | Should -Be 'https://c.sharepoint.com/sites/Achats'
    }

    It 'rend une liste VIDE quand la recherche ne répond pas, sans lever' {
        # La recherche peut être indisponible sur un locataire, ou l'index ne
        # pas avoir vu les sites. Lever ici rendrait le menu inutilisable là où
        # la saisie manuelle marcherait très bien.
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { $null } `
            -ParameterFilter { $Operation -eq 'Submit-PnPSearchQuery/sites' }

        $r = @(& $script:Module { Get-SPMSite -SiteUrl 'https://c.sharepoint.com' -Connection 'CX' })

        $r.Count | Should -Be 0
    }

    It 'ignore une ligne de résultat sans chemin' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            New-SearchResult @(
                @{ Title = 'Sans chemin' }
                @{ Title = 'Bon'; Path = 'https://c.sharepoint.com/sites/Bon' }
            )
        } -ParameterFilter { $Operation -eq 'Submit-PnPSearchQuery/sites' }

        $r = @(& $script:Module { Get-SPMSite -SiteUrl 'https://c.sharepoint.com' -Connection 'CX' })

        $r.Count | Should -Be 1
        $r[0].Title | Should -Be 'Bon'
    }

    It 'nomme « (sans titre) » plutôt que de rendre un libellé vide' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            New-SearchResult @(@{ Path = 'https://c.sharepoint.com/sites/Anonyme' })
        } -ParameterFilter { $Operation -eq 'Submit-PnPSearchQuery/sites' }

        $r = @(& $script:Module { Get-SPMSite -SiteUrl 'https://c.sharepoint.com' -Connection 'CX' })

        $r[0].Title | Should -Be '(sans titre)'
    }
}
