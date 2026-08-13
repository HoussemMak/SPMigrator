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

Describe 'Expand-SPMWorkUnit — une unité par élément' {

    BeforeEach {
        # Arborescence type : un dossier, un sous-dossier, des fichiers aux deux
        # niveaux et un à la racine.
        Mock -ModuleName SPMigrator Get-SPMFolderInventory {
            @(
                [pscustomobject]@{ Name = 'Projet X'; ServerRelativeUrl = '/sites/A/Documents partages/Projet X'; IsFolder = $true; SizeBytes = 0; LastModified = [datetime]'2024-01-01'; Depth = 0 }
                [pscustomobject]@{ Name = 'Budget'; ServerRelativeUrl = '/sites/A/Documents partages/Projet X/Budget'; IsFolder = $true; SizeBytes = 0; LastModified = [datetime]'2024-01-02'; Depth = 1 }
                [pscustomobject]@{ Name = 'p.xlsx'; ServerRelativeUrl = '/sites/A/Documents partages/Projet X/Budget/p.xlsx'; IsFolder = $false; SizeBytes = 1024; LastModified = [datetime]'2024-01-03'; Depth = 2 }
                [pscustomobject]@{ Name = 'charte.pdf'; ServerRelativeUrl = '/sites/A/Documents partages/Projet X/charte.pdf'; IsFolder = $false; SizeBytes = 2048; LastModified = [datetime]'2024-01-04'; Depth = 1 }
                [pscustomobject]@{ Name = 'racine.pdf'; ServerRelativeUrl = '/sites/A/Documents partages/racine.pdf'; IsFolder = $false; SizeBytes = 512; LastModified = [datetime]'2024-01-05'; Depth = 0 }
            )
        }

        $script:Racine = [pscustomobject]@{
            Kind = 'Folder'; Source = '/sites/A/Documents partages'
            SourceUrl = '/sites/A/Documents partages'; LocalPath = $null
            Target = '/sites/B/Archives'; Signature = $null
        }
    }

    It 'produit une unité par élément énuméré' {
        $u = & $script:Module { param($r) Expand-SPMWorkUnit -Unit $r -Connection 'CX' } $script:Racine
        @($u).Count | Should -Be 5
    }

    It 'cible d''un FICHIER = son dossier parent, jamais le fichier' {
        # Règle 1 de Transfer.ps1 : -TargetUrl ne doit pas inclure le nom du
        # fichier. La violer produit une SPMigrationQosException prise pour un
        # refus d'API.
        $u = @(& $script:Module { param($r) Expand-SPMWorkUnit -Unit $r -Connection 'CX' } $script:Racine)

        $profond = $u | Where-Object { $_.Relative -eq 'Projet X/Budget/p.xlsx' }
        $profond.Kind | Should -Be 'File'
        $profond.Target | Should -BeExactly '/sites/B/Archives/Projet X/Budget'

        $racine = $u | Where-Object { $_.Relative -eq 'racine.pdf' }
        $racine.Target | Should -BeExactly '/sites/B/Archives'
    }

    It 'cible d''un DOSSIER = le dossier lui-même' {
        $u = @(& $script:Module { param($r) Expand-SPMWorkUnit -Unit $r -Connection 'CX' } $script:Racine)
        ($u | Where-Object { $_.Relative -eq 'Projet X/Budget' }).Target |
            Should -BeExactly '/sites/B/Archives/Projet X/Budget'
    }

    It 'donne une signature aux fichiers, pour que l''incrémental compare quelque chose' {
        $u = @(& $script:Module { param($r) Expand-SPMWorkUnit -Unit $r -Connection 'CX' } $script:Racine)
        $f = $u | Where-Object { $_.Relative -eq 'racine.pdf' }
        $f.Signature | Should -Not -BeNullOrEmpty
        $f.Signature | Should -Match 's=512'
    }

    It 'rend les parents AVANT leurs enfants' {
        # L'ordre porte une garantie : la passe de métadonnée parcourt la liste
        # à l'envers, ce qui estampille chaque dossier APRÈS son contenu.
        $u = @(& $script:Module { param($r) Expand-SPMWorkUnit -Unit $r -Connection 'CX' } $script:Racine)
        $iParent = [array]::IndexOf(@($u.Relative), 'Projet X')
        $iEnfant = [array]::IndexOf(@($u.Relative), 'Projet X/Budget')
        $iParent | Should -BeLessThan $iEnfant
    }

    It 'rend l''unité telle quelle pour une source qui n''est pas SharePoint' {
        $local = [pscustomobject]@{
            Kind = 'Folder'; Source = 'C:\partage'; SourceUrl = $null
            LocalPath = 'C:\partage'; Target = '/sites/B/Archives'; Signature = 'x'
        }
        $u = @(& $script:Module { param($l) Expand-SPMWorkUnit -Unit $l -Connection 'CX' } $local)
        @($u).Count | Should -Be 1
        $u[0].LocalPath | Should -Be 'C:\partage'
    }
}

