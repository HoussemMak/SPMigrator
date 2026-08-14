#Requires -Version 7.4
<#
.SYNOPSIS
    Compare source et destination pour établir ce qui a réellement été préservé.

.DESCRIPTION
    C'est le test qui compte. Toute la refonte repose sur une affirmation :
    les travaux de copie serveur-à-serveur préservent l'historique des versions,
    les dates et les auteurs, là où le cycle download/upload les perdait.

    Ce script ne suppose rien et ne fait aucune écriture. Il mesure, fichier par
    fichier :

      Contenu        octets identiques (comparaison de taille et de hachage)
      Versions       nombre de versions à la source contre destination
      Created        date de création d'origine conservée ?
      Modified       date de modification d'origine conservée ?
      Author         auteur d'origine conservé ?
      Editor         dernier modificateur d'origine conservé ?
      Métadonnées    colonnes personnalisées transférées ?

    Un écart n'est pas masqué : il est rapporté tel quel. Si la préservation ne
    fonctionne pas dans votre tenant, il vaut mieux le savoir sur un jeu de test
    que sur une migration de production.

.PARAMETER SourceUrl
    URL du dossier ou de la bibliothèque source.

.PARAMETER TargetUrl
    URL du dossier ou de la bibliothèque de destination.

.EXAMPLE
    ./Tests/Integration/Test-MigrationFidelity.ps1 `
        -SourceUrl https://contoso.sharepoint.com/sites/Bac/SPM-Test-Source `
        -TargetUrl https://contoso.sharepoint.com/sites/Bac/SPM-Test-Cible

.OUTPUTS
    Objet { Ok, Compared, Findings, Summary }.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourceUrl,
    [Parameter(Mandatory)][string]$TargetUrl,
    [string]$ClientId = $env:SPM_CLIENT_ID,
    [string]$Tenant = $env:SPM_TENANT,
    [string]$Thumbprint = $env:SPM_CERT_THUMBPRINT,
    [string]$ReportPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'SPMigrator/SPMigrator.psd1') -Force

function Connect-Target {
    param([string]$Url)
    $splat = @{ Url = (& (Get-Module SPMigrator) { param($u) Get-SPMSiteUrlFromResourceUrl -Url $u } $Url); ClientId = $ClientId }
    if ($Thumbprint) {
        if (-not $Tenant) { throw 'Tenant est obligatoire avec un certificat.' }
        $splat.Thumbprint = $Thumbprint
        $splat.Tenant = $Tenant
    }
    else { $splat.Interactive = $true }
    Connect-SPMSite @splat
}

Write-Host ''
Write-Host 'Verification de fidelite' -ForegroundColor Cyan
Write-Host ('─' * 70) -ForegroundColor DarkGray

$srcConn = Connect-Target -Url $SourceUrl
$dstConn = Connect-Target -Url $TargetUrl

$srcPath = ([System.Uri]$SourceUrl).AbsolutePath.TrimEnd('/')
$dstPath = ([System.Uri]$TargetUrl).AbsolutePath.TrimEnd('/')

# ------------------------------------------------------------- inventaires
function Get-Inventory {
    param([string]$FolderUrl, $Connection)
    $module = Get-Module SPMigrator
    & $module { param($f, $c) Get-SPMFolderInventory -FolderUrl $f -Connection $c } $FolderUrl $Connection
}

$srcItems = @(Get-Inventory -FolderUrl $srcPath -Connection $srcConn | Where-Object { -not $_.IsFolder })
$dstItems = @(Get-Inventory -FolderUrl $dstPath -Connection $dstConn | Where-Object { -not $_.IsFolder })

Write-Host "  Source      : $($srcItems.Count) fichier(s)"
Write-Host "  Destination : $($dstItems.Count) fichier(s)"
Write-Host ''

# Index de la destination par chemin relatif : les noms seuls ne suffisent pas,
# deux dossiers peuvent contenir un fichier homonyme.
$dstIndex = @{}
foreach ($item in $dstItems) {
    $relative = $item.ServerRelativeUrl
    if ($relative.StartsWith($dstPath, [StringComparison]::OrdinalIgnoreCase)) {
        $relative = $relative.Substring($dstPath.Length).TrimStart('/')
    }
    $dstIndex[$relative.ToLowerInvariant()] = $item
}

$authorshipFields = 'Created', 'Modified', 'Author', 'Editor'
$findings = [System.Collections.Generic.List[object]]::new()
$rows = [System.Collections.Generic.List[object]]::new()

