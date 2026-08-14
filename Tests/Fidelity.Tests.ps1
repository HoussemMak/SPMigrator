#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    La seule comparaison réelle vivait hors module, et présentait trois trous
    qui lui retiraient l'essentiel de sa valeur : cinq éléments échantillonnés
    par bibliothèque, aucun dossier contrôlé, aucun parcours de la destination.
    Elle concluait pourtant « FIDELITE CONFIRMEE ».

    Ces tests portent sur ce que la fonction mesure, et sur ce qu'elle refuse
    d'affirmer.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator

    function New-Inv {
        param([string]$Url, [bool]$IsFolder = $false, [long]$Size = 100)
        [pscustomobject]@{
            Name = ($Url -split '/')[-1]; ServerRelativeUrl = $Url; IsFolder = $IsFolder
            SizeBytes = $Size; Depth = 1; IsCheckedOut = $false
        }
    }

    function New-Item2 {
        param([hashtable]$Fields = @{})
        [pscustomobject]@{ Id = 1; FieldValues = $Fields }
    }
}

Describe 'Test-SPMigrationFidelity — mesurer, et borner ce qu''on a mesuré' {

    BeforeEach {
        Mock -ModuleName SPMigrator Get-SPMServerRelativePath {
            if ($Url -like '*sites/A*') { '/sites/A/Documents' } else { '/sites/B/Cible' }
        }
        Mock -ModuleName SPMigrator Get-SPMFolderInventory {
            if ($FolderUrl -like '/sites/A*') {
                @(
                    (New-Inv -Url '/sites/A/Documents/Equipe' -IsFolder $true -Size 0)
                    (New-Inv -Url '/sites/A/Documents/Equipe/f.docx' -Size 120)
                )
            }
            else {
                @(
                    (New-Inv -Url '/sites/B/Cible/Equipe' -IsFolder $true -Size 0)
                    (New-Inv -Url '/sites/B/Cible/Equipe/f.docx' -Size 120)
                )
            }
        }
        Mock -ModuleName SPMigrator Get-SPMEnumerationFailure { @() }
        Mock -ModuleName SPMigrator Clear-SPMEnumerationFailure { }
        Mock -ModuleName SPMigrator Get-SPMItemForPath {
            New-Item2 -Fields @{
                Created = [datetime]'2020-01-01T10:00:00Z'; Modified = [datetime]'2021-06-01T10:00:00Z'
                Author = 'anne@contoso.com'; Editor = 'anne@contoso.com'
            }
        }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { @(1, 2) } `
            -ParameterFilter { $Operation -like 'Get-PnPFileVersion/*' }
    }

    It 'compare les DOSSIERS aussi, pas seulement les fichiers' {
        # La ré-estampille d'un dossier — Modified et « Modifié par » écrasés au
        # dépôt de son contenu — est le défaut le plus courant, et le seul que
        # l'ancien vérificateur ne pouvait pas voir.
        $r = & $script:Module {
            Test-SPMigrationFidelity -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST'
        }

        $r.Compared | Should -Be 2
        @($r.Details | Where-Object Type -eq 'dossier').Count | Should -Be 1
    }

    It 'compare TOUT par défaut, et l''échantillonnage est une option explicite' {
        $r = & $script:Module {
            Test-SPMigrationFidelity -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -SampleSize 1
        }

        $r.Compared | Should -Be 1
        $r.Truncated | Should -BeTrue
        ($r.Scope -join ' ') | Should -BeLike '*NON comparés*'
    }

    It 'signale un élément SURNUMÉRAIRE à destination' {
        # 63 éléments source devenus 180 à destination : aucun contrôle ne
        # s'en apercevait, parce qu'aucun ne parcourait la destination.
        Mock -ModuleName SPMigrator Get-SPMFolderInventory {
            if ($FolderUrl -like '/sites/A*') { @((New-Inv -Url '/sites/A/Documents/f.docx')) }
            else {
                @(
                    (New-Inv -Url '/sites/B/Cible/f.docx')
                    (New-Inv -Url '/sites/B/Cible/doublon.docx')
                )
            }
        }

        $r = & $script:Module {
            Test-SPMigrationFidelity -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST'
        }

        $surnum = $r.Findings | Where-Object Aspect -eq 'Surnumeraire'
        $surnum.Item | Should -Be 'doublon.docx'
    }

    It 'ne conclut RIEN quand aucun élément n''a été comparé' {
        Mock -ModuleName SPMigrator Get-SPMFolderInventory { @() }

        $r = & $script:Module {
            Test-SPMigrationFidelity -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST'
        }

        # Zéro comparaison n'est pas un succès : c'est une absence de mesure.
        $r.Ok | Should -BeFalse
        $r.Compared | Should -Be 0
    }

    It 'détecte une perte de versions' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { @(1, 2) } `
            -ParameterFilter { $Operation -eq 'Get-PnPFileVersion/src' }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { @() } `
            -ParameterFilter { $Operation -eq 'Get-PnPFileVersion/dst' }

        $r = & $script:Module {
            Test-SPMigrationFidelity -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST'
        }

        $r.Ok | Should -BeFalse
        ($r.Findings | Where-Object Aspect -eq 'Versions').Detail | Should -BeLike '3 version(s) à la source, 1*'
    }

    It 'refuse de faire dire quoi que ce soit à « Versions OK (1) »' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { @() } `
            -ParameterFilter { $Operation -like 'Get-PnPFileVersion/*' }

        $r = & $script:Module {
            Test-SPMigrationFidelity -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST'
        }

        $fichier = $r.Details | Where-Object Type -eq 'fichier'
        $fichier.Versions | Should -BeLike '*ne prouve rien*'
    }

    It 'détecte un écart de dates ou d''auteurs' {
        Mock -ModuleName SPMigrator Get-SPMItemForPath {
            if ($Connection -eq 'SRC') {
                New-Item2 -Fields @{ Created = [datetime]'2020-01-01T10:00:00Z'; Modified = [datetime]'2021-06-01T10:00:00Z'
                    Author = 'anne@contoso.com'; Editor = 'anne@contoso.com'
                }
            }
            else {
                New-Item2 -Fields @{ Created = [datetime]'2026-08-14T10:00:00Z'; Modified = [datetime]'2026-08-14T10:00:00Z'
                    Author = 'migration@contoso.com'; Editor = 'migration@contoso.com'
                }
            }
        }

        $r = & $script:Module {
            Test-SPMigrationFidelity -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST'
        }

        $r.Ok | Should -BeFalse
        @($r.Findings | Where-Object Aspect -eq 'Authorship').Count | Should -BeGreaterThan 0
    }

    It 'imprime toujours le périmètre NON contrôlé' {
        $r = & $script:Module {
            Test-SPMigrationFidelity -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Cible' `
                -SourceConnection 'SRC' -DestinationConnection 'DST'
        }

        # Une vérification qui tait ses angles morts donne une confiance
        # qu'elle n'a pas mesurée.
        $r.Ok | Should -BeTrue
        $r.Scope.Count | Should -BeGreaterThan 0
        ($r.Scope -join ' ') | Should -BeLike '*Permissions*'
    }
}
