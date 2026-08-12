# ============================================================================
# Get Library Metadata Fields - Aide pour remplir le CSV V2
# ============================================================================
# Description: Liste tous les champs d'une bibliothèque avec leurs types
#              pour vous aider à remplir le CSV V2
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
Write-Host "║      📋 Champs de Métadonnées - Aide pour CSV V2            ║" -ForegroundColor Cyan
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
Write-Host "Connexion à $SiteUrl..." -ForegroundColor Gray

try {
    Connect-PnPOnline -Url $SiteUrl -Interactive -ClientId $ClientId -WarningAction SilentlyContinue -ErrorAction Stop
    Write-Host "✅ Connecté" -ForegroundColor Green
    Write-Host ""
}
catch {
    Write-Host "❌ Erreur de connexion" -ForegroundColor Red
    exit 1
}

Write-Host "Analyse de la bibliothèque '$LibraryName'..." -ForegroundColor Gray
Write-Host ""

try {
    # Verifie l'existence de la bibliotheque : -ErrorAction Stop leve si absente.
    Get-PnPList -Identity $LibraryName -ErrorAction Stop | Out-Null
    $fields = Get-PnPField -List $LibraryName -ErrorAction Stop
    
    # Filtrer les champs intéressants (pas les champs système)
    $metadataFields = $fields | Where-Object { 
        $_.Hidden -eq $false -and
        $_.InternalName -notlike "_*" -and
        $_.InternalName -notin @("Title", "FileLeafRef", "FileDirRef", "FileRef", "ContentType", "Modified", "Created", "Author", "Editor")
    }
    
    Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Green
    Write-Host "║    Champs disponibles dans '$LibraryName'" -ForegroundColor Green
    Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Green
    Write-Host ""
    
    $fieldList = @()
    
    foreach ($field in $metadataFields) {
        # Déterminer le MetadataType pour CSV V2
        $csvMetadataType = switch ($field.TypeAsString) {
            "TaxonomyFieldType" { "Classification" }
            "TaxonomyFieldTypeMulti" { "Classification (Multi)" }
            "DateTime" { "Date" }
            "Text" { "Text" }
            "Note" { "Text" }
            "Number" { "Number" }
            "Currency" { "Number" }
            "Choice" { "Choice" }
            "Boolean" { "YesNo" }
            default { $field.TypeAsString }
        }
        
        Write-Host "📌 $($field.Title)" -ForegroundColor Yellow
        Write-Host "   Nom interne (InternalName):  $($field.InternalName)" -ForegroundColor Green
        Write-Host "   Type SharePoint:             $($field.TypeAsString)" -ForegroundColor Gray
        Write-Host "   MetadataType pour CSV:       $csvMetadataType" -ForegroundColor Cyan
        
        # Info supplémentaire selon le type
        if ($field.TypeAsString -eq "Choice") {
            try {
                $choiceField = Get-PnPField -List $LibraryName -Identity $field.Id
                if ($choiceField.Choices) {
                    Write-Host "   Choix disponibles:           $($choiceField.Choices -join ', ')" -ForegroundColor DarkGray
                }
            }
            catch {
                # Erreur non bloquante : l'appelant poursuit avec une valeur par defaut.
                Write-Debug "Ignore : $($_.Exception.Message)"
            }
        }
        
        Write-Host ""
        
        $fieldList += [PSCustomObject]@{
            DisplayName = $field.Title
            InternalName = $field.InternalName
            SharePointType = $field.TypeAsString
            MetadataType_CSV = $csvMetadataType
            Required = $field.Required
        }
    }
    
    # Export
    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $exportPath = ".\Logs\LibraryFields_$LibraryName_$timestamp.csv"
    
    if (-not (Test-Path ".\Logs")) {
        New-Item -ItemType Directory -Path ".\Logs" | Out-Null
    }
    
    $fieldList | Export-Csv -Path $exportPath -NoTypeInformation -Encoding UTF8
    
    Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "📄 Liste exportée: $exportPath" -ForegroundColor Green
    Write-Host ""
    Write-Host "💡 Exemple de ligne CSV V2:" -ForegroundColor Yellow
    Write-Host ""
    
    # Créer un exemple
    if ($fieldList.Count -gt 0) {
        $exampleField = $fieldList[0]
        $exampleValue = switch ($exampleField.MetadataType_CSV) {
            "Classification" { "1110-Constitution et historique" }
            "Date" { "2025-12-15" }
            "Text" { "Exemple de texte" }
            "Number" { "100" }
            "Choice" { "Valeur1" }
            "YesNo" { "Yes" }
            default { "Valeur exemple" }
        }
        
        Write-Host "SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue" -ForegroundColor Gray
        Write-Host "https://...,,$LibraryName,MonDocSet,DOCSET,,$($exampleField.MetadataType_CSV),$($exampleField.InternalName),$exampleValue" -ForegroundColor White
    }
    
    Write-Host ""
    
}
catch {
    Write-Host "❌ Erreur: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    Disconnect-PnPOnline -ErrorAction SilentlyContinue
}

Write-Host ""

