#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Application de la métadonnée, et classification des principaux.

    Ces briques viennent de scripts qui ont réellement migré. Les porter dans le
    module sans les tester reviendrait à refaire le pari qui a coûté sept défauts
    au chemin d'exécution.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator

    # Une PnPConnection non initialisée : le type est le vrai, aucune connexion
    # n'est ouverte. -RemoveParameterType ne suffit pas sur Set-PnPListItem, dont
    # le paramètre Connection appartient à plusieurs jeux ; passer le bon type
    # est de toute façon plus fidèle que de le retirer.
    Import-Module PnP.PowerShell -ErrorAction Stop
    $script:FakeConn = [System.Runtime.Serialization.FormatterServices]::GetUninitializedObject(
        (Get-Command Set-PnPListItem).Parameters['Connection'].ParameterType)
}

Describe 'Get-SPMPrincipalClass' {

    It 'classe « <Principal> » en <Attendu>' -ForEach @(
        @{ Principal = 'i:0#.f|membership|jean.dupont@contoso.com'; Attendu = 'User' }
        @{ Principal = 'jean.dupont@contoso.com'; Attendu = 'User' }
        @{ Principal = 'Application SharePoint'; Attendu = 'System' }
        @{ Principal = 'app@sharepoint'; Attendu = 'System' }
        @{ Principal = 'SHAREPOINT\system'; Attendu = 'System' }
        @{ Principal = 'System Account'; Attendu = 'System' }
        @{ Principal = 'c:0(.s|true'; Attendu = 'System' }
        @{ Principal = 'c:0t.c|tenant|abc-123'; Attendu = 'Group' }
        @{ Principal = 'c:0o.c|federateddirectoryclaimprovider|xyz'; Attendu = 'Group' }
        @{ Principal = ''; Attendu = 'Unknown' }
    ) {
        & $script:Module { param($v) Get-SPMPrincipalClass -Principal $v } $Principal |
            Should -Be $Attendu
    }

    It 'classe un objet de champ utilisateur, pas seulement une chaîne' {
        # Les valeurs de champ arrivent en FieldUserValue, jamais en chaîne nue.
        $r = & $script:Module {
            $v = [pscustomobject]@{ Email = ''; LoginName = ''; LookupValue = 'Application SharePoint' }
            Get-SPMPrincipalClass -Principal $v
        }
        $r | Should -Be 'System'
    }

    It 'ne lève pas sur $null' {
        & $script:Module { Get-SPMPrincipalClass -Principal $null } | Should -Be 'Unknown'
    }
}

Describe 'Resolve-SPMIdentity — un principal système ne se transporte pas' {

    It 'retourne $null pour « Application SharePoint », même sans table' {
        # Sans cette classe, le principal partait à l'écriture avec les trois
        # autres champs d'authorship et les faisait TOUS échouer : les dates
        # d'origine étaient perdues à cause d'un auteur irrécupérable.
        $r = & $script:Module { Resolve-SPMIdentity -LoginName 'Application SharePoint' }
        $r | Should -BeNullOrEmpty
    }

    It 'laisse passer un utilisateur ordinaire en migration intra-tenant' {
        $r = & $script:Module {
            Clear-SPMIdentityMap
            Resolve-SPMIdentity -LoginName 'i:0#.f|membership|jean@contoso.com'
        }
        $r | Should -Be 'i:0#.f|membership|jean@contoso.com'
    }
}