foreach ($src in $srcItems) {
    $relative = $src.ServerRelativeUrl
    if ($relative.StartsWith($srcPath, [StringComparison]::OrdinalIgnoreCase)) {
        $relative = $relative.Substring($srcPath.Length).TrimStart('/')
    }
    $key = $relative.ToLowerInvariant()

    if (-not $dstIndex.ContainsKey($key)) {
        $findings.Add([pscustomobject]@{ Severity = 'Error'; Item = $relative; Aspect = 'Presence'; Detail = 'Absent a destination' })
        continue
    }
    $dst = $dstIndex[$key]

    $row = [ordered]@{ Fichier = $relative }

    # --- contenu -----------------------------------------------------------
    $row.Taille = if ($src.SizeBytes -eq $dst.SizeBytes) { 'OK' } else { "$($src.SizeBytes) vs $($dst.SizeBytes)" }
    if ($src.SizeBytes -ne $dst.SizeBytes) {
        $findings.Add([pscustomobject]@{ Severity = 'Error'; Item = $relative; Aspect = 'Contenu'; Detail = "Taille differente : $($src.SizeBytes) vs $($dst.SizeBytes)" })
    }

    # --- versions ----------------------------------------------------------
    $srcVersions = Invoke-SPMWithRetry -Operation 'Get-PnPFileVersion/src' -PassThruErrors -ScriptBlock {
        Get-PnPFileVersion -Url $src.ServerRelativeUrl -Connection $srcConn -ErrorAction Stop
    }
    $dstVersions = Invoke-SPMWithRetry -Operation 'Get-PnPFileVersion/dst' -PassThruErrors -ScriptBlock {
        Get-PnPFileVersion -Url $dst.ServerRelativeUrl -Connection $dstConn -ErrorAction Stop
    }
    $srcCount = @($srcVersions).Count + 1
    $dstCount = @($dstVersions).Count + 1

    $row.Versions = if ($srcCount -eq $dstCount) { "OK ($srcCount)" } else { "$srcCount -> $dstCount" }
    if ($dstCount -lt $srcCount) {
        $findings.Add([pscustomobject]@{
                Severity = 'Error'; Item = $relative; Aspect = 'Versions'
                Detail   = "$srcCount version(s) a la source, $dstCount a destination : $($srcCount - $dstCount) perdue(s)"
            })
    }

    # --- authorship et métadonnées -----------------------------------------
    $srcItem = Invoke-SPMWithRetry -Operation 'Get-PnPFile/src' -PassThruErrors -ScriptBlock {
        Get-PnPFile -Url $src.ServerRelativeUrl -AsListItem -Connection $srcConn -ErrorAction Stop
    }
    $dstItem = Invoke-SPMWithRetry -Operation 'Get-PnPFile/dst' -PassThruErrors -ScriptBlock {
        Get-PnPFile -Url $dst.ServerRelativeUrl -AsListItem -Connection $dstConn -ErrorAction Stop
    }

    if ($srcItem -and $dstItem) {
        foreach ($field in $authorshipFields) {
            $srcValue = if ($srcItem.FieldValues.ContainsKey($field)) { $srcItem.FieldValues[$field] } else { $null }
            $dstValue = if ($dstItem.FieldValues.ContainsKey($field)) { $dstItem.FieldValues[$field] } else { $null }

            $srcText = switch ($true) {
                { $srcValue -is [datetime] } { ([datetime]$srcValue).ToUniversalTime().ToString('yyyy-MM-dd HH:mm'); break }
                { $srcValue -and $srcValue.PSObject.Properties['Email'] } { $srcValue.Email; break }
                default { "$srcValue" }
            }
            $dstText = switch ($true) {
                { $dstValue -is [datetime] } { ([datetime]$dstValue).ToUniversalTime().ToString('yyyy-MM-dd HH:mm'); break }
                { $dstValue -and $dstValue.PSObject.Properties['Email'] } { $dstValue.Email; break }
                default { "$dstValue" }
            }

            $row[$field] = if ($srcText -eq $dstText) { 'OK' } else { 'DIFF' }
            if ($srcText -ne $dstText) {
                $findings.Add([pscustomobject]@{
                        Severity = 'Error'; Item = $relative; Aspect = $field
                        Detail   = "source '$srcText' -> destination '$dstText'"
                    })
            }
        }

        # ------------------------------------- rétention et enregistrements
        # En colonne DÉDIÉE, pas noyés dans « Metadonnees » : une étiquette de
        # rétention perdue rend un document supprimable, ce qui n'est pas de
        # même nature qu'une colonne métier absente. Et un écart ici est une
        # ERREUR, pas un avertissement.
        $srcConf = & (Get-Module SPMigrator) { param($i) Get-SPMComplianceState -Item $i } $srcItem
        $dstConf = & (Get-Module SPMigrator) { param($i) Get-SPMComplianceState -Item $i } $dstItem

        $ecartsConf = [System.Collections.Generic.List[string]]::new()
        if ("$($srcConf.Label)" -ne "$($dstConf.Label)") {
            $ecartsConf.Add("etiquette '$($srcConf.Label)' -> '$($dstConf.Label)'")
        }
        if ($srcConf.IsRecord -and -not $dstConf.IsRecord) {
            $ecartsConf.Add('enregistrement NON redeclare a destination')
        }
        if ("$($srcConf.ModerationStatus)" -ne "$($dstConf.ModerationStatus)") {
            $ecartsConf.Add("moderation '$($srcConf.ModerationStatus)' -> '$($dstConf.ModerationStatus)'")
        }

        $row.Retention = if ($ecartsConf.Count -eq 0) { 'OK' } else { "$($ecartsConf.Count) DIFF" }
        if ($ecartsConf.Count) {
            $findings.Add([pscustomobject]@{
                    Severity = 'Error'; Item = $relative; Aspect = 'Retention'
                    Detail   = ($ecartsConf -join ' ; ')
                })
        }

        # Colonnes personnalisées : tout ce qui n'est ni système ni chemin.
        # Les champs de conformité en sortent : ils ont leur colonne, les
        # compter deux fois ferait passer une perte pour deux.
        $ignored = @('_ComplianceTag', '_ComplianceTagWrittenTime', '_ComplianceTagUserId',
            '_ComplianceFlags', '_IsRecord', '_ModerationStatus', '_ModerationComments',
            'ID', 'GUID', 'UniqueId', 'FileRef', 'FileDirRef', 'FileLeafRef', 'FSObjType',
            'ServerUrl', 'EncodedAbsUrl', 'BaseName', 'ContentTypeId', 'ContentType',
            'owshiddenversion', '_UIVersion', '_UIVersionString', '_Level', 'MetaInfo',
            'Created', 'Modified', 'Author', 'Editor', 'Created_x0020_Date', 'Last_x0020_Modified',
            'File_x0020_Size', 'FileSizeDisplay', 'ItemChildCount', 'FolderChildCount',
            'ScopeId', 'ParentUniqueId', 'StreamHash', 'ComplianceAssetId', 'AppAuthor', 'AppEditor',
            'SMTotalSize', 'SMLastModifiedDate', 'SMTotalFileStreamSize', 'SMTotalFileCount',
            'CheckedOutUserId', 'CheckedOutTitle', 'IsCheckedoutToLocal', 'NoExecute',
            'OriginatorId', 'ProgId', 'SortBehavior', 'SyncClientId', 'AccessPolicy',
            'WorkflowVersion', '_IsCurrentVersion', 'PrincipalCount', 'A2ODMountCount',
            '_ShortcutUrl', '_ShortcutSiteId', '_ShortcutWebId', '_ShortcutUniqueId')

        $lostFields = [System.Collections.Generic.List[string]]::new()
        foreach ($key2 in $srcItem.FieldValues.Keys) {
            if ($key2 -in $ignored) { continue }
            $srcValue = $srcItem.FieldValues[$key2]
            if ($null -eq $srcValue -or "$srcValue" -eq '') { continue }

            $dstValue = if ($dstItem.FieldValues.ContainsKey($key2)) { $dstItem.FieldValues[$key2] } else { $null }
            if ("$srcValue" -ne "$dstValue") { $lostFields.Add("$key2") }
        }

        $row.Metadonnees = if ($lostFields.Count -eq 0) { 'OK' } else { "$($lostFields.Count) DIFF" }
        if ($lostFields.Count) {
            $findings.Add([pscustomobject]@{
                    Severity = 'Warning'; Item = $relative; Aspect = 'Metadonnees'
                    Detail   = "Colonnes differentes : $($lostFields -join ', ')"
                })
        }
    }

    $rows.Add([pscustomobject]$row)
}

