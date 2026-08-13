#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    L'inventaire n'avait aucun test, et mesurait le mauvais périmètre : le
    chemin d'une bibliothèque était construit à partir d'un RootFolder non
    chargé, ce qui faisait retomber l'énumération sur la RACINE DU SITE. Les
    volumes, la profondeur et l'URL la plus longue — donc l'estimation de durée
    et l'alerte des 400 caractères — portaient sur autre chose que ce que la
    migration transfère.

    Aucune connexion n'est ouverte. Les appels PnP sont interceptés à hauteur
    d'Invoke-SPMWithRetry plutôt que par une simulation de Get-PnPList : le
    paramètre -Includes de cette cmdlet est DYNAMIQUE, et Pester ne le reproduit
    pas — une simulation directe échouerait sur la liaison de paramètre, pas sur
    le code testé.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator
}

Describe 'New-SPSiteInventory — le périmètre mesuré' {

    BeforeEach {
        Mock -ModuleName SPMigrator Connect-SPMSite { 'CX' }

        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            [pscustomobject]@{ Title = 'Site A'; ServerRelativeUrl = '/sites/A' }
        } -ParameterFilter { $Operation -eq 'Get-PnPWeb' }

        Mock -ModuleName SPMigrator Get-SPMFolderInventory {
            @(
                [pscustomobject]@{ Name = 'f1.docx'; ServerRelativeUrl = "$FolderUrl/f1.docx"
                    IsFolder = $false; SizeBytes = 1024; Depth = 0; IsCheckedOut = $false
                }
                [pscustomobject]@{ Name = 'f2.docx'; ServerRelativeUrl = "$FolderUrl/f2.docx"
                    IsFolder = $false; SizeBytes = 2048; Depth = 0; IsCheckedOut = $true
                }
            )
        }
    }

    It 'énumère la racine RÉELLE de la bibliothèque, pas la racine du site' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            @([pscustomobject]@{
                    Title = 'Admin'; BaseTemplate = 101; Hidden = $false; ItemCount = 2
                    RootFolder = [pscustomobject]@{ ServerRelativeUrl = '/sites/A/Documents partages' }
                    EnableVersioning = $true; MajorVersionLimit = 500; ContentTypesEnabled = $false
                })
        } -ParameterFilter { $Operation -eq 'lists/src' }

        & $script:Module { New-SPSiteInventory -SiteUrl 'https://c.sharepoint.com/sites/A' -ClientId 'id' } | Out-Null

        Should -Invoke Get-SPMFolderInventory -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $FolderUrl -eq '/sites/A/Documents partages' }
    }

    It 'refuse d''inventorier une bibliothèque dont la racine se confond avec le site' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            @([pscustomobject]@{
                    Title = 'Sans racine'; BaseTemplate = 101; Hidden = $false; ItemCount = 9
                    RootFolder = [pscustomobject]@{ ServerRelativeUrl = '/sites/A' }
                    EnableVersioning = $false; MajorVersionLimit = 0; ContentTypesEnabled = $false
                })
        } -ParameterFilter { $Operation -eq 'lists/src' }

        $inv = & $script:Module { New-SPSiteInventory -SiteUrl 'https://c.sharepoint.com/sites/A' -ClientId 'id' }

        Should -Invoke Get-SPMFolderInventory -ModuleName SPMigrator -Times 0 -Exactly
        $inv.Libraries | Should -Be 0
        $inv.LibrariesIgnored.Count | Should -Be 1
        $inv.LibrariesIgnored[0] | Should -BeLike 'Sans racine*'
        $inv.TotalFiles | Should -Be 0
    }

    It 'écarte les bibliothèques système, comme le fait la migration' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            @(
                [pscustomobject]@{
                    Title = 'Site Assets'; BaseTemplate = 101; Hidden = $false; ItemCount = 4
                    RootFolder = [pscustomobject]@{ ServerRelativeUrl = '/sites/A/SiteAssets' }
                    EnableVersioning = $false; MajorVersionLimit = 0; ContentTypesEnabled = $false
                }
                [pscustomobject]@{
                    Title = 'Documents'; BaseTemplate = 101; Hidden = $false; ItemCount = 2
                    RootFolder = [pscustomobject]@{ ServerRelativeUrl = '/sites/A/Documents' }
                    EnableVersioning = $true; MajorVersionLimit = 500; ContentTypesEnabled = $false
                }
            )
        } -ParameterFilter { $Operation -eq 'lists/src' }

        $inv = & $script:Module { New-SPSiteInventory -SiteUrl 'https://c.sharepoint.com/sites/A' -ClientId 'id' }

        $inv.Libraries | Should -Be 1
        $inv.Detail[0].Library | Should -Be 'Documents'
    }

    It 'compte les fichiers extraits, qui ne transfèrent que leur dernière version archivée' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            @([pscustomobject]@{
                    Title = 'Documents'; BaseTemplate = 101; Hidden = $false; ItemCount = 2
                    RootFolder = [pscustomobject]@{ ServerRelativeUrl = '/sites/A/Documents' }
                    EnableVersioning = $true; MajorVersionLimit = 500; ContentTypesEnabled = $false
                })
        } -ParameterFilter { $Operation -eq 'lists/src' }

        $inv = & $script:Module { New-SPSiteInventory -SiteUrl 'https://c.sharepoint.com/sites/A' -ClientId 'id' }

        $inv.TotalCheckedOut | Should -Be 1
        $inv.Detail[0].CheckedOut | Should -Be 1
        $inv.Detail[0].RootUrl | Should -Be '/sites/A/Documents'
    }
}
