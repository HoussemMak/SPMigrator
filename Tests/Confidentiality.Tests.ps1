#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

<#
    Le garde-fou de confidentialité est lui-même testé : c'est la dernière
    barrière avant publication, et un garde-fou qui laisse passer une fuite est
    pire que pas de garde-fou du tout, puisqu'il inspire une fausse confiance.

    Chaque test crée un dépôt Git jetable, y place un fichier piégé, et vérifie
    que le contrôle réagit comme attendu.
#>

BeforeAll {
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    $script:Guard = Join-Path $script:RepoRoot 'tools/Test-Confidentiality.ps1'

    function New-TestRepo {
        param([hashtable]$Files)

        $dir = Join-Path ([System.IO.Path]::GetTempPath()) "spm-conf-$([guid]::NewGuid().ToString('N').Substring(0,8))"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $dir 'tools') -Force | Out-Null
        Copy-Item $script:Guard (Join-Path $dir 'tools/Test-Confidentiality.ps1')

        foreach ($name in $Files.Keys) {
            $target = Join-Path $dir $name
            $parent = Split-Path -Parent $target
            if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            Set-Content -LiteralPath $target -Value $Files[$name] -Encoding utf8
        }

        Push-Location $dir
        try {
            git init --quiet 2>&1 | Out-Null
            git add -A 2>&1 | Out-Null
        }
        finally { Pop-Location }

        return $dir
    }

    function Invoke-Guard {
        <#
            Le contrôle est lancé dans un processus séparé : il se termine par
            `exit 1` en cas de fuite, ce qui interromprait la session Pester s'il
            était appelé en ligne.
        #>
        param([string]$RepoPath)

        $guard = Join-Path $RepoPath 'tools/Test-Confidentiality.ps1'
        $output = & pwsh -NoProfile -File $guard -Path $RepoPath -AsJson 2>&1
        $text = ($output | ForEach-Object { "$_" }) -join "`n"

        # Isoler le bloc JSON : le script peut aussi émettre des avertissements.
        $start = $text.IndexOf('{')
        $end = $text.LastIndexOf('}')
        if ($start -lt 0 -or $end -le $start) { return $null }

        try { return $text.Substring($start, $end - $start + 1) | ConvertFrom-Json }
        catch { return $null }
    }

    $script:Repos = [System.Collections.Generic.List[string]]::new()
}

AfterAll {
    foreach ($r in $script:Repos) {
        if (Test-Path $r) { Remove-Item -LiteralPath $r -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Garde-fou de confidentialité' -Tag 'Confidentiality' {

    Context 'Détecte ce qui ne doit jamais être publié' {

        It 'détecte <Rule>' -ForEach @(
            @{ Rule = 'un tenant SharePoint réel'
                File = 'doc.md'; Body = 'Voir https://acmecorp-reel.sharepoint.com/sites/RH pour la config.'
            }
            @{ Rule = 'un tenant onmicrosoft réel'
                File = 'doc.md'; Body = 'TenantId : acmecorp-reel.onmicrosoft.com'
            }
            # GUID volontairement synthetique : jamais un identifiant reel, meme en fixture.
            @{ Rule = 'un ClientId non nul'
                File = 'script.ps1'; Body = '$ClientId = "deadbeef-1234-5678-9abc-def012345678"'
            }
            @{ Rule = 'une empreinte de certificat'
                File = 'script.ps1'; Body = '$Thumbprint = "A1B2C3D4E5F60718293A4B5C6D7E8F90A1B2C3D4"'
            }
            @{ Rule = 'un secret en clair'
                File = 'conf.json'; Body = '{ "ClientSecret": "sUp3rS3cr3tV4lue" }'
            }
            @{ Rule = 'un Content Type ID réel'
                File = 'doc.md'; Body = 'ID: 0x0120D52000F768924403A68D41B19E6E8B3F81E12A00D4E632A316C89B4EA8128FF4ECE435B5'
            }
            @{ Rule = 'un chemin UNC interne'
                File = 'plan.json'; Body = '{ "path": "\\\\SRV-FICHIERS-PROD\\Direction" }'
            }
            @{ Rule = 'une restriction de licence contradictoire'
                File = 'README.md'; Body = 'Licence : Usage interne AcmeCorp'
            }
        ) {
            $repo = New-TestRepo @{ $File = $Body }
            $script:Repos.Add($repo)

            $result = Invoke-Guard -RepoPath $repo
            $result | Should -Not -BeNullOrEmpty
            $result.Ok | Should -BeFalse -Because "le motif « $Rule » doit être détecté"
            @($result.Findings).Count | Should -BeGreaterThan 0
        }
    }

    Context 'Ne crie pas au loup sur les valeurs neutres' {

        It 'accepte <Case>' -ForEach @(
            @{ Case = 'le tenant de démonstration'
                File = 'doc.md'; Body = 'https://contoso.sharepoint.com/sites/Demo'
            }
            @{ Case = 'un GUID nul'
                File = 'script.ps1'; Body = '$ClientId = "00000000-0000-0000-0000-000000000000"'
            }
            @{ Case = 'une substitution de variable'
                File = 'plan.json'; Body = '{ "clientId": "${SPM_CLIENT_ID}", "thumbprint": "${SPM_CERT_THUMBPRINT}" }'
            }
            @{ Case = 'un placeholder explicite'
                File = 'doc.md'; Body = 'Remplacez par <VOTRE-TENANT>.sharepoint.com'
            }
            @{ Case = 'le Content Type ID d''exemple'
                File = 'doc.md'; Body = 'ContentTypeId : 0x0120D520<EXEMPLE-CONTENT-TYPE-ID>'
            }
            @{ Case = 'le partage de fichiers d''exemple'
                File = 'plan.json'; Body = '{ "path": "\\\\serveur-fichiers\\Direction" }'
            }
        ) {
            $repo = New-TestRepo @{ $File = $Body }
            $script:Repos.Add($repo)

            $result = Invoke-Guard -RepoPath $repo
            $result | Should -Not -BeNullOrEmpty
            $result.Ok | Should -BeTrue -Because "« $Case » est une valeur neutre : $(@($result.Findings) | ForEach-Object { $_.Value })"
        }
    }

    Context 'Le dépôt réel' {

        It 'ne contient aucune donnée confidentielle' {
            $result = Invoke-Guard -RepoPath $script:RepoRoot
            $result | Should -Not -BeNullOrEmpty

            if (-not $result.Ok) {
                $detail = @($result.Findings) | ForEach-Object { "$($_.File):$($_.Line) -> $($_.Value)" }
                throw "Fuites detectees dans le depot :`n  $($detail -join "`n  ")"
            }

            $result.Ok | Should -BeTrue
            $result.Scanned | Should -BeGreaterThan 20
        }
    }
}
