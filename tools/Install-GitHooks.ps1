#Requires -Version 7.4
<#
.SYNOPSIS
    Installe les crochets Git du projet.

.DESCRIPTION
    Installe un crochet `pre-commit` qui refuse tout commit contenant une donnée
    confidentielle. C'est la barrière la plus utile du projet : une fois qu'une
    donnée client est entrée dans un commit, elle y reste — même supprimée dans
    un commit ultérieur, elle demeure dans l'historique et dans tout clone.

    Le crochet appelle `tools/Test-Confidentiality.ps1`. Il est volontairement
    court : toute la logique vit dans le script, testable et versionné.

.EXAMPLE
    ./tools/Install-GitHooks.ps1

.NOTES
    Les crochets Git ne sont pas versionnés par Git lui-même : chaque personne
    qui clone le dépôt doit exécuter ce script une fois. Le README le rappelle.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$RepositoryRoot = (Split-Path $PSScriptRoot -Parent)
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$hooksDir = Join-Path $RepositoryRoot '.git/hooks'
if (-not (Test-Path -LiteralPath $hooksDir)) {
    throw "Dossier .git/hooks introuvable : $hooksDir. Êtes-vous à la racine d'un dépôt Git ?"
}

$hookPath = Join-Path $hooksDir 'pre-commit'

$hook = @'
#!/bin/sh
# Crochet pre-commit du projet SPMigrator.
# Refuse tout commit contenant une donnee confidentielle.
# Installe par tools/Install-GitHooks.ps1 — ne pas editer directement.

if command -v pwsh >/dev/null 2>&1; then
    PWSH=pwsh
elif command -v powershell >/dev/null 2>&1; then
    PWSH=powershell
else
    echo "pre-commit : PowerShell introuvable, controle de confidentialite IGNORE." >&2
    echo "             Installez PowerShell 7 ou executez le controle a la main." >&2
    exit 0
fi

"$PWSH" -NoProfile -ExecutionPolicy Bypass -File "./tools/Test-Confidentiality.ps1"
status=$?

if [ $status -ne 0 ]; then
    echo "" >&2
    echo "COMMIT REFUSE : donnee confidentielle detectee." >&2
    echo "Corrigez les occurrences ci-dessus, ou deplacez le fichier dans local/." >&2
    echo "Contournement (a n'utiliser qu'en connaissance de cause) : git commit --no-verify" >&2
    exit 1
fi

exit 0
'@

if ($PSCmdlet.ShouldProcess($hookPath, 'Installer le crochet pre-commit')) {
    # LF obligatoire : Git exécute le crochet via sh, qui rejette les CRLF.
    [System.IO.File]::WriteAllText($hookPath, ($hook -replace "`r`n", "`n"), (New-Object System.Text.UTF8Encoding($false)))

    if ($IsLinux -or $IsMacOS) {
        chmod +x $hookPath
    }

    Write-Host "Crochet pre-commit installe : $hookPath" -ForegroundColor Green
    Write-Host 'Test : ./tools/Test-Confidentiality.ps1' -ForegroundColor Gray
}