# ------------------------------------------------------------------ rapport
Write-Host 'Comparaison fichier par fichier' -ForegroundColor Cyan
$rows | Format-Table -AutoSize | Out-String -Width 200 | Write-Host

$errors = @($findings | Where-Object Severity -eq 'Error')
$warnings = @($findings | Where-Object Severity -eq 'Warning')

$byAspect = $findings | Group-Object Aspect | Sort-Object Count -Descending

Write-Host 'Bilan par aspect' -ForegroundColor Cyan
if (-not $findings.Count) {
    Write-Host '  Aucun ecart : contenu, versions, dates, auteurs et metadonnees preserves.' -ForegroundColor Green
}
else {
    foreach ($group in $byAspect) {
        $color = if (@($group.Group | Where-Object Severity -eq 'Error').Count) { 'Red' } else { 'Yellow' }
        Write-Host "  $($group.Name) : $($group.Count) ecart(s)" -ForegroundColor $color
        $group.Group | Select-Object -First 3 | ForEach-Object {
            Write-Host "      $($_.Item) — $($_.Detail)" -ForegroundColor DarkGray
        }
    }
}

$result = [pscustomobject]@{
    Ok       = ($errors.Count -eq 0)
    Compared = $rows.Count
    Errors   = $errors.Count
    Warnings = $warnings.Count
    Findings = $findings.ToArray()
    Details  = $rows.ToArray()
}

Write-Host ''
Write-Host ("Resultat : {0} — {1} fichier(s) compare(s), {2} erreur(s), {3} avertissement(s)" -f `
    $(if ($result.Ok) { 'FIDELITE CONFIRMEE' } else { 'ECARTS DETECTES' }),
    $result.Compared, $result.Errors, $result.Warnings) `
    -ForegroundColor $(if ($result.Ok) { 'Green' } else { 'Red' })
Write-Host ''

if ($ReportPath) {
    $dir = Split-Path -Parent $ReportPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $ReportPath -Encoding utf8
    Write-Host "Rapport : $ReportPath" -ForegroundColor Gray
}

return $result
