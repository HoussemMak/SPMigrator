#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Copy-SPMigrationPermission n'était appelée par personne, et
    options.preservePermissions n'était lue nulle part sauf pour émettre un
    avertissement. Mais le vrai danger n'était pas l'absence de câblage : c'est
    que la commande, une fois branchée, écrivait des droits sur un élément
    choisi PARMI SES HOMONYMES. La requête s'exécute en Scope='RecursiveAll' ;
    sur dix « Rapport.docx », le premier trouvé gagnait, avec un simple
    avertissement.

    Ces tests portent d'abord là-dessus : sur ce que le code refuse de faire
    quand il ne sait pas sur quoi il écrirait.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator
}

Describe 'Get-SPMListItemByPath — refuser de choisir au hasard' {

    It 'ne rend RIEN quand plusieurs éléments portent le même nom' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            @([pscustomobject]@{ Id = 1 }, [pscustomobject]@{ Id = 2 })
        } -ParameterFilter { $Operation -like 'Get-SPMListItemByPath/*' }

        $r = & $script:Module {
            Get-SPMListItemByPath -List 'Documents' -LeafName 'Rapport.docx' -Connection 'CX'
        }

        # Retourner « le premier » revient à désigner un élément au hasard :
        # acceptable pour une lecture, jamais pour une écriture de droits.
        $r | Should -BeNullOrEmpty
    }

    It 'rend le premier seulement si on le demande explicitement' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            @([pscustomobject]@{ Id = 1 }, [pscustomobject]@{ Id = 2 })
        } -ParameterFilter { $Operation -like 'Get-SPMListItemByPath/*' }

        $r = & $script:Module {
            Get-SPMListItemByPath -List 'Documents' -LeafName 'Rapport.docx' -Connection 'CX' -AllowAmbiguous
        }

        $r.Id | Should -Be 1
    }

    It 'rend l''élément unique sans réserve' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            [pscustomobject]@{ Id = 7 }
        } -ParameterFilter { $Operation -like 'Get-SPMListItemByPath/*' }

        $r = & $script:Module {
            Get-SPMListItemByPath -List 'Documents' -LeafName 'Unique.docx' -Connection 'CX'
        }
        $r.Id | Should -Be 7
    }
}

