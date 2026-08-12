#Requires -Version 7.4
<#
.SYNOPSIS
    Valide le manifeste du module sans exiger l'installation de ses dépendances.

.DESCRIPTION
    `Test-ModuleManifest` refuse un manifeste dont les `RequiredModules` ne sont
    pas installés localement. C'est le bon comportement à l'installation, mais
    pas en intégration continue : les tests du projet sont conçus pour ne
    toucher aucun tenant SharePoint, donc PnP.PowerShell — plus de 100 Mo — n'y
    est volontairement pas installé.

    Ce script lit le manifeste comme une simple structure de données et vérifie
    ce qui compte réellement :

      * les champs obligatoires pour une publication PSGallery
      * la cohérence entre FunctionsToExport et les fichiers de Public/
      * l'absence de caractère générique dans les exports (ils ralentissent
        l'import et masquent les fonctions oubliées)
      * un numéro de version exploitable
      * la présence d'une entrée correspondante dans le CHANGELOG
      * l'absence de placeholder dans les URL

.PARAMETER Path
    Racine du dépôt.

.PARAMETER ExpectedOwner
    Compte GitHub attendu dans ProjectUri / LicenseUri. En CI, passer
    ($env:GITHUB_REPOSITORY -split '/')[0].

.EXAMPLE
    ./tools/Test-Manifest.ps1

.OUTPUTS
    Objet { Ok, Version, Problems }. Code de sortie 1 si un problème est trouvé.
#>
[CmdletBinding()]
param(
    [string]$Path = (Split-Path $PSScriptRoot -Parent),
    [string]$ExpectedOwner,
    [switch]$Quiet
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Push-Location $Path
try {
    $manifestPath = Join-Path $Path 'SPMigrator/SPMigrator.psd1'
    if (-not (Test-Path -LiteralPath $manifestPath)) {
        throw "Manifeste introuvable : $manifestPath"
    }

    $problems = [System.Collections.Generic.List[string]]::new()

    # Lecture en tant que données : aucune dépendance n'est résolue.
    $manifest = Import-PowerShellDataFile -LiteralPath $manifestPath

    # ------------------------------------------------- champs obligatoires
    foreach ($key in 'RootModule', 'ModuleVersion', 'GUID', 'Author', 'Description',
        'PowerShellVersion', 'FunctionsToExport') {
        if (-not $manifest.ContainsKey($key) -or -not $manifest[$key]) {
            $problems.Add("Champ obligatoire manquant ou vide : $key")
        }
    }

    # ------------------------------------------------------------- version
    $version = $null
    if ($manifest.ContainsKey('ModuleVersion')) {
        if (-not [version]::TryParse($manifest.ModuleVersion, [ref]$version)) {
            $problems.Add("ModuleVersion n'est pas un numéro de version valide : $($manifest.ModuleVersion)")
        }
    }

    # ------------------------------------------------------------- exports
    $exported = @($manifest.FunctionsToExport)
    if ($exported -contains '*') {
        $problems.Add("FunctionsToExport contient '*' : listez explicitement les fonctions.")
    }

    $publicDir = Join-Path $Path 'SPMigrator/Public'
    if (Test-Path -LiteralPath $publicDir) {
        $onDisk = @(Get-ChildItem -LiteralPath $publicDir -Filter '*.ps1' -File | Select-Object -ExpandProperty BaseName)

        $missing = @($onDisk | Where-Object { $_ -notin $exported })
        if ($missing) {
            $problems.Add("Fonctions présentes dans Public/ mais absentes de FunctionsToExport : $($missing -join ', ')")
        }

        # Une fonction exportée sans fichier correspondant est soit une fonction
        # du socle (légitime), soit un vestige. On ne signale que si le fichier
        # n'existe nulle part dans le module.
        $allDefined = @(
            Get-ChildItem -LiteralPath (Join-Path $Path 'SPMigrator') -Recurse -Filter '*.ps1' -File |
                ForEach-Object {
                    $errors = $null
                    $ast = [System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$null, [ref]$errors)
                    if ($errors.Count) { return }
                    $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
                        ForEach-Object { $_.Name }
                    }
        )

        $orphans = @($exported | Where-Object { $_ -notin $allDefined })
        if ($orphans) {
            $problems.Add("Fonctions exportées mais définies nulle part : $($orphans -join ', ')")
        }
    }

    # ---------------------------------------------------------- CHANGELOG
    $changelogPath = Join-Path $Path 'CHANGELOG.md'
    if (Test-Path -LiteralPath $changelogPath) {
        $changelog = Get-Content -LiteralPath $changelogPath -Raw
        if ($version -and $changelog -notmatch [regex]::Escape("[$($manifest.ModuleVersion)]")) {
            $problems.Add("CHANGELOG.md ne contient pas d'entrée pour la version $($manifest.ModuleVersion)")
        }
    }
    else {
        $problems.Add('CHANGELOG.md est absent.')
    }

    # ---------------------------------------------------------------- URL
    $privateData = if ($manifest.ContainsKey('PrivateData')) { $manifest.PrivateData } else { $null }
    $psData = if ($privateData -and $privateData.ContainsKey('PSData')) { $privateData.PSData } else { $null }

    if (-not $psData) {
        $problems.Add('PrivateData.PSData est absent : les métadonnées PSGallery ne seront pas publiées.')
    }
    else {
        foreach ($field in 'ProjectUri', 'LicenseUri') {
            if (-not $psData.ContainsKey($field) -or -not $psData[$field]) {
                $problems.Add("PrivateData.PSData.$field est absent.")
                continue
            }

            $url = [string]$psData[$field]
            $owner = [regex]::Match($url, 'github\.com/([^/]+)/').Groups[1].Value

            if (-not $owner) {
                $problems.Add("$field n'est pas une URL GitHub exploitable : $url")
            }
            elseif ($ExpectedOwner -and $owner -ne $ExpectedOwner) {
                $problems.Add("$field désigne '$owner' alors que le dépôt appartient à '$ExpectedOwner' : $url")
            }
        }

        if (-not $psData.ContainsKey('Tags') -or -not @($psData.Tags).Count) {
            $problems.Add('PrivateData.PSData.Tags est vide : le module sera introuvable sur PSGallery.')
        }
    }

    $result = [pscustomobject]@{
        Ok       = ($problems.Count -eq 0)
        Version  = $manifest.ModuleVersion
        Exported = $exported.Count
        Problems = $problems.ToArray()
    }

    if (-not $Quiet) {
        if ($result.Ok) {
            Write-Host "Manifeste : SPMigrator v$($result.Version), $($result.Exported) fonction(s) exportee(s) — conforme." -ForegroundColor Green
        }
        else {
            Write-Host "Manifeste : $($problems.Count) probleme(s)" -ForegroundColor Red
            $problems | ForEach-Object { Write-Host "  $_" }
        }
    }

    if (-not $result.Ok) { exit 1 }
    return $result
}
finally {
    Pop-Location
}
