# ============================================================================
# SharePoint Folder and Document Set Creator from CSV
# ============================================================================
# Description: Creates folders or Document Sets in SharePoint based on CSV input
# Author: Generated Script
# Date: 2025-10-29
# ============================================================================

param(
    [Parameter(Mandatory = $false)]
    [string]$CsvPath = ".\FolderCreation.csv",
    
    [Parameter(Mandatory = $false)]
    [string]$ClientId = "00000000-0000-0000-0000-000000000000",
    
    [Parameter(Mandatory = $false)]
    [string]$TenantId = "contoso.onmicrosoft.com"
)

# ============================================================================
# Configuration et initialisation
# ============================================================================

# Supprimer les avertissements PnP
$env:PNPPOWERSHELL_UPDATECHECK = "false"
$env:PNP_DISABLETELEMETRY = "true"
$global:WarningPreference = 'SilentlyContinue'
$global:ProgressPreference = 'SilentlyContinue'

# Importer le module PnP.PowerShell
Import-Module PnP.PowerShell -DisableNameChecking -ErrorAction Stop

# Afficher l'en-tête de configuration
Clear-Host
Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║     📁 SharePoint Folder & Document Set Creator 📁          ║" -ForegroundColor Cyan
Write-Host "║              Configuration de l'environnement                ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# ============================================================================
# SECTION 1: Validation et confirmation des paramètres d'environnement
# ============================================================================

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host "  ÉTAPE 1: Vérification des paramètres d'environnement" -ForegroundColor Yellow
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host ""

# --- Paramètre 1: ClientId ---
Write-Host "📌 ClientId pour l'authentification PnP" -ForegroundColor Cyan
Write-Host "   Valeur actuelle: $ClientId" -ForegroundColor White
$confirmClientId = Read-Host "   Confirmer cette valeur? (O/n)"
if ($confirmClientId -eq 'n' -or $confirmClientId -eq 'N') {
    $newClientId = Read-Host "   Entrez le nouveau ClientId"
    if (-not [string]::IsNullOrWhiteSpace($newClientId)) {
        $ClientId = $newClientId
        Write-Host "   ✅ ClientId mis à jour" -ForegroundColor Green
    }
}
Write-Host ""

# --- Paramètre 2: TenantId ---
Write-Host "📌 TenantId (domaine tenant)" -ForegroundColor Cyan
Write-Host "   Valeur actuelle: $TenantId" -ForegroundColor White
$confirmTenantId = Read-Host "   Confirmer cette valeur? (O/n)"
if ($confirmTenantId -eq 'n' -or $confirmTenantId -eq 'N') {
    $newTenantId = Read-Host "   Entrez le nouveau TenantId (ex: contoso.onmicrosoft.com)"
    if (-not [string]::IsNullOrWhiteSpace($newTenantId)) {
        $TenantId = $newTenantId
        Write-Host "   ✅ TenantId mis à jour" -ForegroundColor Green
    }
}
Write-Host ""

# --- Paramètre 3: Content Type ID du Document Set ---
Write-Host "📌 Content Type ID pour les Document Sets" -ForegroundColor Cyan
$defaultContentTypeId = "0x0120D520<EXEMPLE-CONTENT-TYPE-ID>"
Write-Host "   Valeur par défaut: $defaultContentTypeId" -ForegroundColor White
Write-Host "   💡 Conseil: Laissez vide pour utiliser la valeur par défaut" -ForegroundColor Gray
$inputContentTypeId = Read-Host "   Entrez votre Content Type ID (ou appuyez sur Entrée pour défaut)"
if ([string]::IsNullOrWhiteSpace($inputContentTypeId)) {
    $ContentTypeId = $defaultContentTypeId
    Write-Host "   ✅ Utilisation du Content Type ID par défaut" -ForegroundColor Green
}
else {
    $ContentTypeId = $inputContentTypeId
    Write-Host "   ✅ Content Type ID personnalisé configuré" -ForegroundColor Green
}
Write-Host ""

# --- Paramètre 4: Groupe de termes (Term Group) ---
Write-Host "📌 Groupe de termes du magasin de métadonnées" -ForegroundColor Cyan
$defaultTermGroup = "GID-Global"
Write-Host "   Valeur par défaut: $defaultTermGroup" -ForegroundColor White
$inputTermGroup = Read-Host "   Entrez le nom du groupe de termes (ou appuyez sur Entrée pour défaut)"
if ([string]::IsNullOrWhiteSpace($inputTermGroup)) {
    $TermGroupName = $defaultTermGroup
    Write-Host "   ✅ Utilisation du groupe par défaut" -ForegroundColor Green
}
else {
    $TermGroupName = $inputTermGroup
    Write-Host "   ✅ Groupe de termes personnalisé configuré" -ForegroundColor Green
}
Write-Host ""