Describe 'Copy-SPMigrationPermission — écrire sur le bon élément, ou pas du tout' {

    BeforeEach {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            [pscustomobject]@{ Title = 'Documents'; RootFolder = [pscustomobject]@{ ServerRelativeUrl = '/sites/A/Documents' } }
        } -ParameterFilter { $Operation -eq 'list/perm/src' }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            [pscustomobject]@{ Title = 'Cible'; RootFolder = [pscustomobject]@{ ServerRelativeUrl = '/sites/B/Cible' } }
        } -ParameterFilter { $Operation -eq 'list/perm/dst' }

        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            @([pscustomobject]@{
                    Id = 3
                    FieldValues = @{
                        'FileLeafRef' = 'Rapport.docx'
                        'FileRef' = '/sites/A/Documents/Equipe/Rapport.docx'
                        'FileDirRef' = '/sites/A/Documents/Equipe'
                        'HasUniqueRoleAssignments' = $true
                    }
                })
        } -ParameterFilter { $Operation -eq 'Get-PnPListItem/perms' }

        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            @([pscustomobject]@{ PrincipalName = 'anne@contoso.com'; Permissions = @('Contribute') })
        } -ParameterFilter { $Operation -eq 'Get-PnPListItemPermission' }

        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { } `
            -ParameterFilter { $Operation -eq 'Set-PnPListItemPermission/inherit' }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { } `
            -ParameterFilter { $Operation -eq 'Set-PnPListItemPermission' }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            @([pscustomobject]@{ PrincipalName = 'anne@contoso.com'; Permissions = @('Contribute') })
        } -ParameterFilter { $Operation -eq 'Get-PnPListItemPermission/verify' }

        Mock -ModuleName SPMigrator Get-SPMListItemByPath { [pscustomobject]@{ Id = 99 } }
    }

    It 'cherche l''homologue dans le dossier TRANSPOSÉ, pas dans toute la bibliothèque' {
        & $script:Module {
            Copy-SPMigrationPermission -SourceSiteUrl 'https://c.sharepoint.com/sites/A' `
                -TargetSiteUrl 'https://c.sharepoint.com/sites/B' -SourceList 'Documents' -TargetList 'Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -Confirm:$false
        } | Out-Null

        # /sites/A/Documents/Equipe devient /sites/B/Cible/Equipe : c'est le
        # dossier qui désigne l'élément, pas son seul nom de feuille.
        Should -Invoke Get-SPMListItemByPath -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $FolderServerRelativeUrl -eq '/sites/B/Cible/Equipe' -and $LeafName -eq 'Rapport.docx' }
    }

    It 'ÉCHOUE sans rien écrire quand l''homologue est introuvable ou ambigu' {
        Mock -ModuleName SPMigrator Get-SPMListItemByPath { $null }

        $r = & $script:Module {
            Copy-SPMigrationPermission -SourceSiteUrl 'https://c.sharepoint.com/sites/A' `
                -TargetSiteUrl 'https://c.sharepoint.com/sites/B' -SourceList 'Documents' -TargetList 'Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -Confirm:$false
        }

        $r.Ok | Should -BeFalse
        $r.Applied | Should -Be 0
        $r.Failures[0].Error | Should -BeLike '*introuvable ou ambigu*'
        Should -Invoke Invoke-SPMWithRetry -ModuleName SPMigrator -Times 0 -Exactly `
            -ParameterFilter { $Operation -eq 'Set-PnPListItemPermission' }
    }

    It 'rompt l''héritage : la destination ne doit pas cumuler ses droits et ceux du parent' {
        & $script:Module {
            Copy-SPMigrationPermission -SourceSiteUrl 'https://c.sharepoint.com/sites/A' `
                -TargetSiteUrl 'https://c.sharepoint.com/sites/B' -SourceList 'Documents' -TargetList 'Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -Confirm:$false
        } | Out-Null

        Should -Invoke Invoke-SPMWithRetry -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $Operation -eq 'Set-PnPListItemPermission/inherit' }
    }

    It 'RAPPORTE un droit que la source ne donnait pas' {
        # Une destination plus permissive que l'original est le seul résultat
        # pire qu'une permission manquante — et le seul qui ne se voit pas.
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            @(
                [pscustomobject]@{ PrincipalName = 'anne@contoso.com'; Permissions = @('Contribute') }
                [pscustomobject]@{ PrincipalName = 'tout-le-monde@contoso.com'; Permissions = @('Full Control') }
            )
        } -ParameterFilter { $Operation -eq 'Get-PnPListItemPermission/verify' }

        $r = & $script:Module {
            Copy-SPMigrationPermission -SourceSiteUrl 'https://c.sharepoint.com/sites/A' `
                -TargetSiteUrl 'https://c.sharepoint.com/sites/B' -SourceList 'Documents' -TargetList 'Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -Confirm:$false
        }

        $r.Ok | Should -BeFalse
        $r.Surplus.Count | Should -Be 1
        $r.Surplus[0].Principal | Should -Be 'tout-le-monde@contoso.com'
        $r.Surplus[0].Detail | Should -BeLike '*absent de la source*'
    }

    It 'conclut Ok quand la destination reflète exactement la source' {
        $r = & $script:Module {
            Copy-SPMigrationPermission -SourceSiteUrl 'https://c.sharepoint.com/sites/A' `
                -TargetSiteUrl 'https://c.sharepoint.com/sites/B' -SourceList 'Documents' -TargetList 'Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -Confirm:$false
        }

        $r.Ok | Should -BeTrue
        $r.Applied | Should -Be 1
        $r.Surplus.Count | Should -Be 0
    }

    It 'refuse de partir quand une racine de bibliothèque ne se résout pas' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { $null } `
            -ParameterFilter { $Operation -eq 'list/perm/dst' }

        {
            & $script:Module {
                Copy-SPMigrationPermission -SourceSiteUrl 'https://c.sharepoint.com/sites/A' `
                    -TargetSiteUrl 'https://c.sharepoint.com/sites/B' -SourceList 'Documents' -TargetList 'Cible' `
                    -SourceConnection 'SRC' -DestinationConnection 'DST' -Confirm:$false
            }
        } | Should -Throw '*irrésoluble*'
    }
}
