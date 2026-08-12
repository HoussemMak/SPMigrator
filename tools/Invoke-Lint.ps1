#Requires -Version 7.4
<#
.SYNOPSIS
    Analyse statique du dépôt, avec le périmètre et la sévérité du projet.

.DESCRIPTION
    Source unique de vérité pour le lint. Le contrôle local, le script de
    publication et l'intégration continue appellent tous ce script : une règle
    ne peut donc pas être appliquée d'un côté et pas de l'autre.

    Deux périmètres, deux exigences :

      * périmètre actif  — module, scripts, tests, outils : zéro diagnostic
        (Error ET Warning), règles de mise en forme comprises.
      * legacy/          — générations historiques conservées telles quelles :
        aucune erreur tolérée, mais le style n'est pas imposé. Les reformater
        n'apporterait rien et rendrait leur historique illisible.

.PARAMETER Path
    Racine du dépôt. Par défaut, le dossier parent de ce script.

.PARAMETER Fix
    Applique la mise en forme automatique au périmètre actif avant d'analyser.

.EXAMPLE
    ./tools/Invoke-Lint.ps1

.EXAMPLE
    ./tools/Invoke-Lint.ps1 -Fix

.OUTPUTS
    Objet { Ok, Active, Legacy }. Code de sortie 1 si un diagnostic subsiste.
#>
[CmdletBinding()]
param(
    [string]$Path = (Split-Path $PSScriptRoot -Parent),
    [switch]$Fix,
    [switch]$Quiet
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module PSScriptAnalyzer -ErrorAction Stop

Push-Location $Path
try {
    $settings = Join-Path $Path 'PSScriptAnalyzerSettings.psd1'
    $excluded = '[\\/](Archive-Scripts|Archive-ValidationScripts|TryandTest|local|\.git)[\\/]'

    $all = Get-ChildItem -Path $Path -Recurse -Include '*.ps1', '*.psm1', '*.psd1' -File |
        Where-Object { $_.FullName -notmatch $excluded }

    $legacyPattern = '[\\/]legacy[\\/]'
    $active = @($all | Where-Object { $_.FullName -notmatch $legacyPattern })
    $legacy = @($all | Where-Object { $_.FullName -match $legacyPattern })

    # ------------------------------------------------------- mise en forme
    if ($Fix) {
        $formatted = 0
        foreach ($file in $active) {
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
    $activeIssues = foreach ($file in $active) {
        Invoke-ScriptAnalyzer -Path $file.FullName -Settings $settings -ErrorAction SilentlyContinue
    }
    $legacyIssues = foreach ($file in $legacy) {
        Invoke-ScriptAnalyzer -Path $file.FullName -Severity Error -ErrorAction SilentlyContinue
    }

    $activeIssues = @($activeIssues)
    $legacyIssues = @($legacyIssues)

    $result = [pscustomobject]@{
        Ok           = ($activeIssues.Count -eq 0 -and $legacyIssues.Count -eq 0)
        ActiveFiles  = $active.Count
        LegacyFiles  = $legacy.Count
        ActiveIssues = $activeIssues
        LegacyIssues = $legacyIssues
    }

    if (-not $Quiet) {
        if ($result.Ok) {
            Write-Host "Analyse statique : $($active.Count) fichier(s) actif(s) sans diagnostic, $($legacy.Count) fichier(s) legacy sans erreur." -ForegroundColor Green
        }
        else {
            if ($activeIssues.Count) {
                Write-Host "Perimetre actif : $($activeIssues.Count) diagnostic(s)" -ForegroundColor Red
                $activeIssues | Select-Object -First 40 | ForEach-Object {
                    Write-Host "  $($_.ScriptName):$($_.Line) [$($_.RuleName)] $($_.Message)"
                }
            }
            if ($legacyIssues.Count) {
                Write-Host "legacy/ : $($legacyIssues.Count) ERREUR(S)" -ForegroundColor Red
                $legacyIssues | Select-Object -First 20 | ForEach-Object {
                    Write-Host "  $($_.ScriptName):$($_.Line) [$($_.RuleName)] $($_.Message)"
                }
            }
        }
    }

    if (-not $result.Ok) { exit 1 }
    return $result
}
finally {
    Pop-Location
}