Describe 'Get-SPMLibraryUrlSegment — le titre n''est pas l''URL' {

    It 'extrait le segment réel, distinct du titre' {
        # « Admin » vit à /Documents partages : sans cette distinction, la copie
        # est créée à /Admin et les liens directs ne suivent pas.
        $r = & $script:Module {
            $lib = [pscustomobject]@{
                Title = 'Admin'
                RootFolder = [pscustomobject]@{ ServerRelativeUrl = '/sites/A/Documents partages' }
            }
            Get-SPMLibraryUrlSegment -Library $lib -WebRoot '/sites/A'
        }
        $r | Should -BeExactly 'Documents partages'
    }

    It 'retourne $null quand le dossier racine n''est pas chargé' {
        $r = & $script:Module {
            Get-SPMLibraryUrlSegment -Library ([pscustomobject]@{ Title = 'X' }) -WebRoot '/sites/A'
        }
        $r | Should -BeNullOrEmpty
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

    It 'granularity vaut « item » par défaut : sans quoi -Resume ne reprend rien' {
        $plan = New-Plan -SourceUrl 'https://contoso.sharepoint.com/sites/A/Documents' `
            -DestinationUrl 'https://contoso.sharepoint.com/sites/B/Documents'
        $plan.Options.granularity | Should -Be 'item'
    }

    It 'applyMetadata vaut VRAI par défaut' {
        $plan = New-Plan -SourceUrl 'https://contoso.sharepoint.com/sites/A/Documents' `
            -DestinationUrl 'https://contoso.sharepoint.com/sites/B/Documents'
        $plan.Options.applyMetadata | Should -BeTrue
    }

    It 'allowLocalFallback vaut FAUX par défaut : la perte de versions est un choix' {
        $plan = New-Plan -SourceUrl 'https://contoso.sharepoint.com/sites/A/Documents' `
            -DestinationUrl 'https://contoso.sharepoint.com/sites/B/Documents'
        $plan.Options.allowLocalFallback | Should -BeFalse
    }

    It 'failOnCheckedOut vaut VRAI par défaut, et sera lu' {
        # Cette option existait, était documentée, et n'était lue par aucune
        # ligne du moteur. Une option qui ne fait rien est pire qu'absente.
        $plan = New-Plan -SourceUrl 'https://contoso.sharepoint.com/sites/A/Documents' `
            -DestinationUrl 'https://contoso.sharepoint.com/sites/B/Documents'
        $plan.Validation.failOnCheckedOut | Should -BeTrue
    }

    It 'maxParallel a disparu des valeurs par défaut' {
        # Le moteur ne parallélise pas côté client : laisser ce réglage laissait
        # croire à un levier de débit inexistant.
        $plan = New-Plan -SourceUrl 'https://contoso.sharepoint.com/sites/A/Documents' `
            -DestinationUrl 'https://contoso.sharepoint.com/sites/B/Documents'
        $plan.Throttle.PSObject.Properties.Name | Should -Not -Contain 'maxParallel'
    }

    It 'un plan qui porte encore maxParallel reste accepté' {
        # Retirer une option ne doit pas casser les plans existants.
        { New-SPMigrationPlan -InputObject @{
                source = @{ type = 'sharepoint'; url = 'https://contoso.sharepoint.com/sites/A/Documents' }
                destination = @{ url = 'https://contoso.sharepoint.com/sites/B/Documents' }
                auth = @{ mode = 'interactive'; clientId = '00000000-0000-0000-0000-000000000000' }
                options = @{ throttle = @{ maxParallel = 8 } }
            } } | Should -Not -Throw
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
