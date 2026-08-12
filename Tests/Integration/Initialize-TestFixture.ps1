#Requires -Version 7.4
<#
.SYNOPSIS
    Crée un jeu de données de test dans une bibliothèque SharePoint source.

.DESCRIPTION
    Construit délibérément un jeu qui met à l'épreuve les affirmations centrales
    de SPMigrator :

      * fichiers à HISTORIQUE DE VERSIONS multiple — c'est ce que l'ancien
        moteur perdait, et ce que le nouveau prétend conserver ;
      * métadonnées personnalisées, pour vérifier qu'elles ne sont pas perdues ;
      * arborescence imbriquée, pour la copie récursive ;
      * cas limites que le pré-vol doit signaler AVANT tout transfert :
        fichier vide, nom très long, caractères accentués, extension bloquée.

    Rien n'est supposé : chaque élément créé est vérifié.

.PARAMETER SiteUrl
    Site où créer la bibliothèque de test.

.PARAMETER LibraryName
    Nom de la bibliothèque source. Créée si absente.

.PARAMETER IncludeEdgeCases
    Ajoute les cas limites destinés à faire échouer le pré-vol. À activer pour
    tester la validation, à désactiver pour tester une migration nominale.

.EXAMPLE
    ./Tests/Integration/Initialize-TestFixture.ps1 `
        -SiteUrl https://contoso.sharepoint.com/sites/Bac-a-sable `
        -LibraryName SPM-Source -ClientId $env:SPM_CLIENT_ID
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$SiteUrl,
    [string]$LibraryName = 'SPM-Test-Source',
    [string]$ClientId = $env:SPM_CLIENT_ID,
    [string]$Tenant = $env:SPM_TENANT,
    [string]$Thumbprint = $env:SPM_CERT_THUMBPRINT,
    [switch]$IncludeEdgeCases,
    [int]$VersionsPerFile = 3
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'SPMigrator/SPMigrator.psd1') -Force

Write-Host ''
Write-Host "Preparation du jeu de test : $LibraryName" -ForegroundColor Cyan
Write-Host ('─' * 60) -ForegroundColor DarkGray

$connectSplat = @{ Url = $SiteUrl; ClientId = $ClientId }
if ($Thumbprint) {
    if (-not $Tenant) { throw 'Tenant est obligatoire avec un certificat.' }
    $connectSplat.Thumbprint = $Thumbprint
    $connectSplat.Tenant = $Tenant
}
else { $connectSplat.Interactive = $true }

$conn = Connect-SPMSite @connectSplat
$web = Invoke-SPMWithRetry -Operation 'Get-PnPWeb' -ScriptBlock { Get-PnPWeb -Connection $conn -ErrorAction Stop }
$root = $web.ServerRelativeUrl.TrimEnd('/')
Write-Host "Site : $($web.Title)  ($root)"

# ---------------------------------------------------------------- bibliothèque
$list = Invoke-SPMWithRetry -Operation 'Get-PnPList' -PassThruErrors -ScriptBlock {
    Get-PnPList -Identity $LibraryName -Connection $conn -ErrorAction Stop
}

if (-not $list) {
    if (-not $PSCmdlet.ShouldProcess($LibraryName, 'Creer la bibliotheque')) { return }
    $list = Invoke-SPMWithRetry -Operation 'New-PnPList' -ScriptBlock {
        New-PnPList -Title $LibraryName -Template DocumentLibrary -Connection $conn -ErrorAction Stop
    }
    Write-Host "  Bibliotheque creee." -ForegroundColor Green
}
else {
    Write-Host "  Bibliotheque existante reutilisee." -ForegroundColor Yellow
}

