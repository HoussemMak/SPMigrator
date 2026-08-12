#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator

    $script:TempDir = Join-Path ([System.IO.Path]::GetTempPath()) "spm-id-$([guid]::NewGuid().ToString('N').Substring(0,8))"
    New-Item -ItemType Directory -Path $script:TempDir -Force | Out-Null

    $script:MapPath = Join-Path $script:TempDir 'users.csv'
    @'
SourceLogin,TargetLogin
jean@ancien.com,jean.dupont@nouveau.com
i:0#.f|membership|marie@ancien.com,marie.martin@nouveau.com
PARTI@ancien.com,
'@ | Set-Content -LiteralPath $script:MapPath -Encoding utf8
}

AfterAll {
    if ($script:TempDir -and (Test-Path $script:TempDir)) {
        Remove-Item -LiteralPath $script:TempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe 'ConvertTo-SPMLoginName' {

    It 'extrait l''UPN d''une revendication membership' {
        & $script:Module { ConvertTo-SPMLoginName -LoginName 'i:0#.f|membership|Jean@Contoso.com' } |
            Should -Be 'jean@contoso.com'
    }

    It 'normalise la casse d''un UPN nu' {
        & $script:Module { ConvertTo-SPMLoginName -LoginName 'Jean@Contoso.COM' } | Should -Be 'jean@contoso.com'
    }

    It 'conserve la forme complète d''une revendication de groupe' {
        & $script:Module { ConvertTo-SPMLoginName -LoginName 'c:0t.c|tenant|1234-abcd' } |
            Should -Be 'c:0t.c|tenant|1234-abcd'
    }

    It 'retourne une chaîne vide pour une entrée vide' {
        & $script:Module { ConvertTo-SPMLoginName -LoginName '' } | Should -Be ''
    }

    It 'ignore les espaces superflus' {
        & $script:Module { ConvertTo-SPMLoginName -LoginName '  jean@contoso.com  ' } | Should -Be 'jean@contoso.com'
    }
}

Describe 'Import-SPMIdentityMap' {

    BeforeEach { & $script:Module { Clear-SPMIdentityMap } }

    It 'charge les correspondances et compte les exclusions' {
        $r = & $script:Module { param($p) Import-SPMIdentityMap -Path $p } $script:MapPath
        $r.Mapped | Should -Be 2
        $r.Excluded | Should -Be 1
        $r.Total | Should -Be 3
    }

    It 'refuse un CSV sans les colonnes attendues' {
        $bad = Join-Path $script:TempDir 'bad.csv'
        "Utilisateur,Cible`na,b" | Set-Content -LiteralPath $bad -Encoding utf8
        { & $script:Module { param($p) Import-SPMIdentityMap -Path $p } $bad } | Should -Throw '*SourceLogin*'
    }

    It 'échoue explicitement si le fichier est absent' {
        { & $script:Module { Import-SPMIdentityMap -Path 'Z:\absent.csv' } } | Should -Throw '*introuvable*'
    }
}

Describe 'Resolve-SPMIdentity' {

    Context 'avec table de correspondance' {

        BeforeEach {
            & $script:Module { Clear-SPMIdentityMap }
            & $script:Module { param($p) Import-SPMIdentityMap -Path $p | Out-Null } $script:MapPath
        }

        It 'traduit un UPN mappé' {
            & $script:Module { Resolve-SPMIdentity -LoginName 'jean@ancien.com' } |
                Should -Be 'jean.dupont@nouveau.com'
        }

        It 'traduit une revendication complète vers la même cible' {
            & $script:Module { Resolve-SPMIdentity -LoginName 'i:0#.f|membership|jean@ancien.com' } |
                Should -Be 'jean.dupont@nouveau.com'
        }

        It 'retourne $null pour une identité explicitement exclue' {
            & $script:Module { Resolve-SPMIdentity -LoginName 'parti@ancien.com' } | Should -BeNullOrEmpty
        }

        It 'retourne l''identité source si non mappée et mode souple' {
            & $script:Module { Resolve-SPMIdentity -LoginName 'inconnu@ancien.com' } | Should -Be 'inconnu@ancien.com'
        }

        It 'retourne $null si non mappée et -RequireMapping' {
            & $script:Module { Resolve-SPMIdentity -LoginName 'inconnu@ancien.com' -RequireMapping } |
                Should -BeNullOrEmpty
        }

        It 'mémorise les identités non résolues pour rapport' {
            & $script:Module { Clear-SPMIdentityMap }
            & $script:Module { param($p) Import-SPMIdentityMap -Path $p | Out-Null } $script:MapPath
            & $script:Module { Resolve-SPMIdentity -LoginName 'fantome@ancien.com' } | Out-Null
            $unmapped = & $script:Module { Get-SPMUnmappedIdentity }
            $unmapped | Should -Contain 'fantome@ancien.com'
        }
    }

    Context 'sans table de correspondance (migration intra-tenant)' {

        BeforeEach { & $script:Module { Clear-SPMIdentityMap } }

        It 'retourne l''identité inchangée' {
            & $script:Module { Resolve-SPMIdentity -LoginName 'jean@contoso.com' } | Should -Be 'jean@contoso.com'
        }

        It 'retourne $null en mode strict, car rien ne prouve la correspondance' {
            & $script:Module { Resolve-SPMIdentity -LoginName 'jean@contoso.com' -RequireMapping } |
                Should -BeNullOrEmpty
        }
    }
}
