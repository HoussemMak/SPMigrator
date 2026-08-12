# ============================================================================
# List Content Types - Lister les Content Types d'une bibliothèque
# ============================================================================
# Description: Affiche tous les Content Types Document Set disponibles
#              dans une bibliothèque spécifique
# Usage: .\List-ContentTypes.ps1 -LibraryName "Sport"
# ============================================================================

param(
    [Parameter(Mandatory = $false)]
    [string]$SiteUrl,
    
    [Parameter(Mandatory = $false)]
    [string]$LibraryName,
    
    [Parameter(Mandatory = $false)]
    [string]$ClientId = "00000000-0000-0000-0000-000000000000"
)

$env:PNPPOWERSHELL_UPDATECHECK = "false"
$env:PNP_DISABLETELEMETRY = "true"
$global:WarningPreference = 'SilentlyContinue'
$global:ProgressPreference = 'SilentlyContinue'

Import-Module PnP.PowerShell -DisableNameChecking -ErrorAction Stop

Clear-Host
Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║         📋 Content Types Document Set                       ║" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# Demander l'URL si non fournie
if ([string]::IsNullOrWhiteSpace($SiteUrl)) {
    Write-Host "📌 Entrez l'URL du site SharePoint:" -ForegroundColor Cyan
    $SiteUrl = Read-Host "URL"
}

# Demander la bibliothèque si non fournie
if ([string]::IsNullOrWhiteSpace($LibraryName)) {
    Write-Host "📌 Entrez le nom de la bibliothèque:" -ForegroundColor Cyan
    $LibraryName = Read-Host "Bibliothèque"
}

Write-Host ""
Write-Host "Connexion..." -ForegroundColor Gray

try {
    Connect-PnPOnline -Url $SiteUrl -Interactive -ClientId $ClientId -WarningAction SilentlyContinue -ErrorAction Stop
    Write-Host "✅ Connecté" -ForegroundColor Green
    Write-Host ""
}
catch {
    Write-Host "❌ Erreur de connexion" -ForegroundColor Red
    exit 1
}

try {
    Write-Host "Analyse de la bibliothèque '$LibraryName'..." -ForegroundColor Gray
    Write-Host ""
    
    $contentTypes = Get-PnPContentType -List $LibraryName -ErrorAction Stop
    
    # Filtrer les Document Sets (commencent par 0x0120D520)
    $docSets = $contentTypes | Where-Object { 
        $ctId = if ($_.Id.StringValue) { $_.Id.StringValue } else { $_.Id.ToString() }
        $ctId -like "0x0120D520*"
    }
    
    if ($docSets.Count -eq 0) {
        Write-Host "⚠️  Aucun Content Type Document Set trouvé dans '$LibraryName'" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Actions possibles:" -ForegroundColor Yellow
        Write-Host "  • Vérifiez que les Document Sets sont activés" -ForegroundColor Gray
        Write-Host "  • Allez dans Library Settings → Advanced Settings → Allow content types: Yes" -ForegroundColor Gray
        Write-Host "  • Ajoutez le Content Type 'Document Set'" -ForegroundColor Gray
        Write-Host ""
        exit 1
    }
    
    Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Green
    Write-Host "║   Document Sets trouvés: $($docSets.Count.ToString().PadLeft(2)) type(s)" -ForegroundColor Green
    Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Green
    Write-Host ""
    
    $ctList = @()
    $index = 1
    
    foreach ($ct in $docSets) {
        $ctId = if ($ct.Id.StringValue) { $ct.Id.StringValue } else { $ct.Id.ToString() }
        
        Write-Host "[$index] $($ct.Name)" -ForegroundColor Yellow
        Write-Host "    ID: $ctId" -ForegroundColor Gray
        Write-Host "    Description: $($ct.Description)" -ForegroundColor DarkGray
        
        # Marquer le standard vs personnalisé
        if ($ct.Name -eq "Document Set") {
            Write-Host "    Type: Document Set standard (de base)" -ForegroundColor Cyan
        }
        else {
            Write-Host "    Type: Document Set personnalisé ⭐" -ForegroundColor Green
        }
        
        Write-Host ""
        
        $ctList += [PSCustomObject]@{
            Index = $index
            Name = $ct.Name
            Id = $ctId
            Description = $ct.Description
            IsCustom = ($ct.Name -ne "Document Set")
        }
        
        $index++
    }
    
    Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "💡 UTILISATION DANS LE CSV V2:" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Colonne 'ContentTypeName' (optionnelle):" -ForegroundColor Cyan
    Write-Host ""
    
    foreach ($ct in $ctList) {
        if ($ct.IsCustom) {
            Write-Host "  ✅ ContentTypeName: $($ct.Name)" -ForegroundColor Green
        }
        else {
            Write-Host "  ⚪ ContentTypeName: $($ct.Name) (standard)" -ForegroundColor Gray
        }
    }
    
    Write-Host ""
    Write-Host "Si vous NE spécifiez PAS de ContentTypeName:" -ForegroundColor Yellow
    Write-Host "  → Le script utilisera automatiquement le Content Type personnalisé" -ForegroundColor Gray
    Write-Host "    (ou le premier trouvé s'il n'y en a qu'un)" -ForegroundColor Gray
    Write-Host ""
    
    # Export
    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $exportPath = ".\Logs\ContentTypes_$LibraryName_$timestamp.csv"
    
    if (-not (Test-Path ".\Logs")) {
        New-Item -ItemType Directory -Path ".\Logs" | Out-Null
    }
    
    $ctList | Export-Csv -Path $exportPath -NoTypeInformation -Encoding UTF8
    
    Write-Host "📄 Liste exportée: $exportPath" -ForegroundColor Green
    Write-Host ""
    
    # Exemple de ligne CSV
    if ($ctList.Count -gt 0) {
        $firstCT = $ctList | Where-Object { $_.IsCustom } | Select-Object -First 1
        if (-not $firstCT) { $firstCT = $ctList[0] }
        
        Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
        Write-Host "║              📝 EXEMPLE DE LIGNE CSV                        ║" -ForegroundColor Cyan
        Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
        Write-Host ""
        Write-Host "SiteURL,LibraryName,FolderName,FolderType,ParentPath,ContentTypeName,MetadataType,MetadataFieldName,MetadataValue" -ForegroundColor Gray
        Write-Host "https://...,$LibraryName,MonDocSet,DOCSET,,$($firstCT.Name),Date,ChampDate,2025-12-15" -ForegroundColor White
        Write-Host ""
    }
    
}
catch {
    Write-Host "❌ Erreur: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    Disconnect-PnPOnline -ErrorAction SilentlyContinue
}

Write-Host ""