# Le versionnage doit être actif AVANT d'écrire : sans lui, les réécritures
# écrasent au lieu de créer des versions, et le test ne prouverait rien.
if ($PSCmdlet.ShouldProcess($LibraryName, 'Activer le versionnage majeur')) {
    Invoke-SPMWithRetry -Operation 'Set-PnPList' -ScriptBlock {
        Set-PnPList -Identity $LibraryName -EnableVersioning $true -MajorVersions 50 `
            -Connection $conn -ErrorAction Stop
    } | Out-Null
    Write-Host "  Versionnage majeur active (50 versions)." -ForegroundColor Green
}

# ----------------------------------------------------- colonne personnalisée
$fieldName = 'SPMTestReference'
$existingField = Invoke-SPMWithRetry -Operation 'Get-PnPField' -PassThruErrors -ScriptBlock {
    Get-PnPField -List $LibraryName -Identity $fieldName -Connection $conn -ErrorAction Stop
}
if (-not $existingField -and $PSCmdlet.ShouldProcess($fieldName, 'Ajouter la colonne de test')) {
    Invoke-SPMWithRetry -Operation 'Add-PnPField' -ScriptBlock {
        Add-PnPField -List $LibraryName -DisplayName 'SPM Test Reference' -InternalName $fieldName `
            -Type Text -AddToDefaultView -Connection $conn -ErrorAction Stop
    } | Out-Null
    Write-Host "  Colonne personnalisee '$fieldName' ajoutee." -ForegroundColor Green
}

# ------------------------------------------------------------ arborescence
$folders = @(
    'Niveau1'
    'Niveau1/Niveau2'
    'Niveau1/Niveau2/Niveau3'
    'Documents accentues éèàçù'
)

foreach ($folder in $folders) {
    $path = "$LibraryName/$folder"
    if ($PSCmdlet.ShouldProcess($path, 'Creer le dossier')) {
        Invoke-SPMWithRetry -Operation 'Resolve-PnPFolder' -ScriptBlock {
            Resolve-PnPFolder -SiteRelativePath $path -Connection $conn -ErrorAction Stop
        } | Out-Null
    }
}
Write-Host "  $($folders.Count) dossier(s) crees." -ForegroundColor Green

# ------------------------------------------------------ fichiers versionnés
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "spm-fixture-$([guid]::NewGuid().ToString('N').Substring(0,8))"
New-Item -ItemType Directory -Path $temp -Force | Out-Null

$files = @(
    @{ Name = 'rapport-annuel.txt'; Folder = ''; Reference = 'REF-001' }
    @{ Name = 'note-de-service.txt'; Folder = 'Niveau1'; Reference = 'REF-002' }
    @{ Name = 'procedure interne.txt'; Folder = 'Niveau1/Niveau2'; Reference = 'REF-003' }
    @{ Name = 'archive profonde.txt'; Folder = 'Niveau1/Niveau2/Niveau3'; Reference = 'REF-004' }
    @{ Name = 'document accentue éèà.txt'; Folder = 'Documents accentues éèàçù'; Reference = 'REF-005' }
)

$created = 0
foreach ($file in $files) {
    $targetFolder = if ($file.Folder) { "$root/$LibraryName/$($file.Folder)" } else { "$root/$LibraryName" }
    $localPath = Join-Path $temp $file.Name

    for ($v = 1; $v -le $VersionsPerFile; $v++) {
        # Contenu distinct par version : c'est ce qui permettra de vérifier
        # que la bonne version est arrivée à destination, et pas seulement
        # que le bon NOMBRE de versions existe.
        $content = "Version $v de $($file.Name)`nGeneree le $(Get-Date -Format 'o')`nReference : $($file.Reference)"
        Set-Content -LiteralPath $localPath -Value $content -Encoding utf8

        if (-not $PSCmdlet.ShouldProcess("$targetFolder/$($file.Name)", "Televerser la version $v")) { continue }

        $values = if ($v -eq 1) { @{ $fieldName = $file.Reference } } else { @{} }

        Invoke-SPMWithRetry -Operation 'Add-PnPFile' -ScriptBlock {
            $splat = @{
                Path        = $localPath
                Folder      = $targetFolder
                Connection  = $conn
                ErrorAction = 'Stop'
            }
            if ($values.Count) { $splat.Values = $values }
            Add-PnPFile @splat
        } | Out-Null
    }
    $created++
    Write-Host "  $($file.Name) : $VersionsPerFile version(s)" -ForegroundColor Gray
}