# --- Paramètre 5: Jeu de termes (Term Set) ---
Write-Host "📌 Jeu de termes pour les classifications" -ForegroundColor Cyan
$defaultTermSet = "Plan Classification"
Write-Host "   Valeur par défaut: $defaultTermSet" -ForegroundColor White
$inputTermSet = Read-Host "   Entrez le nom du jeu de termes (ou appuyez sur Entrée pour défaut)"
if ([string]::IsNullOrWhiteSpace($inputTermSet)) {
    $TermSetName = $defaultTermSet
    Write-Host "   ✅ Utilisation du jeu de termes par défaut" -ForegroundColor Green
}
else {
    $TermSetName = $inputTermSet
    Write-Host "   ✅ Jeu de termes personnalisé configuré" -ForegroundColor Green
}
Write-Host ""

# --- Paramètre 6: Nom du champ de classification ---
Write-Host "📌 Nom du champ de métadonnées pour la classification" -ForegroundColor Cyan
$defaultFieldName = "Code_x0020_Classification"
Write-Host "   Valeur par défaut: $defaultFieldName" -ForegroundColor White
Write-Host "   💡 Note: 'x0020' représente un espace dans le nom du champ" -ForegroundColor Gray
Write-Host "   💡 Exemples: 'Code_x0020_Classification' = 'Code Classification'" -ForegroundColor Gray
Write-Host "              'TM' = 'TM' (sans espace)" -ForegroundColor Gray
$inputFieldName = Read-Host "   Entrez le nom interne du champ (ou appuyez sur Entrée pour défaut)"
if ([string]::IsNullOrWhiteSpace($inputFieldName)) {
    $ClassificationFieldName = $defaultFieldName
    Write-Host "   ✅ Utilisation du champ par défaut" -ForegroundColor Green
}
else {
    $ClassificationFieldName = $inputFieldName
    Write-Host "   ✅ Champ de classification personnalisé configuré" -ForegroundColor Green
}
Write-Host ""

# ============================================================================
# Résumé de la configuration
# ============================================================================

Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Green
Write-Host "║              📋 Résumé de la configuration                   ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Green
Write-Host ""
Write-Host "  ClientId:              $ClientId" -ForegroundColor White
Write-Host "  TenantId:              $TenantId" -ForegroundColor White
Write-Host "  Content Type ID:       $ContentTypeId" -ForegroundColor White
Write-Host "  Groupe de termes:      $TermGroupName" -ForegroundColor White
Write-Host "  Jeu de termes:         $TermSetName" -ForegroundColor White
Write-Host "  Champ classification:  $ClassificationFieldName" -ForegroundColor White
Write-Host "  Fichier CSV:           $CsvPath" -ForegroundColor White
Write-Host ""

# Demander confirmation finale
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
$finalConfirm = Read-Host "Voulez-vous continuer avec cette configuration? (O/n)"
if ($finalConfirm -eq 'n' -or $finalConfirm -eq 'N') {
    Write-Host ""
    Write-Host "❌ Opération annulée par l'utilisateur" -ForegroundColor Red
    Write-Host ""
    exit 0
}

Write-Host ""
Write-Host "✅ Configuration confirmée. Démarrage du traitement..." -ForegroundColor Green
Write-Host ""
Start-Sleep -Seconds 2

# Début du traitement
$debutTraitement = Get-Date

# Créer le dossier de logs
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$logFolder = ".\Logs"
if (-not (Test-Path $logFolder)) { 
    New-Item -ItemType Directory -Path $logFolder | Out-Null 
}

$logPath = Join-Path $logFolder "FolderCreation_$timestamp.log"
$resultsPath = Join-Path $logFolder "FolderCreation_Results_$timestamp.csv"

# ============================================================================
# Fonctions utilitaires
# ============================================================================

