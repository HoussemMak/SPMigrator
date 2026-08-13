#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Le moteur de transfert n'avait aucun test. C'est précisément pourquoi un
    splat sans -Force, un choix de connexion erroné et une cible non préparée
    ont pu coexister avec une suite verte pendant toute la vie du projet.

    Ces tests n'ouvrent aucune connexion : les cmdlets PnP sont simulées, et on
    vérifie les PARAMÈTRES EFFECTIVEMENT PASSÉS.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator
}

Describe 'Invoke-SPMCopyJob — paramètres passés à PnP' {

    BeforeEach {
        # -RemoveParameterType : Pester lie les paramètres avec les types de la
        # vraie cmdlet AVANT d'appeler la simulation. Sans cela, une connexion
        # factice échoue à la conversion vers PnPConnection et le test mesure la
        # liaison de paramètre, pas le code sous test.
        Mock -ModuleName SPMigrator Copy-PnPFile { } -RemoveParameterType 'Connection'
        Mock -ModuleName SPMigrator Copy-PnPFolder { } -RemoveParameterType 'Connection'
    }

    It 'passe -Force : sans lui, chaque élément demande confirmation' {
        & $script:Module {
            Invoke-SPMCopyJob -SourceUrl '/sites/A/Documents/f.docx' -TargetUrl '/sites/B/Documents' `
                -Kind File -Connection 'CX' -Confirm:$false
        } | Out-Null

        Should -Invoke Copy-PnPFile -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $Force -eq $true }
    }

    It 'n''écrase pas quand -Overwrite n''est pas demandé' {
        & $script:Module {
            Invoke-SPMCopyJob -SourceUrl '/sites/A/Documents/f.docx' -TargetUrl '/sites/B/Documents' `
                -Kind File -Connection 'CX' -Confirm:$false
        } | Out-Null

        Should -Invoke Copy-PnPFile -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { -not $PSBoundParameters.ContainsKey('Overwrite') }
    }

    It 'transmet la connexion qu''on lui donne — celle de la SOURCE' {
        & $script:Module {
            Invoke-SPMCopyJob -SourceUrl '/sites/A/Documents/f.docx' -TargetUrl '/sites/B/Documents' `
                -Kind File -Connection 'CONNEXION-SOURCE' -Confirm:$false
        } | Out-Null

        Should -Invoke Copy-PnPFile -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $Connection -eq 'CONNEXION-SOURCE' }
    }

    It 'ne pose -IgnoreVersionHistory QUE si la préservation est refusée' {
        & $script:Module {
            Invoke-SPMCopyJob -SourceUrl '/sites/A/D/f.docx' -TargetUrl '/sites/B/D' `
                -Kind File -PreserveVersions $true -Connection 'CX' -Confirm:$false
        } | Out-Null

        Should -Invoke Copy-PnPFile -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { -not $PSBoundParameters.ContainsKey('IgnoreVersionHistory') }
    }

    It 'pose -IgnoreVersionHistory quand preserveVersions vaut faux' {
        & $script:Module {
            Invoke-SPMCopyJob -SourceUrl '/sites/A/D/f.docx' -TargetUrl '/sites/B/D' `
                -Kind File -PreserveVersions $false -Connection 'CX' -Confirm:$false
        } | Out-Null

        Should -Invoke Copy-PnPFile -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $IgnoreVersionHistory -eq $true }
    }

    It 'copie un dossier avec Copy-PnPFolder, jamais Copy-PnPFile' {
        & $script:Module {
            Invoke-SPMCopyJob -SourceUrl '/sites/A/Documents' -TargetUrl '/sites/B/Documents' `
                -Kind Folder -Recurse -Connection 'CX' -Confirm:$false
        } | Out-Null

        Should -Invoke Copy-PnPFolder -ModuleName SPMigrator -Times 1 -Exactly
        Should -Invoke Copy-PnPFile -ModuleName SPMigrator -Times 0
    }

    It 'ne pose PAS -Recurse sur une copie SharePoint vers SharePoint' {
        # -Recurse n'appartient qu'au jeu -LocalPath de Copy-PnPFolder. Le poser
        # avec -SourceUrl rend le jeu de paramètres insoluble et fait échouer
        # TOUTE migration de dossier — options.recurse valant vrai par défaut.
        & $script:Module {
            Invoke-SPMCopyJob -SourceUrl '/sites/A/Documents' -TargetUrl '/sites/B/Documents' `
                -Kind Folder -Recurse -Connection 'CX' -Confirm:$false
        } | Out-Null

        Should -Invoke Copy-PnPFolder -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { -not $PSBoundParameters.ContainsKey('Recurse') }
    }

    It 'pose -Recurse sur un téléversement depuis le disque' {
        & $script:Module {
            Invoke-SPMCopyJob -LocalPath 'C:\partage\Direction' -TargetUrl '/sites/B/Documents' `
                -Kind Folder -Recurse -Connection 'CX' -Confirm:$false
        } | Out-Null

        Should -Invoke Copy-PnPFolder -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $Recurse -eq $true }
    }

    It 'ne mélange pas les jeux : aucun paramètre serveur sur un téléversement local' {
        & $script:Module {
            Invoke-SPMCopyJob -LocalPath 'C:\partage\Direction' -TargetUrl '/sites/B/Documents' `
                -Kind Folder -PreserveVersions $false -AllowSchemaMismatch -NoWait `
                -Connection 'CX' -Confirm:$false
        } | Out-Null

        Should -Invoke Copy-PnPFolder -ModuleName SPMigrator -Times 1 -Exactly -ParameterFilter {
            -not $PSBoundParameters.ContainsKey('IgnoreVersionHistory') -and
            -not $PSBoundParameters.ContainsKey('AllowSchemaMismatch') -and
            -not $PSBoundParameters.ContainsKey('NoWait')
        }
    }

    It 'un appel de dossier serveur reste résoluble par PnP' {
        # Assertion de bout en bout du jeu de paramètres : on lie réellement les
        # arguments contre la vraie signature, sans exécuter la cmdlet.
        $r = & $script:Module {
            Invoke-SPMCopyJob -SourceUrl '/sites/A/Documents' -TargetUrl '/sites/B/Documents' `
                -Kind Folder -Recurse -Connection 'CX' -Confirm:$false
        }
        $r.Success | Should -BeTrue
        $r.Error | Should -BeNullOrEmpty
    }

    It 'n''appelle JAMAIS la cmdlet sous -WhatIf' {
        $r = & $script:Module {
            Invoke-SPMCopyJob -SourceUrl '/sites/A/D/f.docx' -TargetUrl '/sites/B/D' `
                -Kind File -Connection 'CX' -WhatIf
        }

        Should -Invoke Copy-PnPFile -ModuleName SPMigrator -Times 0
        Should -Invoke Copy-PnPFolder -ModuleName SPMigrator -Times 0
        $r.Simulated | Should -BeTrue
        $r.Success | Should -BeTrue
    }

    It 'rapporte un échec sans lever, pour que la boucle continue' {
        Mock -ModuleName SPMigrator Copy-PnPFile { throw 'Access denied' } -RemoveParameterType 'Connection'

        $r = & $script:Module {
            Invoke-SPMCopyJob -SourceUrl '/sites/A/D/f.docx' -TargetUrl '/sites/B/D' `
                -Kind File -Connection 'CX' -Confirm:$false
        }

        $r.Success | Should -BeFalse
        $r.Error | Should -Match 'Access denied'
    }

    It 'refuse un appel sans source' {
        { & $script:Module { Invoke-SPMCopyJob -TargetUrl '/sites/B/D' -Confirm:$false } } |
            Should -Throw '*fournissez -SourceUrl ou -LocalPath*'
    }

    It 'refuse -LocalPath sur un fichier' {
        { & $script:Module {
                Invoke-SPMCopyJob -LocalPath 'C:\tmp' -TargetUrl '/sites/B/D' -Kind File -Confirm:$false
            } } | Should -Throw '*ne s*applique qu*aux dossiers*'
    }
}

Describe 'Invoke-SPMCopyJob — préparation de la destination' {

    BeforeEach {
        Mock -ModuleName SPMigrator Copy-PnPFile { } -RemoveParameterType 'Connection'
        Mock -ModuleName SPMigrator Resolve-PnPFolder { } -RemoveParameterType 'Connection'
        Mock -ModuleName SPMigrator Get-PnPWeb {
            [pscustomobject]@{ ServerRelativeUrl = '/sites/B' }
        } -RemoveParameterType 'Connection'
    }

    It 'crée le dossier cible avant de copier, en chemin SITE-relatif' {
        & $script:Module {
            # Les objets sont créés DANS la portée du module : une variable du
            # fichier de test n'y est pas visible.
            $src = [pscustomobject]@{ Url = 'https://contoso.sharepoint.com/sites/A' }
            $dst = [pscustomobject]@{ Url = 'https://contoso.sharepoint.com/sites/B' }
            Invoke-SPMCopyJob -SourceUrl '/sites/A/Documents/f.docx' `
                -TargetUrl '/sites/B/Documents partages/Archives' -Kind File `
                -Connection $src -DestinationConnection $dst -Confirm:$false
        } | Out-Null

        # La racine du web est retirée : Resolve-PnPFolder n'accepte pas de
        # chemin serveur-relatif.
        Should -Invoke Resolve-PnPFolder -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $SiteRelativePath -eq 'Documents partages/Archives' }
    }

    It 'ne prépare rien quand aucune connexion de destination n''est fournie' {
        & $script:Module {
            Invoke-SPMCopyJob -SourceUrl '/sites/A/Documents/f.docx' -TargetUrl '/sites/B/Documents' `
                -Kind File -Connection 'SRC' -Confirm:$false
        } | Out-Null

        Should -Invoke Resolve-PnPFolder -ModuleName SPMigrator -Times 0
    }

    It 'copie quand même si la préparation échoue — elle n''est pas bloquante' {
        Mock -ModuleName SPMigrator Resolve-PnPFolder { throw 'déjà existant' } -RemoveParameterType 'Connection'

        $r = & $script:Module {
            $src = [pscustomobject]@{ Url = 'https://contoso.sharepoint.com/sites/A' }
            $dst = [pscustomobject]@{ Url = 'https://contoso.sharepoint.com/sites/B' }
            Invoke-SPMCopyJob -SourceUrl '/sites/A/D/f.docx' -TargetUrl '/sites/B/D' -Kind File `
                -Connection $src -DestinationConnection $dst -Confirm:$false
        }

        $r.Success | Should -BeTrue
        Should -Invoke Copy-PnPFile -ModuleName SPMigrator -Times 1 -Exactly
    }
}

Describe 'Get-SPMFolderInventory — un dossier illisible n''est pas un dossier vide' {

    It 'enregistre un échec d''énumération au lieu de le taire' {
        Mock -ModuleName SPMigrator Get-PnPFolderItem { throw 'Access denied' } -RemoveParameterType 'Connection'

        $echecs = & $script:Module {
            Clear-SPMEnumerationFailure
            Get-SPMFolderInventory -FolderUrl 'Documents partages' -Connection 'CX' | Out-Null
            Get-SPMEnumerationFailure
        }

        @($echecs).Count | Should -Be 1
        $echecs[0].FolderUrl | Should -Be 'Documents partages'
        $echecs[0].Error | Should -Match 'Access denied'
    }

    It 'ne signale rien quand le dossier est réellement vide' {
        Mock -ModuleName SPMigrator Get-PnPFolderItem { @() } -RemoveParameterType 'Connection'

        $echecs = & $script:Module {
            Clear-SPMEnumerationFailure
            Get-SPMFolderInventory -FolderUrl 'Documents partages' -Connection 'CX' | Out-Null
            Get-SPMEnumerationFailure
        }

        @($echecs).Count | Should -Be 0
    }
}

Describe 'Get-SPMFolderInventory — les dossiers système ne se migrent pas' {

    BeforeEach {
        # La descente récursive convertit les chemins serveur-relatifs en
        # site-relatifs, donc interroge le web : sans cette simulation, le test
        # mesurerait une liaison de paramètre, pas le filtre.
        Mock -ModuleName SPMigrator Get-PnPWeb {
            [pscustomobject]@{ ServerRelativeUrl = '/sites/A' }
        } -RemoveParameterType 'Connection'

        Mock -ModuleName SPMigrator Get-PnPFolderItem {
            @(
                [pscustomobject]@{ Name = 'Forms'; ServerRelativeUrl = '/sites/A/Docs/Forms'; Folders = @(); Length = $null; TimeLastModified = $null }
                [pscustomobject]@{ Name = '_vti_history'; ServerRelativeUrl = '/sites/A/Docs/_vti_history'; Folders = @(); Length = $null; TimeLastModified = $null }
                [pscustomobject]@{ Name = 'Projet X'; ServerRelativeUrl = '/sites/A/Docs/Projet X'; Folders = @(); Length = $null; TimeLastModified = $null }
                [pscustomobject]@{ Name = 'contrat.pdf'; ServerRelativeUrl = '/sites/A/Docs/contrat.pdf'; Length = 2048; TimeLastModified = [datetime]'2024-01-01' }
            )
        } -RemoveParameterType 'Connection'
    }

    It 'écarte Forms et _vti_history, garde le contenu utilisateur' {
        # Forms contient les pages de formulaire de la bibliothèque. Le service
        # REFUSE de les copier : les laisser dans l'inventaire fait échouer la
        # première copie sur « Accès refusé », qu'on prend alors pour un bridage
        # de l'API. Elles faussent aussi tous les compteurs.
        $r = @(& $script:Module {
                Get-SPMFolderInventory -FolderUrl 'Docs' -Connection 'CX' -MaxDepth 1
            })

        @($r.Name) | Should -Not -Contain 'Forms'
        @($r.Name) | Should -Not -Contain '_vti_history'
        @($r.Name) | Should -Contain 'Projet X'
        @($r.Name) | Should -Contain 'contrat.pdf'
    }

    It 'ne descend pas non plus DANS un dossier système' {
        # MaxDepth 1 borne la descente : la simulation rend toujours les mêmes
        # éléments, une profondeur illimitée boucherait sans fin.
        & $script:Module { Get-SPMFolderInventory -FolderUrl 'Docs' -Connection 'CX' -MaxDepth 1 } | Out-Null

        Should -Invoke Get-PnPFolderItem -ModuleName SPMigrator -Times 0 `
            -ParameterFilter { $FolderSiteRelativeUrl -match 'Forms|_vti_history' }
    }
}