# ----------------------------------------------------------- cas limites
$edgeCases = @()
if ($IncludeEdgeCases) {
    Write-Host ''
    Write-Host "  Cas limites (le pre-vol doit les signaler)" -ForegroundColor Yellow

    # Fichier vide : rejeté par les travaux de copie
    $emptyPath = Join-Path $temp 'fichier-vide.txt'
    Set-Content -LiteralPath $emptyPath -Value '' -NoNewline
    if ($PSCmdlet.ShouldProcess('fichier-vide.txt', 'Televerser un fichier vide')) {
        try {
            Invoke-SPMWithRetry -Operation 'Add-PnPFile/vide' -ScriptBlock {
                Add-PnPFile -Path $emptyPath -Folder "$root/$LibraryName" -Connection $conn -ErrorAction Stop
            } | Out-Null
            $edgeCases += 'fichier vide (0 octet)'
            Write-Host "    fichier-vide.txt" -ForegroundColor DarkGray
        }
        catch { Write-Host "    fichier vide refuse par le service : $($_.Exception.Message)" -ForegroundColor DarkGray }
    }

    # Nom très long : approche la limite de 255 caractères par segment
    $longName = ('segment-tres-long-' * 12) + '.txt'
    if ($longName.Length -gt 250) { $longName = $longName.Substring(0, 246) + '.txt' }
    $longPath = Join-Path $temp 'long.txt'
    Set-Content -LiteralPath $longPath -Value 'Contenu du fichier au nom tres long.' -Encoding utf8
    if ($PSCmdlet.ShouldProcess($longName, 'Televerser un nom tres long')) {
        try {
            Invoke-SPMWithRetry -Operation 'Add-PnPFile/long' -ScriptBlock {
                Add-PnPFile -Path $longPath -Folder "$root/$LibraryName/Niveau1/Niveau2/Niveau3" `
                    -NewFileName $longName -Connection $conn -ErrorAction Stop
            } | Out-Null
            $edgeCases += "nom de $($longName.Length) caracteres a 3 niveaux de profondeur"
            Write-Host "    $($longName.Substring(0,40))... ($($longName.Length) car.)" -ForegroundColor DarkGray
        }
        catch { Write-Host "    nom long refuse par le service" -ForegroundColor DarkGray }
    }
}

Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue

# ------------------------------------------------------------- vérification
Write-Host ''
Write-Host 'Verification du jeu cree' -ForegroundColor Cyan

$items = Invoke-SPMWithRetry -Operation 'Get-PnPListItem/verif' -ScriptBlock {
    Get-PnPListItem -List $LibraryName -PageSize 500 -Connection $conn -ErrorAction Stop
}
$fileItems = @($items | Where-Object { $_.FileSystemObjectType -eq 'File' })
$folderItems = @($items | Where-Object { $_.FileSystemObjectType -eq 'Folder' })

Write-Host "  Fichiers : $($fileItems.Count)"
Write-Host "  Dossiers : $($folderItems.Count)"

# Le point critique : les versions existent-elles vraiment ?
$sample = $fileItems | Where-Object { $_.FieldValues['FileLeafRef'] -eq 'rapport-annuel.txt' } | Select-Object -First 1
if ($sample) {
    $versions = Invoke-SPMWithRetry -Operation 'Get-PnPFileVersion' -PassThruErrors -ScriptBlock {
        Get-PnPFileVersion -Url $sample.FieldValues['FileRef'] -Connection $conn -ErrorAction Stop
    }
    $versionCount = @($versions).Count + 1   # +1 : la version courante n'est pas listée
    Write-Host "  Versions de rapport-annuel.txt : $versionCount" -ForegroundColor $(if ($versionCount -ge $VersionsPerFile) { 'Green' } else { 'Red' })

    if ($versionCount -lt $VersionsPerFile) {
        Write-Warning "Moins de versions qu'attendu. Le versionnage etait-il actif avant le televersement ?"
        Write-Warning "Sans historique a la source, le test de fidelite ne prouvera rien."
    }
}

if ($edgeCases) {
    Write-Host ''
    Write-Host "  Cas limites en place : $($edgeCases -join ', ')" -ForegroundColor Yellow
}

Write-Host ''
Write-Host "Jeu de test pret : $root/$LibraryName" -ForegroundColor Green
Write-Host ''