function Write-Log {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        
        [Parameter(Mandatory = $false)]
        [ValidateSet("INFO", "SUCCESS", "WARNING", "ERROR")]
        [string]$Level = "INFO"
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logMessage = "[$timestamp] [$Level] $Message"
    
    # Couleur selon le niveau
    $color = switch ($Level) {
        "SUCCESS" { "Green" }
        "WARNING" { "Yellow" }
        "ERROR" { "Red" }
        default { "White" }
    }
    
    Write-Host $logMessage -ForegroundColor $color
    Add-Content -Path $logPath -Value $logMessage
}

function Get-PnPTermByName {
    <#
    .SYNOPSIS
    Récupère un terme du magasin de termes par son nom
    
    .PARAMETER TermName
    Nom du terme à rechercher
    
    .PARAMETER TermSetName
    Nom du jeu de termes
    
    .PARAMETER TermGroupName
    Nom du groupe de termes
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$TermName,
        
        [Parameter(Mandatory = $false)]
        [string]$TermSetName,
        
        [Parameter(Mandatory = $false)]
        [string]$TermGroupName
    )
    
    # Utiliser les valeurs de configuration globales si non spécifiées
    if ([string]::IsNullOrWhiteSpace($TermSetName)) {
        $TermSetName = $script:TermSetName
    }
    if ([string]::IsNullOrWhiteSpace($TermGroupName)) {
        $TermGroupName = $script:TermGroupName
    }
    
    try {
        $term = Get-PnPTerm -Identity $TermName -TermSet $TermSetName -TermGroup $TermGroupName -Recursive -ErrorAction Stop
        
        if ($term) {
            Write-Log "Terme trouvé: '$TermName' (ID: $($term.Id))" -Level "SUCCESS"
            return $term
        }
        else {
            Write-Log "Terme '$TermName' non trouvé dans le jeu de termes '$TermSetName'." -Level "ERROR"
            return $null
        }
    }
    catch {
        Write-Log "Erreur lors de la récupération du terme '$TermName': $($_.Exception.Message)" -Level "ERROR"
        return $null
    }
}

function Ensure-FolderPath {
    <#
    .SYNOPSIS
    S'assure qu'un chemin de dossier parent existe
    
    .PARAMETER LibraryName
    Nom de la bibliothèque
    
    .PARAMETER ParentPath
    Chemin parent relatif (peut être vide)
    
    .PARAMETER SiteCode
    Code du site SharePoint
    #>
    param(
        [string]$LibraryName,
        [string]$ParentPath,
        [string]$SiteCode
    )
    
    if ([string]::IsNullOrWhiteSpace($ParentPath)) {
        return $true
    }
    
    try {
        $folderPath = "/sites/$SiteCode/$LibraryName/$ParentPath"
        $folder = Get-PnPFolder -Url $folderPath -ErrorAction SilentlyContinue
        
        if ($null -eq $folder) {
            Write-Log "Création du dossier parent: $folderPath" -Level "INFO"
            
            # Créer les dossiers un par un si le chemin est imbriqué
            $pathParts = $ParentPath.Split('/')
            $currentPath = $LibraryName
            
            foreach ($part in $pathParts) {
                if (-not [string]::IsNullOrWhiteSpace($part)) {
                    $currentPath = "$currentPath/$part"
                    Resolve-PnPFolder -SiteRelativePath $currentPath -ErrorAction Stop | Out-Null
                }
            }
            
            Write-Log "Dossier parent créé: $folderPath" -Level "SUCCESS"
        }
        
        return $true
    }
    catch {
        Write-Log "Erreur lors de la création du dossier parent '$ParentPath': $($_.Exception.Message)" -Level "ERROR"
        return $false
    }
}