Describe 'Get-SPMListRootUrl — RootFolder n''est pas garanti chargé' {

    It 'utilise RootFolder quand il est présent' {
        $r = & $script:Module {
            Get-SPMListRootUrl -List ([pscustomobject]@{
                    Title = 'Admin'
                    RootFolder = [pscustomobject]@{ ServerRelativeUrl = '/sites/B/Documents partages' }
                    DefaultViewUrl = '/sites/B/Documents partages/Forms/AllItems.aspx'
                })
        }
        $r | Should -BeExactly '/sites/B/Documents partages'
    }

    It 'retombe sur DefaultViewUrl quand RootFolder est nul' {
        # Get-PnPList sans -Identity ne charge PAS toujours RootFolder, même
        # demandé par -Includes. S'y fier faisait conclure « bibliothèque
        # introuvable » sur une bibliothèque bien présente — et, en aval, la
        # métadonnée n'était jamais appliquée, sans un message.
        $r = & $script:Module {
            Get-SPMListRootUrl -List ([pscustomobject]@{
                    Title = 'Admin'
                    RootFolder = $null
                    DefaultViewUrl = '/sites/B/Admin/Forms/AllItems.aspx'
                })
        }
        $r | Should -BeExactly '/sites/B/Admin'
    }

    It 'gère une vue sans dossier Forms' {
        $r = & $script:Module {
            Get-SPMListRootUrl -List ([pscustomobject]@{
                    Title = 'Liste'; RootFolder = $null
                    DefaultViewUrl = '/sites/B/Lists/Liste/AllItems.aspx'
                })
        }
        $r | Should -BeExactly '/sites/B/Lists/Liste'
    }

    It 'retourne $null quand aucune des deux voies n''aboutit' {
        $r = & $script:Module {
            Get-SPMListRootUrl -List ([pscustomobject]@{ Title = 'X' })
        }
        $r | Should -BeNullOrEmpty
    }
}
