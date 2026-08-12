#Requires -Version 7.4
<#
.SYNOPSIS
    Shim de compatibilité : redirige vers le module SPMigrator.

.DESCRIPTION
    Le socle technique a été déplacé dans SPMigrator/Private/Core.ps1.
    Ce fichier existe uniquement pour que les scripts historiques qui font
        Import-Module .\SPM.Common.psm1
    continuent de fonctionner sans modification.

    Nouveau code : importez directement SPMigrator.
#>

$modulePath = Join-Path $PSScriptRoot 'SPMigrator\SPMigrator.psd1'
if (-not (Test-Path -LiteralPath $modulePath)) {
    throw "Module SPMigrator introuvable : $modulePath"
}

Import-Module $modulePath -Force -Global -DisableNameChecking