function Create-NormalFolder {
    <#
    .SYNOPSIS
    Crée un dossier normal dans SharePoint
    
    .PARAMETER LibraryName
    Nom de la bibliothèque
    
    .PARAMETER FolderName
    Nom du dossier à créer
    
    .PARAMETER ParentPath
    Chemin parent relatif (optionnel)
    
    .PARAMETER SiteCode
    Code du site SharePoint
    #>
    param(
        [string]$LibraryName,
        [string]$FolderName,
        [string]$ParentPath,
        [string]$SiteCode
    )
    
    try {
        # Construire le chemin complet
        $fullPath = if ([string]::IsNullOrWhiteSpace($ParentPath)) {
            "$LibraryName/$FolderName"
        }
        else {
            "$LibraryName/$ParentPath/$FolderName"
        }
        
        # Vérifier si le dossier existe déjà
        $folderUrl = "/sites/$SiteCode/$fullPath"
        $existingFolder = Get-PnPFolder -Url $folderUrl -ErrorAction SilentlyContinue
        
        if ($existingFolder) {
            Write-Log "Le dossier existe déjà: $fullPath" -Level "WARNING"
            return @{
                Success = $true
                AlreadyExists = $true
                Path = $fullPath
            }
        }
        
        # Créer le dossier
        Write-Log "Création du dossier: $fullPath" -Level "INFO"
        Resolve-PnPFolder -SiteRelativePath $fullPath -ErrorAction Stop | Out-Null
        Write-Log "Dossier créé avec succès: $fullPath" -Level "SUCCESS"
        
        return @{
            Success = $true
            AlreadyExists = $false
            Path = $fullPath
        }
    }
    catch {
        Write-Log "Erreur lors de la création du dossier '$FolderName': $($_.Exception.Message)" -Level "ERROR"
        return @{
            Success = $false
            Error = $_.Exception.Message
            Path = $fullPath
        }
    }
}

function Create-DocumentSet {
    <#
    .SYNOPSIS
    Crée un Document Set dans SharePoint avec code de classification
    
    .PARAMETER LibraryName
    Nom de la bibliothèque
    
    .PARAMETER DocSetName
    Nom du Document Set à créer
    
    .PARAMETER ParentPath
    Chemin parent relatif (optionnel)
    
    .PARAMETER ClassificationCode
    Code de classification du terme
    
    .PARAMETER ContentTypeId
    ID du type de contenu Document Set
    
    .PARAMETER SiteCode
    Code du site SharePoint
    #>
    param(
        [string]$LibraryName,
        [string]$DocSetName,
        [string]$ParentPath,
        [string]$ClassificationCode,
        [string]$ContentTypeId,
        [string]$SiteCode
    )
    
    # Utiliser le ContentTypeId global si non spécifié
    if ([string]::IsNullOrWhiteSpace($ContentTypeId)) {
        $ContentTypeId = $script:ContentTypeId
    }
    
    try {
        # Construire le chemin du dossier parent
        $parentFolderPath = if ([string]::IsNullOrWhiteSpace($ParentPath)) {
            "/sites/$SiteCode/$LibraryName"
        }
        else {
            "/sites/$SiteCode/$LibraryName/$ParentPath"
        }
        
        # Construire le chemin complet du Document Set
        $docSetFullPath = if ([string]::IsNullOrWhiteSpace($ParentPath)) {
            "/sites/$SiteCode/$LibraryName/$DocSetName"
        }
        else {
            "/sites/$SiteCode/$LibraryName/$ParentPath/$DocSetName"
        }
        
        # Vérifier si le Document Set existe déjà
        $existingDocSet = Get-PnPFolder -Url $docSetFullPath -ErrorAction SilentlyContinue
        
        if ($existingDocSet) {
            Write-Log "Le Document Set existe déjà: $docSetFullPath" -Level "WARNING"
            return @{
                Success = $true
                AlreadyExists = $true
                Path = $docSetFullPath
            }
        }
        
        # Créer le Document Set
        Write-Log "Création du Document Set: $DocSetName" -Level "INFO"
        Add-PnPDocumentSet -List $LibraryName -ContentType $ContentTypeId -Name $DocSetName -Folder $parentFolderPath -ErrorAction Stop
        Write-Log "Document Set créé: $DocSetName" -Level "SUCCESS"
        
        # Appliquer le code de classification si fourni
        if (-not [string]::IsNullOrWhiteSpace($ClassificationCode)) {
            Write-Log "Application du code de classification: $ClassificationCode" -Level "INFO"
            
            # Récupérer le terme
            $term = Get-PnPTermByName -TermName $ClassificationCode
            
            if ($term) {
                # Récupérer l'élément de liste
                Start-Sleep -Seconds 2  # Attendre que le Document Set soit complètement créé
                
                $folderRefPath = if ([string]::IsNullOrWhiteSpace($ParentPath)) {
                    "/sites/$SiteCode/$LibraryName"
                }
                else {
                    "/sites/$SiteCode/$LibraryName/$ParentPath"
                }
                
                $listItem = Get-PnPListItem -List $LibraryName | Where-Object { 
                    $_.FieldValues["Title"] -eq $DocSetName -and 
                    $_.FieldValues["FileDirRef"] -eq $folderRefPath 
                }
                
                if ($listItem) {
                    # Mettre à jour le champ de classification (utilise la variable globale)
                    $taxonomyValue = "-1;#$($term.Name)|$($term.Id)"
                    $fieldValues = @{$script:ClassificationFieldName = $taxonomyValue }
                    Set-PnPListItem -List $LibraryName -Identity $listItem.Id -Values $fieldValues -ErrorAction Stop
                    Write-Log "Code de classification appliqué avec succès sur le champ '$script:ClassificationFieldName'" -Level "SUCCESS"
                }
                else {
                    Write-Log "Document Set créé mais élément de liste non trouvé pour appliquer la classification" -Level "WARNING"
                }
            }
            else {
                Write-Log "Terme de classification non trouvé, Document Set créé sans classification" -Level "WARNING"
            }
        }
        
        return @{
            Success = $true
            AlreadyExists = $false
            Path = $docSetFullPath
            ClassificationApplied = (-not [string]::IsNullOrWhiteSpace($ClassificationCode))
        }
    }
    catch {
        Write-Log "Erreur lors de la création du Document Set '$DocSetName': $($_.Exception.Message)" -Level "ERROR"
        return @{
            Success = $false
            Error = $_.Exception.Message
            Path = $docSetFullPath
        }
    }
}

