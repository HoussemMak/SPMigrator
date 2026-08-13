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

Describe 'ConvertTo-SPMSettableValue — les dates partent en ISO 8601 UTC' {

    It 'convertit une date en chaine invariante, pas en format local' {
        # Un objet [datetime] laisse PnP le rendre avec la culture COURANTE.
        # Sur un poste francais : « 13/08/2026 09:07 », que le champ SharePoint
        # interprete selon la locale du WEB. La valeur est alors silencieusement
        # mal comprise, et l'ecriture rapporte pourtant un succes.
        $r = & $script:Module {
            ConvertTo-SPMSettableValue -Value ([datetime]::new(2024, 5, 12, 14, 30, 0, [DateTimeKind]::Utc))
        }
        $r | Should -BeExactly '2024-05-12T14:30:00Z'
    }

    It 'ramene une date locale en UTC' {
        $local = [datetime]::new(2024, 5, 12, 14, 30, 0, [DateTimeKind]::Local)
        $attendu = $local.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        $r = & $script:Module { param($d) ConvertTo-SPMSettableValue -Value $d } $local
        $r | Should -BeExactly $attendu
    }

    It 'ne produit jamais de separateur de date localise' {
        $r = & $script:Module {
            ConvertTo-SPMSettableValue -Value ([datetime]'2024-12-25T08:00:00Z')
        }
        $r | Should -Not -Match '/'
    }
}

Describe 'Test-SPMAuthorshipApplied — une ecriture acceptee n''est pas une ecriture prise' {

    It 'ne signale rien quand la relecture confirme les valeurs' {
        Mock -ModuleName SPMigrator Get-PnPListItem {
            [pscustomobject]@{ FieldValues = @{
                    Created = [datetime]'2024-05-12T14:30:00Z'
                    Author = [pscustomobject]@{ Email = 'a@b.com' }
                }
            }
        }

        $r = & $script:Module { param($c)
            Test-SPMAuthorshipApplied -LibraryTitle 'Docs' -ItemId 1 -Connection $c -Expected @{
                Created = '2024-05-12T14:30:00Z'
                Author = 'a@b.com'
            }
        } $script:FakeConn

        @($r).Count | Should -Be 0
    }

    It 'signale le champ dont la valeur relue differe' {
        # Le cas mesure : Author prend, Created reste a la date de migration.
        Mock -ModuleName SPMigrator Get-PnPListItem {
            [pscustomobject]@{ FieldValues = @{
                    Created = [datetime]'2026-08-13T09:07:00Z'
                    Author = [pscustomobject]@{ Email = 'a@b.com' }
                }
            }
        }

        $r = & $script:Module { param($c)
            Test-SPMAuthorshipApplied -LibraryTitle 'Docs' -ItemId 1 -Connection $c -Expected @{
                Created = '2024-05-12T14:30:00Z'
                Author = 'a@b.com'
            }
        } $script:FakeConn

        @($r) | Should -Be @('Created')
    }

    It 'considere tout refuse quand l''element n''est pas relisible' {
        Mock -ModuleName SPMigrator Get-PnPListItem { throw 'introuvable' }

        $r = & $script:Module { param($c)
            Test-SPMAuthorshipApplied -LibraryTitle 'Docs' -ItemId 1 -Connection $c `
                -Expected @{ Created = '2024-05-12T14:30:00Z' }
        } $script:FakeConn

        @($r) | Should -Be @('Created')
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

    It 'écrit les colonnes métier en SystemUpdate, pour ne pas créer de version' {
        Mock -ModuleName SPMigrator Set-PnPListItem { }

        & $script:Module { param($c)
            Set-SPMValueSet -LibraryTitle 'Docs' -ItemId 1 -Values @{ Title = 'X' } -Connection $c
        } $script:FakeConn | Out-Null

        Should -Invoke Set-PnPListItem -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { "$UpdateType" -eq 'SystemUpdate' }
    }

    It 'écrit l''authorship en UpdateOverwriteVersion, jamais en SystemUpdate' {
        # SystemUpdate a pour rôle de PROTÉGER Modified et Editor : lui demander
        # de les écrire, c'est lui demander l'inverse de sa garantie. Mesuré sur
        # 63 éléments d'un tenant réel — Modified refusé 63 fois, Created 63
        # fois, en silence, l'écriture rapportant un succès.
        Mock -ModuleName SPMigrator Set-PnPListItem { }

        & $script:Module { param($c)
            Set-SPMValueSet -LibraryTitle 'Docs' -ItemId 1 -Connection $c -Operation 'authorship' `
                -UpdateType UpdateOverwriteVersion -Values @{ Modified = '2024-01-01T00:00:00Z' }
        } $script:FakeConn | Out-Null

        Should -Invoke Set-PnPListItem -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { "$UpdateType" -eq 'UpdateOverwriteVersion' }
    }
}

Describe 'Set-SPMItemMetadata — le mode d''écriture dépend de ce qu''on écrit' {

    BeforeEach {
        Mock -ModuleName SPMigrator Get-PnPField { @() }
        Mock -ModuleName SPMigrator Get-PnPListItem {
            [pscustomobject]@{ FieldValues = @{
                    Created = [datetime]'2024-05-12T14:30:00Z'
                    Modified = [datetime]'2024-05-12T14:30:00Z'
                }
            }
        }
        Mock -ModuleName SPMigrator Set-PnPListItem { }
    }

    It 'passe l''authorship en UpdateOverwriteVersion' {
        & $script:Module { param($c)
            $src = [pscustomobject]@{ FieldValues = @{
                    Created = [datetime]'2024-05-12T14:30:00Z'
                    Modified = [datetime]'2024-05-12T14:30:00Z'
                }
            }
            $dst = [pscustomobject]@{ Id = 7 }
            Set-SPMItemMetadata -SourceItem $src -TargetItem $dst -LibraryTitle 'Docs' -Connection $c
        } $script:FakeConn | Out-Null

        Should -Invoke Set-PnPListItem -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { "$UpdateType" -eq 'UpdateOverwriteVersion' }
    }

    It 'rapporte « vérifiée » seulement après relecture concordante' {
        $r = & $script:Module { param($c)
            $src = [pscustomobject]@{ FieldValues = @{ Created = [datetime]'2024-05-12T14:30:00Z' } }
            $dst = [pscustomobject]@{ Id = 7 }
            Set-SPMItemMetadata -SourceItem $src -TargetItem $dst -LibraryTitle 'Docs' -Connection $c
        } $script:FakeConn

        $r.Authorship | Should -Be 'restaurée (verifiée)'
        @($r.FailedFields).Count | Should -Be 0
    }
}
