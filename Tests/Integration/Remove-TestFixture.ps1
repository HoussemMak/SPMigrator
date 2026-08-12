#Requires -Version 7.4
<#
.SYNOPSIS
    Supprime les bibliothèques créées par le scénario de test.

.DESCRIPTION
    Refuse de supprimer une bibliothèque dont le nom ne correspond pas au motif
    de test : une erreur de frappe ne doit pas coûter une bibliothèque de
    production. Le motif est explicite et modifiable, mais jamais implicite.

.PARAMETER LibraryName
    Une ou plusieurs bibliothèques à supprimer.

.PARAMETER AllowAnyName
    Lève la protection de nommage. À n'utiliser qu'en connaissance de cause.

.EXAMPLE
    ./Tests/Integration/Remove-TestFixture.ps1 -SiteUrl $site -LibraryName 'SPM-Test-Source','SPM-Test-Cible' -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][string]$SiteUrl,
    [Parameter(Mandatory)][string[]]$LibraryName,
    [string]$ClientId = $env:SPM_CLIENT_ID,
    [string]$Tenant = $env:SPM_TENANT,
    [string]$Thumbprint = $env:SPM_CERT_THUMBPRINT,
    [string]$SafetyPattern = '^SPM-Test-',
    [switch]$AllowAnyName
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'SPMigrator/SPMigrator.psd1') -Force

# Garde-fou de nommage avant toute connexion : inutile d'ouvrir une session
# pour découvrir qu'on s'apprêtait à supprimer la mauvaise bibliothèque.
if (-not $AllowAnyName) {
    $unsafe = @($LibraryName | Where-Object { $_ -notmatch $SafetyPattern })
    if ($unsafe) {
        throw "Refus de suppression : $($unsafe -join ', ') ne correspond(ent) pas au motif de test '$SafetyPattern'. " +
        "Verifiez le nom, ou passez -AllowAnyName si l'intention est bien celle-la."
    }
}

$connectSplat = @{ Url = $SiteUrl; ClientId = $ClientId }
if ($Thumbprint) {
    if (-not $Tenant) { throw 'Tenant est obligatoire avec un certificat.' }
    $connectSplat.Thumbprint = $Thumbprint
    $connectSplat.Tenant = $Tenant
}
else { $connectSplat.Interactive = $true }

$conn = Connect-SPMSite @connectSplat

foreach ($library in $LibraryName) {
    $list = Invoke-SPMWithRetry -Operation 'Get-PnPList' -PassThruErrors -ScriptBlock {
        Get-PnPList -Identity $library -Connection $conn -ErrorAction Stop
    }

    if (-not $list) {
        Write-Host "  $library : absente, rien a faire." -ForegroundColor DarkGray
        continue
    }

    $itemCount = $list.ItemCount
    if ($PSCmdlet.ShouldProcess("$library ($itemCount element(s))", 'Supprimer la bibliotheque')) {
        Invoke-SPMWithRetry -Operation 'Remove-PnPList' -ScriptBlock {
            Remove-PnPList -Identity $library -Force -Connection $conn -ErrorAction Stop
        } | Out-Null
        Write-Host "  $library supprimee ($itemCount element(s))." -ForegroundColor Green
    }
}

Write-Host ''
Write-Host 'Les elements supprimes restent dans la corbeille du site.' -ForegroundColor Gray