# ============================================================================
# Sauvegarde de la configuration dans des variables script globales
# ============================================================================

$script:ContentTypeId = $ContentTypeId
$script:TermGroupName = $TermGroupName
$script:TermSetName = $TermSetName
$script:ClassificationFieldName = $ClassificationFieldName

# ============================================================================
# En-tête du traitement
# ============================================================================

Clear-Host
Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║     📁 SharePoint Folder & Document Set Creator 📁          ║" -ForegroundColor Cyan
Write-Host "║              From CSV Configuration File                     ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

Write-Log "Démarrage du script de création de dossiers et Document Sets" -Level "INFO"
Write-Log "Fichier CSV: $CsvPath" -Level "INFO"
Write-Log "Fichier de log: $logPath" -Level "INFO"
Write-Log "Configuration - ContentTypeId: $ContentTypeId" -Level "INFO"
Write-Log "Configuration - TermGroup: $TermGroupName" -Level "INFO"
Write-Log "Configuration - TermSet: $TermSetName" -Level "INFO"
Write-Log "Configuration - ClassificationField: $ClassificationFieldName" -Level "INFO"

# ============================================================================
# Validation du fichier CSV
# ============================================================================

if (-not (Test-Path $CsvPath)) {
    Write-Log "ERREUR: Fichier CSV introuvable: $CsvPath" -Level "ERROR"
    Write-Host ""
    Write-Host "❌ Le fichier CSV est introuvable. Veuillez vérifier le chemin." -ForegroundColor Red
    Write-Host ""
    exit 1
}

Write-Log "Chargement du fichier CSV..." -Level "INFO"
$csvData = Import-Csv -Path $CsvPath -Encoding UTF8

if ($csvData.Count -eq 0) {
    Write-Log "ERREUR: Le fichier CSV est vide" -Level "ERROR"
    Write-Host ""
    Write-Host "❌ Le fichier CSV ne contient aucune ligne de données." -ForegroundColor Red
    Write-Host ""
    exit 1
}

Write-Log "Fichier CSV chargé: $($csvData.Count) lignes trouvées" -Level "SUCCESS"

# Valider les colonnes requises
$requiredColumns = @("SiteURL", "LibraryName", "FolderName", "FolderType")
$csvColumns = $csvData[0].PSObject.Properties.Name

$missingColumns = $requiredColumns | Where-Object { $_ -notin $csvColumns }
if ($missingColumns.Count -gt 0) {
    Write-Log "ERREUR: Colonnes manquantes dans le CSV: $($missingColumns -join ', ')" -Level "ERROR"
    Write-Host ""
    Write-Host "❌ Colonnes requises manquantes: $($missingColumns -join ', ')" -ForegroundColor Red
    Write-Host "   Colonnes attendues: SiteURL, LibraryName, FolderName, FolderType, ParentPath (optionnel), ClassificationCode (optionnel)" -ForegroundColor Yellow
    Write-Host ""
    exit 1
}

Write-Host "✅ Validation du CSV réussie: $($csvData.Count) éléments à traiter" -ForegroundColor Green
Write-Host ""

# ============================================================================
# Traitement des lignes du CSV
# ============================================================================

