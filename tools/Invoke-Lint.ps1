#Requires -Version 7.4
<#
.SYNOPSIS
    Analyse statique du dépôt, avec le périmètre et la sévérité du projet.

.DESCRIPTION
    Source unique de vérité pour le lint. Le contrôle local, le script de
    publication et l'intégration continue appellent tous ce script : une règle
    ne peut donc pas être appliquée d'un côté et pas de l'autre.

    Un seul périmètre, une seule exigence : module, tests et outils, zéro
    diagnostic — Error ET Warning, règles de mise en forme comprises.

    Le régime dérogatoire qui tolérait le style de legacy/ a disparu avec le
    dossier : tout ce qui reste suivi est du code actif, tenu au même standard.

.PARAMETER Path
    Racine du dépôt. Par défaut, le dossier parent de ce script.

.PARAMETER Fix
    Applique la mise en forme automatique au périmètre actif avant d'analyser.

.EXAMPLE
    ./tools/Invoke-Lint.ps1

.EXAMPLE
    ./tools/Invoke-Lint.ps1 -Fix

.OUTPUTS
    Objet { Ok, Files, Issues }. Code de sortie 1 si un diagnostic subsiste.
#>
[CmdletBinding()]
param(
    [string]$Path = (Split-Path $PSScriptRoot -Parent),
    [switch]$Fix,
    [switch]$Quiet,

    # Interne : empêche la relance en processus enfant de se relancer elle-même.
    [switch]$NoRelaunch
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# PSScriptAnalyzer expose des cmdlets portées par une assembly .NET. Quand un
# hôte a déjà chargé cette assembly depuis un autre emplacement — le terminal
# intégré de VS Code le fait, son extension PowerShell embarquant sa propre
# copie — .NET refuse d'en charger une seconde du même nom, et Import-Module
# échoue :
#
#   Could not load file or assembly 'Microsoft.Windows.PowerShell.ScriptAnalyzer'
#   Assembly with same name is already loaded
#
# Le module devient alors inutilisable DANS CETTE SESSION, quelle que soit la
# version installée. Un processus enfant, lui, part d'une table d'assemblys
# vierge. On relance donc l'analyse dedans plutôt que d'exiger de l'opérateur
# qu'il change de terminal.
# ---------------------------------------------------------------------------
if (-not (Get-Command Invoke-ScriptAnalyzer -ErrorAction SilentlyContinue)) {
    try {
        Import-Module PSScriptAnalyzer -ErrorAction Stop
    }
    catch {
        # L'échec n'est pas fatal ici : le bloc suivant décide de relancer dans
        # un processus neuf. On garde la cause pour -Verbose.
        Write-Verbose "Import de PSScriptAnalyzer refusé : $($_.Exception.Message)"
    }
}

if (-not (Get-Command Invoke-ScriptAnalyzer -ErrorAction SilentlyContinue)) {
    if ($NoRelaunch) {
        throw "PSScriptAnalyzer est introuvable. Installez-le : Install-Module PSScriptAnalyzer -Scope CurrentUser"
    }

    if (-not $Quiet) {
        Write-Host 'PSScriptAnalyzer inutilisable dans cette session (assembly deja chargee par l hote).' -ForegroundColor Yellow
        Write-Host 'Relance de l analyse dans un processus neuf.' -ForegroundColor Yellow
    }

    $pwsh = (Get-Process -Id $PID).Path
    $arguments = @('-NoProfile', '-NonInteractive', '-File', $PSCommandPath, '-Path', $Path, '-NoRelaunch')
    if ($Fix) { $arguments += '-Fix' }
    if ($Quiet) { $arguments += '-Quiet' }

    & $pwsh @arguments
    exit $LASTEXITCODE
}

Push-Location $Path
try {
    $settings = Join-Path $Path 'PSScriptAnalyzerSettings.psd1'
    $excluded = '[\\/](Archive-Scripts|Archive-ValidationScripts|TryandTest|local|\.git)[\\/]'

    $files = @(Get-ChildItem -Path $Path -Recurse -Include '*.ps1', '*.psm1', '*.psd1' -File |
            Where-Object { $_.FullName -notmatch $excluded })

    # ------------------------------------------------------- mise en forme
    if ($Fix) {
        $formatted = 0
        foreach ($file in $files) {
            $source = [System.IO.File]::ReadAllText($file.FullName)
            try {
                $result = Invoke-Formatter -ScriptDefinition $source -Settings $settings
            }
            catch {
                Write-Warning "Mise en forme impossible : $($file.Name) — $($_.Exception.Message)"
                continue
            }
            if (-not $result -or $result -eq $source) {
                # Deja bien formate : on reecrit tout de meme pour garantir le
                # BOM. Sans cela, un fichier correctement formate mais encode
                # sans BOM echoue a l analyse, et -Fix ne le corrige jamais.
                $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
                $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
                if (-not $hasBom) {
                    [System.IO.File]::WriteAllText($file.FullName, $source, (New-Object System.Text.UTF8Encoding($true)))
                    $formatted++
                }
                continue
            }

            $errors = $null
            [System.Management.Automation.Language.Parser]::ParseInput($result, [ref]$null, [ref]$errors) | Out-Null
            if ($errors.Count) {
                Write-Warning "Mise en forme ignorée (casserait la syntaxe) : $($file.Name)"
                continue
            }

            # UTF-8 avec BOM : le contenu est majoritairement en français.
            [System.IO.File]::WriteAllText($file.FullName, $result, (New-Object System.Text.UTF8Encoding($true)))
            $formatted++
        }
        if (-not $Quiet) { Write-Host "Mise en forme : $formatted fichier(s) modifie(s)." -ForegroundColor Gray }
    }

    # ----------------------------------------------------------- analyse
    $issues = @(foreach ($file in $files) {
            Invoke-ScriptAnalyzer -Path $file.FullName -Settings $settings -ErrorAction SilentlyContinue
        })

    $result = [pscustomobject]@{
        Ok     = ($issues.Count -eq 0)
        Files  = $files.Count
        Issues = $issues
    }

    if (-not $Quiet) {
        if ($result.Ok) {
            Write-Host "Analyse statique : $($files.Count) fichier(s) sans diagnostic." -ForegroundColor Green
        }
        else {
            Write-Host "$($issues.Count) diagnostic(s)" -ForegroundColor Red
            $issues | Select-Object -First 40 | ForEach-Object {
                Write-Host "  $($_.ScriptName):$($_.Line) [$($_.RuleName)] $($_.Message)"
            }
        }
    }

    if (-not $result.Ok) { exit 1 }
    return $result
}
finally {
    Pop-Location
}