Describe 'ConvertTo-SPMSettableValue' {

    It 'convertit <Cas>' -ForEach @(
        @{ Cas = 'du texte'; Script = { ConvertTo-SPMSettableValue -Value 'Contrat' }; Attendu = 'Contrat' }
        @{ Cas = 'un entier'; Script = { ConvertTo-SPMSettableValue -Value 42 }; Attendu = 42 }
        @{ Cas = 'un booléen'; Script = { ConvertTo-SPMSettableValue -Value $true }; Attendu = $true }
        @{
            Cas = 'un utilisateur par courriel'
            Script = { ConvertTo-SPMSettableValue -Value ([pscustomobject]@{ Email = 'a@b.com'; LookupValue = 'Alix' }) }
            Attendu = 'a@b.com'
        }
        @{
            Cas = 'un groupe par nom de connexion'
            Script = { ConvertTo-SPMSettableValue -Value ([pscustomobject]@{ Email = ''; LoginName = 'c:0t.c|x'; LookupValue = 'RH' }) }
            Attendu = 'c:0t.c|x'
        }
        @{
            Cas = 'un terme de taxonomie'
            Script = { ConvertTo-SPMSettableValue -Value ([pscustomobject]@{ Label = 'Finance'; TermGuid = '1111-2222' }) }
            Attendu = 'Finance|1111-2222'
        }
        @{
            Cas = 'un lien hypertexte'
            Script = { ConvertTo-SPMSettableValue -Value ([pscustomobject]@{ Url = 'https://x/y'; Description = 'Fiche' }) }
            Attendu = 'https://x/y, Fiche'
        }
        @{
            Cas = 'une recherche'
            Script = { ConvertTo-SPMSettableValue -Value ([pscustomobject]@{ LookupId = 7; LookupValue = 'Dossier A' }) }
            Attendu = 'Dossier A'
        }
    ) {
        & $script:Module $Script | Should -Be $Attendu
    }

    It 'retourne $null sur <Cas>, pour ne pas effacer la valeur de destination' -ForEach @(
        @{ Cas = 'une valeur nulle'; Script = { ConvertTo-SPMSettableValue -Value $null } }
        @{ Cas = 'un tableau vide'; Script = { ConvertTo-SPMSettableValue -Value @() } }
        @{ Cas = 'un tableau de nulls'; Script = { ConvertTo-SPMSettableValue -Value @($null, $null) } }
    ) {
        & $script:Module $Script | Should -BeNullOrEmpty
    }

    It 'préserve les collections multi-valeurs' {
        $r = & $script:Module {
            ConvertTo-SPMSettableValue -Value @(
                [pscustomobject]@{ Email = 'a@b.com' }
                [pscustomobject]@{ Email = 'c@d.com' }
            )
        }
        @($r).Count | Should -Be 2
        $r[0] | Should -Be 'a@b.com'
        $r[1] | Should -Be 'c@d.com'
    }
}

Describe 'Set-SPMValueSet — repli champ par champ' {

    It 'écrit en un seul appel quand tout passe' {
        Mock -ModuleName SPMigrator Set-PnPListItem { }

        $failed = & $script:Module { param($c)
            Set-SPMValueSet -LibraryTitle 'Docs' -ItemId 1 `
                -Values @{ Title = 'X'; Created = [datetime]'2024-01-01' } -Connection $c
        } $script:FakeConn

        @($failed).Count | Should -Be 0
        Should -Invoke Set-PnPListItem -ModuleName SPMigrator -Times 1 -Exactly
    }

    It 'sauve les champs valides quand un seul est fautif' {
        # C'est LE défaut du terrain : un principal irrésolvable faisait échouer
        # les quatre champs d'authorship, dates comprises. Ici, les deux dates
        # doivent survivre à l'auteur fautif.
        Mock -ModuleName SPMigrator Set-PnPListItem {
            if ($Values.Count -gt 1) { throw 'écriture groupée refusée' }
            if ($Values.Keys -contains 'Author') { throw 'utilisateur introuvable' }
        }

        $failed = & $script:Module { param($c)
            Set-SPMValueSet -LibraryTitle 'Docs' -ItemId 1 -Connection $c -Values @{
                Created = [datetime]'2024-01-01'
                Modified = [datetime]'2024-02-01'
                Author = 'Application SharePoint'
            }
        } $script:FakeConn

        @($failed) | Should -Be @('Author')
        # 1 écriture groupée refusée, puis 3 individuelles
        Should -Invoke Set-PnPListItem -ModuleName SPMigrator -Times 4 -Exactly
    }

    It 'ne fait aucun appel sur un jeu vide' {
        Mock -ModuleName SPMigrator Set-PnPListItem { }

        $failed = & $script:Module { param($c)
            Set-SPMValueSet -LibraryTitle 'Docs' -ItemId 1 -Values @{} -Connection $c
        } $script:FakeConn

        @($failed).Count | Should -Be 0
        Should -Invoke Set-PnPListItem -ModuleName SPMigrator -Times 0
    }

    It 'écrit toujours en SystemUpdate, pour ne pas créer de version' {
        Mock -ModuleName SPMigrator Set-PnPListItem { }

        & $script:Module { param($c)
            Set-SPMValueSet -LibraryTitle 'Docs' -ItemId 1 -Values @{ Title = 'X' } -Connection $c
        } $script:FakeConn | Out-Null

        Should -Invoke Set-PnPListItem -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { "$UpdateType" -eq 'SystemUpdate' }
    }
}