$results = [System.Collections.ArrayList]::new()
$currentSite = $null
$lineNumber = 0
$successCount = 0
$errorCount = 0
$skippedCount = 0

Write-Host "🚀 Début du traitement..." -ForegroundColor Cyan
Write-Host ""

foreach ($row in $csvData) {
    $lineNumber++
    
    # Extraire les données de la ligne
    $siteUrl = $row.SiteURL
    $libraryName = $row.LibraryName
    $folderName = $row.FolderName
    $folderType = $row.FolderType.ToUpper()
    $parentPath = $row.ParentPath
    $classificationCode = $row.ClassificationCode
    
    Write-Host "───────────────────────────────────────────────────────────────" -ForegroundColor DarkGray
    Write-Log "Traitement ligne $lineNumber : $folderName ($folderType)" -Level "INFO"
    
    # Validation des données
    if ([string]::IsNullOrWhiteSpace($siteUrl) -or 
        [string]::IsNullOrWhiteSpace($libraryName) -or 
        [string]::IsNullOrWhiteSpace($folderName) -or 
        [string]::IsNullOrWhiteSpace($folderType)) {
        
        Write-Log "Ligne $lineNumber ignorée: champs obligatoires manquants" -Level "WARNING"
        $skippedCount++
        
        $results.Add([PSCustomObject]@{
                LineNumber = $lineNumber
                SiteURL = $siteUrl
                LibraryName = $libraryName
                FolderName = $folderName
                FolderType = $folderType
                Status = "Skipped"
                Message = "Champs obligatoires manquants"
            }) | Out-Null
        
        continue
    }
    
    # Valider le type de dossier
    if ($folderType -notin @("DOCSET", "DOSSIERNORMAL")) {
        Write-Log "Ligne $lineNumber ignorée: type de dossier invalide '$folderType'" -Level "WARNING"
        $skippedCount++
        
        $results.Add([PSCustomObject]@{
                LineNumber = $lineNumber
                SiteURL = $siteUrl
                LibraryName = $libraryName
                FolderName = $folderName
                FolderType = $folderType
                Status = "Skipped"
                Message = "Type invalide (doit être DOCSET ou DOSSIERNORMAL)"
            }) | Out-Null
        
        continue
    }
    
    try {
        # Connexion au site si nécessaire
        if ($currentSite -ne $siteUrl) {
            Write-Log "Connexion au site SharePoint: $siteUrl" -Level "INFO"
            
            try {
                Connect-PnPOnline -Url $siteUrl -Interactive -ClientId $ClientId -WarningAction SilentlyContinue -ErrorAction Stop
                $currentSite = $siteUrl
                Write-Log "Connexion établie avec succès" -Level "SUCCESS"
            }
            catch {
                Write-Log "Erreur de connexion au site $siteUrl : $($_.Exception.Message)" -Level "ERROR"
                
                $results.Add([PSCustomObject]@{
                        LineNumber = $lineNumber
                        SiteURL = $siteUrl
                        LibraryName = $libraryName
                        FolderName = $folderName
                        FolderType = $folderType
                        Status = "Error"
                        Message = "Erreur de connexion: $($_.Exception.Message)"
                    }) | Out-Null
                
                $errorCount++
                continue
            }
        }
        
        # Extraire le code du site de l'URL
        $siteCode = ($siteUrl -split '/')[-1]
        
        # S'assurer que le dossier parent existe
        if (-not [string]::IsNullOrWhiteSpace($parentPath)) {
            $parentCreated = Ensure-FolderPath -LibraryName $libraryName -ParentPath $parentPath -SiteCode $siteCode
            
            if (-not $parentCreated) {
                Write-Log "Impossible de créer le chemin parent, abandon de la ligne" -Level "ERROR"
                $errorCount++
                
                $results.Add([PSCustomObject]@{
                        LineNumber = $lineNumber
                        SiteURL = $siteUrl
                        LibraryName = $libraryName
                        FolderName = $folderName
                        FolderType = $folderType
                        Status = "Error"
                        Message = "Erreur lors de la création du chemin parent"
                    }) | Out-Null
                
                continue
            }
        }
        
        # Créer le dossier ou Document Set selon le type
        $result = $null
        
        if ($folderType -eq "DOSSIERNORMAL") {
            Write-Log "Création d'un dossier normal..." -Level "INFO"
            $result = Create-NormalFolder -LibraryName $libraryName -FolderName $folderName -ParentPath $parentPath -SiteCode $siteCode
        }
        elseif ($folderType -eq "DOCSET") {
            Write-Log "Création d'un Document Set..." -Level "INFO"
            $result = Create-DocumentSet -LibraryName $libraryName -DocSetName $folderName -ParentPath $parentPath -ClassificationCode $classificationCode -ContentTypeId $script:ContentTypeId -SiteCode $siteCode
        }
        
        # Enregistrer le résultat
        if ($result.Success) {
            if ($result.AlreadyExists) {
                $skippedCount++
                $status = "AlreadyExists"
                $message = "L'élément existe déjà"
            }
            else {
                $successCount++
                $status = "Success"
                $message = "Créé avec succès"
                if ($folderType -eq "DOCSET" -and $result.ClassificationApplied) {
                    $message += " avec classification"
                }
            }
        }
        else {
            $errorCount++
            $status = "Error"
            $message = $result.Error
        }
        
        $results.Add([PSCustomObject]@{
                LineNumber = $lineNumber
                SiteURL = $siteUrl
                LibraryName = $libraryName
                FolderName = $folderName
                FolderType = $folderType
                ParentPath = $parentPath
                ClassificationCode = $classificationCode
                Status = $status
                Message = $message
                Path = $result.Path
            }) | Out-Null
    }
    catch {
        Write-Log "Erreur inattendue ligne $lineNumber : $($_.Exception.Message)" -Level "ERROR"
        $errorCount++
        
        $results.Add([PSCustomObject]@{
                LineNumber = $lineNumber
                SiteURL = $siteUrl
                LibraryName = $libraryName
                FolderName = $folderName
                FolderType = $folderType
                Status = "Error"
                Message = "Erreur inattendue: $($_.Exception.Message)"
            }) | Out-Null
    }
}

# ============================================================================
# Résumé final
# ============================================================================

$finTraitement = Get-Date
$duree = $finTraitement - $debutTraitement

Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║                   🎉 Traitement Terminé 🎉                  ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""
Write-Host "📊 Résumé du traitement:" -ForegroundColor Yellow
Write-Host "   • Lignes traitées:     $($csvData.Count)" -ForegroundColor White
Write-Host "   • ✅ Créations réussies: $successCount" -ForegroundColor Green
Write-Host "   • ⚠️  Déjà existants:     $skippedCount" -ForegroundColor Yellow
Write-Host "   • ❌ Erreurs:            $errorCount" -ForegroundColor Red
Write-Host ""
Write-Host "⏱️  Temps d'exécution:" -ForegroundColor Yellow
Write-Host "   • Début:   $($debutTraitement.ToString('yyyy-MM-dd HH:mm:ss'))" -ForegroundColor White
Write-Host "   • Fin:     $($finTraitement.ToString('yyyy-MM-dd HH:mm:ss'))" -ForegroundColor White
Write-Host "   • Durée:   $($duree.ToString('hh\:mm\:ss'))" -ForegroundColor White
Write-Host ""
Write-Host "📝 Fichiers générés:" -ForegroundColor Yellow
Write-Host "   • Log:        $logPath" -ForegroundColor Gray
Write-Host "   • Résultats:  $resultsPath" -ForegroundColor Gray
Write-Host ""

# Exporter les résultats
$results | Export-Csv -Path $resultsPath -NoTypeInformation -Encoding UTF8
Write-Log "Résultats exportés vers: $resultsPath" -Level "SUCCESS"

# Afficher les erreurs s'il y en a
if ($errorCount -gt 0) {
    Write-Host "❌ Éléments en erreur:" -ForegroundColor Red
    $results | Where-Object { $_.Status -eq "Error" } | ForEach-Object {
        Write-Host "   • Ligne $($_.LineNumber): $($_.FolderName) - $($_.Message)" -ForegroundColor Red
    }
    Write-Host ""
}

Write-Log "Traitement terminé - Succès: $successCount, Erreurs: $errorCount, Ignorés: $skippedCount" -Level "INFO"
Write-Host "✅ Script terminé avec succès!" -ForegroundColor Green
Write-Host ""

# Déconnexion
try {
    Disconnect-PnPOnline -ErrorAction SilentlyContinue
    Write-Log "Déconnecté de SharePoint" -Level "INFO"
}
catch {
    # Ignorer les erreurs de déconnexion
}

