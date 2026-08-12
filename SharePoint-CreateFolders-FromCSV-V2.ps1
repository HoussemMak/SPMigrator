#Requires -Version 7.4
# ============================================================================
# SharePoint Folder and Document Set Creator from CSV - VERSION 2.1
# ============================================================================
# Description: Crée des dossiers ou des Document Sets avec support flexible
#              des métadonnées, à partir d'un fichier CSV.
# Version    : 2.1 - Socle SPM.Common : résilience au throttling, pool de
#                    connexions, requêtes CAML ciblées, mode non interactif.
# ============================================================================

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory = $false)]
    [string]$CsvPath = ".\FolderCreation.csv",

    # Identifiants : jamais en dur. Priorité = paramètre > variable d'environnement.
    [Parameter(Mandatory = $false)]
    [string]$ClientId = $env:SPM_CLIENT_ID,

    [Parameter(Mandatory = $false)]
    [string]$TenantId = $env:SPM_TENANT,

    # Authentification application seule (exécution non surveillée / CI)
    [Parameter(Mandatory = $false)]
    [string]$CertificateThumbprint = $env:SPM_CERT_THUMBPRINT,

    [Parameter(Mandatory = $false)]
    [string]$ContentTypeId,

    [Parameter(Mandatory = $false)]
    [string]$TermGroupName = $env:SPM_TERM_GROUP,

    [Parameter(Mandatory = $false)]
    [string]$TermSetName = $env:SPM_TERM_SET,

    [Parameter(Mandatory = $false)]
    [switch]$SkipParentFolderCreation,

    # Exécution sans aucune invite : indispensable en tâche planifiée / CI.
    [Parameter(Mandatory = $false)]
    [switch]$NonInteractive,

    [Parameter(Mandatory = $false)]
    [ValidateRange(0, 20)]
    [int]$MaxRetries = 6
)

# ============================================================================
# Configuration et initialisation
# ============================================================================

# Variables d'environnement PnP (noms corrigés : PnP 3.x lit PNP_DISABLETELEMETRY)
$env:PNPPOWERSHELL_UPDATECHECK = "false"
$env:PNP_DISABLETELEMETRY = "true"
$ProgressPreference = 'SilentlyContinue'

# Importer le socle commun puis PnP
$spmCommon = Join-Path $PSScriptRoot 'SPM.Common.psm1'
if (-not (Test-Path -LiteralPath $spmCommon)) {
    throw "SPM.Common.psm1 est introuvable à côté de ce script ($spmCommon)."
}
Import-Module $spmCommon -Force -ErrorAction Stop
Import-Module PnP.PowerShell -DisableNameChecking -ErrorAction Stop

# Vérifier les prérequis avant toute chose (message clair plutôt qu'échec obscur)
$prereq = Test-SPMPrerequisite
foreach ($w in $prereq.Warnings) { Write-Warning $w }
if (-not $prereq.Ok) {
    throw "Prérequis non satisfaits :`n  - " + ($prereq.Problems -join "`n  - ")
}

# Afficher l'en-tête de configuration
Clear-Host
Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║     📁 SharePoint Folder & Document Set Creator V2 📁       ║" -ForegroundColor Cyan
Write-Host "║          Support Multi-Types de Métadonnées                 ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# ============================================================================
# SECTION 1: Résolution et validation des paramètres d'environnement
# ============================================================================
# Les valeurs proviennent, par ordre de priorité :
#   1. paramètre explicite   2. variable d'environnement   3. invite (mode interactif)
# En mode -NonInteractive, une valeur obligatoire manquante est une erreur.

function Resolve-SPMSetting {
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$Current,
        [string]$Prompt,
        [string]$EnvVarName,
        [switch]$Required,
        [switch]$NoPrompt
    )

    if (-not [string]::IsNullOrWhiteSpace($Current)) { return $Current }

    if ($NoPrompt) {
        if ($Required) {
            throw "Le paramètre '$Name' est obligatoire en mode non interactif. " +
            "Fournissez -$Name ou définissez la variable d'environnement $EnvVarName."
        }
        return $Current
    }

    $entered = Read-Host "   $Prompt"
    if ([string]::IsNullOrWhiteSpace($entered) -and $Required) {
        throw "Le paramètre '$Name' est obligatoire."
    }
    return $entered
}

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host "  ÉTAPE 1: Paramètres d'environnement" -ForegroundColor Yellow
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host ""

$ClientId = Resolve-SPMSetting -Name 'ClientId' -Current $ClientId -EnvVarName 'SPM_CLIENT_ID' -Required `
    -NoPrompt:$NonInteractive -Prompt "ClientId de l'application Entra ID"

$TenantId = Resolve-SPMSetting -Name 'TenantId' -Current $TenantId -EnvVarName 'SPM_TENANT' `
    -NoPrompt:$NonInteractive -Prompt "TenantId (ex: contoso.onmicrosoft.com), Entrée pour ignorer"

$TermGroupName = Resolve-SPMSetting -Name 'TermGroupName' -Current $TermGroupName -EnvVarName 'SPM_TERM_GROUP' `
    -NoPrompt:$NonInteractive -Prompt "Groupe de termes (requis uniquement pour MetadataType=Classification)"

$TermSetName = Resolve-SPMSetting -Name 'TermSetName' -Current $TermSetName -EnvVarName 'SPM_TERM_SET' `
    -NoPrompt:$NonInteractive -Prompt "Jeu de termes (requis uniquement pour MetadataType=Classification)"

# Le Content Type est détecté automatiquement par bibliothèque ; l'ID explicite
# n'est qu'un repli. Il n'y a plus de GUID codé en dur.
$autoDetectContentType = [string]::IsNullOrWhiteSpace($ContentTypeId)

# ============================================================================
# Résumé de la configuration
# ============================================================================

Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Green
Write-Host "║              📋 Résumé de la configuration                   ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Green
Write-Host ""
Write-Host "  ClientId:              $ClientId" -ForegroundColor White
Write-Host "  TenantId:              $(if ($TenantId) { $TenantId } else { '(non spécifié)' })" -ForegroundColor White
Write-Host "  Authentification:      $(if ($CertificateThumbprint) { 'certificat (application seule)' } else { 'interactive' })" -ForegroundColor White

if ($autoDetectContentType) {
    Write-Host "  Content Type ID:       AUTO-DÉTECTION PAR BIBLIOTHÈQUE ⚡" -ForegroundColor Yellow
}
else {
    Write-Host "  Content Type ID:       $ContentTypeId (repli)" -ForegroundColor White
}

Write-Host "  Groupe de termes:      $(if ($TermGroupName) { $TermGroupName } else { '(aucun)' })" -ForegroundColor White
Write-Host "  Jeu de termes:         $(if ($TermSetName) { $TermSetName } else { '(aucun)' })" -ForegroundColor White
Write-Host "  Fichier CSV:           $CsvPath" -ForegroundColor White
Write-Host "  Tentatives max:        $MaxRetries (throttling 429/503 géré)" -ForegroundColor White
if ($NonInteractive) { Write-Host "  Mode:                  NON INTERACTIF" -ForegroundColor Magenta }
if ($WhatIfPreference) { Write-Host "  Mode:                  SIMULATION (-WhatIf) — aucune écriture" -ForegroundColor Magenta }
Write-Host ""

if (-not $NonInteractive) {
    Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
    $finalConfirm = Read-Host "Voulez-vous continuer avec cette configuration? (O/n)"
    if ($finalConfirm -eq 'n' -or $finalConfirm -eq 'N') {
        Write-Host ""
        Write-Host "❌ Opération annulée par l'utilisateur" -ForegroundColor Red
        Write-Host ""
        return
    }
}

Write-Host ""
Write-Host "✅ Configuration confirmée. Démarrage du traitement..." -ForegroundColor Green
Write-Host ""

# Début du traitement
$debutTraitement = Get-Date

# Créer le dossier de logs
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$logFolder = ".\Logs"
if (-not (Test-Path $logFolder)) { 
    New-Item -ItemType Directory -Path $logFolder | Out-Null 
}

$logPath = Join-Path $logFolder "FolderCreation_V2_$timestamp.log"
$jsonLogPath = Join-Path $logFolder "FolderCreation_V2_$timestamp.ndjson"
$resultsPath = Join-Path $logFolder "FolderCreation_V2_Results_$timestamp.csv"

# ============================================================================
# Sauvegarde de la configuration dans des variables script globales
# ============================================================================

$script:ContentTypeId = $ContentTypeId
$script:TermGroupName = $TermGroupName
$script:TermSetName = $TermSetName
$script:Connection = $null

# Cache pour les Content Types par bibliothèque (optimisation)
$script:ContentTypeCache = @{}

# Cache des termes resolus : un meme code de classification revient des dizaines de fois
$script:TermCache = @{}

# URL serveur-relative du web courant (remplace l'hypothese codee en dur '/sites/<code>')
$script:WebServerRelativeUrl = $null

# Configuration du socle commun : journalisation texte + NDJSON exploitable,
# et politique de nouvelle tentative face au throttling SharePoint Online.
Set-SPMConfiguration -LogPath $logPath -JsonLogPath $jsonLogPath -MaxRetries $MaxRetries

# ============================================================================
# Fonctions utilitaires
# ============================================================================

# Write-SPMLog a ete supprime : PowerShell 6.1+ fournit une cmdlet native du meme nom.
# Toute la journalisation passe desormais par Write-SPMLog (texte + NDJSON structure).

function ConvertTo-NormalizedText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return "" }

    # Remove accents then strip non-alphanumerics, lower-case for fuzzy match
    $normalized = $Text.Normalize([System.Text.NormalizationForm]::FormD)
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $normalized.ToCharArray()) {
        if ([System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) {
            $null = $sb.Append($ch)
        }
    }
    $clean = $sb.ToString()
    $clean = ($clean -replace "[^0-9A-Za-z]", "").ToLower()
    return $clean
}

function Resolve-LibraryName {
    <#
    .SYNOPSIS
    Essaie de retrouver le nom réel d'une bibliothèque si celui fourni n'existe pas (variations accents/espaces).
    #>
    param([string]$LibraryName)

    $targetNorm = ConvertTo-NormalizedText $LibraryName
    $lists = Invoke-SPMWithRetry -Operation 'Resolve-LibraryName/Get-PnPList' -PassThruErrors -ScriptBlock {
        Get-PnPList -Connection $script:Connection -ErrorAction Stop
    }
    if (-not $lists) { return $null }

    # 1) Egalité directe insensible à la casse
    $direct = $lists | Where-Object { $_.Title -ieq $LibraryName }
    if ($direct) { return $direct[0].Title }

    # 2) Egalité sur version normalisée (sans accents/espaces/signes)
    $normalizedMatch = $lists | Where-Object { (ConvertTo-NormalizedText $_.Title) -eq $targetNorm }
    if ($normalizedMatch) { return $normalizedMatch[0].Title }

    # 3) Préfixe normalisé
    $prefixMatch = $lists | Where-Object { (ConvertTo-NormalizedText $_.Title) -like "$targetNorm*" }
    if ($prefixMatch) { return $prefixMatch[0].Title }

    return $null
}

function Get-ClassificationTerm {
    <#
    .SYNOPSIS
    Récupère un terme du magasin de termes par son nom.

    .NOTES
    Renommée depuis Get-PnPTermByName : préfixer une fonction locale par « PnP »
    usurpe l'espace de noms du module officiel et peut masquer une vraie cmdlet.
    Les termes sont mis en cache : un même code de classification revient
    typiquement des dizaines de fois dans un CSV.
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
    if ([string]::IsNullOrWhiteSpace($TermSetName)) { $TermSetName = $script:TermSetName }
    if ([string]::IsNullOrWhiteSpace($TermGroupName)) { $TermGroupName = $script:TermGroupName }

    if ([string]::IsNullOrWhiteSpace($TermSetName) -or [string]::IsNullOrWhiteSpace($TermGroupName)) {
        Write-SPMLog "Groupe ou jeu de termes non configuré : impossible de résoudre '$TermName'." -Level "ERROR" -Operation 'Term'
        return $null
    }

    $cacheKey = "$TermGroupName|$TermSetName|$TermName"
    if ($script:TermCache.ContainsKey($cacheKey)) {
        return $script:TermCache[$cacheKey]
    }

    try {
        $term = Invoke-SPMWithRetry -Operation 'Get-PnPTerm' -ScriptBlock {
            Get-PnPTerm -Identity $TermName -TermSet $TermSetName -TermGroup $TermGroupName `
                -Recursive -Connection $script:Connection -ErrorAction Stop
        }

        if ($term) {
            Write-SPMLog "Terme trouvé: '$TermName' (ID: $($term.Id))" -Level "SUCCESS" -Operation 'Term'
            $script:TermCache[$cacheKey] = $term
            return $term
        }

        Write-SPMLog "Terme '$TermName' non trouvé dans le jeu de termes '$TermSetName'." -Level "ERROR" -Operation 'Term'
        $script:TermCache[$cacheKey] = $null
        return $null
    }
    catch {
        Write-SPMLog "Erreur lors de la récupération du terme '$TermName': $($_.Exception.Message)" -Level "ERROR" -Operation 'Term'
        return $null
    }
}

# [SUPPRIME v2.1] Definition morte de Get-DocumentSetContentType (lignes 339-439) :
# PowerShell ne conservait que la derniere definition ; celle-ci n'etait jamais executee.


function Set-DocumentSetMetadata {
    <#
    .SYNOPSIS
    Applique les métadonnées à un Document Set selon le type
    
    .PARAMETER ListName
    Nom de la liste/bibliothèque
    
    .PARAMETER DocSetName
    Nom du Document Set
    
    .PARAMETER FolderRefPath
    Chemin de référence du dossier
    
    .PARAMETER MetadataType
    Type de métadonnée: Classification, Date, Text, Choice, Number, None
    
    .PARAMETER MetadataFieldName
    Nom interne du champ
    
    .PARAMETER MetadataValue
    Valeur à appliquer
    #>
    param(
        [string]$ListName,
        [string]$DocSetName,
        [string]$FolderRefPath,
        [string]$MetadataType,
        [string]$MetadataFieldName,
        [string]$MetadataValue
    )
    
    # Si pas de métadonnée à appliquer
    if ($MetadataType -eq "None" -or [string]::IsNullOrWhiteSpace($MetadataType)) {
        Write-SPMLog "Aucune métadonnée à appliquer (Type: None)" -Level "INFO"
        return @{ Success = $true; Applied = $false }
    }
    
    if ([string]::IsNullOrWhiteSpace($MetadataFieldName) -or [string]::IsNullOrWhiteSpace($MetadataValue)) {
        Write-SPMLog "Champ ou valeur de métadonnée manquant, skip" -Level "WARNING"
        return @{ Success = $true; Applied = $false }
    }
    
    try {
        Write-SPMLog "Application de la métadonnée - Type: $MetadataType, Champ: $MetadataFieldName" -Level "INFO"
        
        # Récupérer l'élément de liste par requête CAML ciblée.
        #
        # Remplace le motif O(n) :
        #   Get-PnPListItem -List $ListName | Where-Object { ... }
        # qui téléchargeait TOUTE la bibliothèque côté client pour chaque
        # Document Set créé. Ici le serveur filtre sur FileLeafRef + FileDirRef.
        #
        # La création d'un Document Set n'est pas instantanément visible : on
        # réessaie brièvement au lieu d'un Start-Sleep fixe de 2 secondes.
        $listItem = $null
        $lookupAttempts = 5
        for ($i = 1; $i -le $lookupAttempts; $i++) {
            $listItem = Get-SPMListItemByPath -List $ListName -LeafName $DocSetName `
                -FolderServerRelativeUrl $FolderRefPath -Connection $script:Connection

            if ($listItem) { break }

            if ($i -lt $lookupAttempts) {
                $wait = [math]::Min(200 * [math]::Pow(2, $i - 1), 3000)
                Write-SPMLog "Document Set pas encore visible, nouvelle recherche dans $([int]$wait) ms ($i/$lookupAttempts)" -Level "DEBUG" -Operation 'Metadata'
                Start-Sleep -Milliseconds $wait
            }
        }

        if (-not $listItem) {
            Write-SPMLog "Document Set non trouvé pour appliquer les métadonnées" -Level "ERROR" -Operation 'Metadata'
            return @{ Success = $false; Error = "Document Set not found" }
        }
        
        # Préparer la valeur selon le type
        $fieldValue = $null
        
        switch ($MetadataType.ToUpper()) {
            "CLASSIFICATION" {
                # Taxonomie : plusieurs termes peuvent être fournis, séparés par ';'
                # (champ TaxonomyFieldTypeMulti). Le format wire est
                #   -1;#Libellé|GUID;#-1;#Libellé2|GUID2
                Write-SPMLog "Recherche du/des terme(s) de classification: $MetadataValue" -Level "INFO" -Operation 'Metadata'

                $termNames = $MetadataValue -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
                $termParts = [System.Collections.Generic.List[string]]::new()
                $missing = [System.Collections.Generic.List[string]]::new()

                foreach ($termName in $termNames) {
                    $t = Get-ClassificationTerm -TermName $termName
                    if ($t) { $termParts.Add("-1;#$($t.Name)|$($t.Id)") } else { $missing.Add($termName) }
                }

                if ($missing.Count -gt 0) {
                    Write-SPMLog "Terme(s) de classification non trouvé(s): $($missing -join ', ')" -Level "ERROR" -Operation 'Metadata'
                    return @{ Success = $false; Error = "Term not found: $($missing -join ', ')" }
                }

                $term = $termParts.Count -gt 0
                if ($term) {
                    $fieldValue = $termParts -join ';#'
                    Write-SPMLog "$($termParts.Count) terme(s) résolu(s), valeur formatée pour taxonomie" -Level "SUCCESS" -Operation 'Metadata'
                }
                else {
                    Write-SPMLog "Terme de classification non trouvé: $MetadataValue" -Level "ERROR"
                    return @{ Success = $false; Error = "Term not found: $MetadataValue" }
                }
            }
            
            "DATE" {
                # Pour une date, valider le format
                try {
                    $dateValue = [DateTime]::Parse($MetadataValue)
                    $fieldValue = $dateValue.ToString("yyyy-MM-dd")
                    Write-SPMLog "Date validée et formatée: $fieldValue" -Level "SUCCESS"
                }
                catch {
                    Write-SPMLog "Format de date invalide: $MetadataValue. Utilisez YYYY-MM-DD" -Level "ERROR"
                    return @{ Success = $false; Error = "Invalid date format: $MetadataValue" }
                }
            }
            
            "TEXT" {
                # Texte simple
                $fieldValue = $MetadataValue
                Write-SPMLog "Texte à appliquer: $fieldValue" -Level "INFO"
            }
            
            "NUMBER" {
                # Nombre
                try {
                    $fieldValue = [decimal]::Parse($MetadataValue)
                    Write-SPMLog "Nombre validé: $fieldValue" -Level "SUCCESS"
                }
                catch {
                    Write-SPMLog "Format de nombre invalide: $MetadataValue" -Level "ERROR"
                    return @{ Success = $false; Error = "Invalid number format: $MetadataValue" }
                }
            }
            
            "CHOICE" {
                # Choix simple
                $fieldValue = $MetadataValue
                Write-SPMLog "Choix à appliquer: $fieldValue" -Level "INFO"
            }
            
            "YESNO" {
                # Boolean
                $fieldValue = ($MetadataValue -eq "Yes" -or $MetadataValue -eq "True" -or $MetadataValue -eq "1")
                Write-SPMLog "Valeur booléenne: $fieldValue" -Level "INFO"
            }
            
            default {
                # Par défaut, traiter comme du texte
                $fieldValue = $MetadataValue
                Write-SPMLog "Type inconnu, traité comme texte: $fieldValue" -Level "WARNING"
            }
        }
        
        # Appliquer la métadonnée
        $fieldValues = @{$MetadataFieldName = $fieldValue }
        Invoke-SPMWithRetry -Operation 'Set-PnPListItem' -ScriptBlock {
            Set-PnPListItem -List $ListName -Identity $listItem.Id -Values $fieldValues `
                -Connection $script:Connection -ErrorAction Stop
        } | Out-Null

        Write-SPMLog "Métadonnée appliquée avec succès sur le champ '$MetadataFieldName'" -Level "SUCCESS" -Operation 'Metadata'
        
        return @{ 
            Success = $true
            Applied = $true
            Type = $MetadataType
            Field = $MetadataFieldName
            Value = $fieldValue
        }
        
    }
    catch {
        Write-SPMLog "Erreur lors de l'application de la métadonnée: $($_.Exception.Message)" -Level "ERROR"
        return @{ 
            Success = $false
            Error = $_.Exception.Message
        }
    }
}

function Get-SiteRelativeRoot {
    <#
    .SYNOPSIS
    Retourne l'URL serveur-relative du web courant (ex: /sites/MonSite, /teams/X, ou '').

    .NOTES
    Corrige une hypothèse cassante des versions précédentes : le chemin était
    construit en dur avec "/sites/$SiteCode", ce qui échoue sur les sites
    racine du tenant et sur le chemin géré /teams/.
    #>
    if ($script:WebServerRelativeUrl) { return $script:WebServerRelativeUrl }

    $web = Invoke-SPMWithRetry -Operation 'Get-PnPWeb' -ScriptBlock {
        Get-PnPWeb -Connection $script:Connection -ErrorAction Stop
    }
    $script:WebServerRelativeUrl = $web.ServerRelativeUrl.TrimEnd('/')
    if ($script:WebServerRelativeUrl -eq '/') { $script:WebServerRelativeUrl = '' }
    return $script:WebServerRelativeUrl
}

function Initialize-FolderPath {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string]$LibraryName,
        [string]$ParentPath
    )

    if ([string]::IsNullOrWhiteSpace($ParentPath)) {
        return $true
    }

    try {
        $root = Get-SiteRelativeRoot
        $listRelativeParent = "$LibraryName/$ParentPath"
        $folderPath = "$root/$listRelativeParent"

        if (Test-SPMPathExists -ServerRelativeUrl $folderPath -Connection $script:Connection) {
            return $true
        }

        if (-not $PSCmdlet.ShouldProcess($folderPath, 'Créer le dossier parent')) {
            Write-SPMLog "[Simulation] Création du dossier parent: $folderPath" -Level "INFO" -Operation 'Folder'
            return $true
        }

        Write-SPMLog "Création du dossier parent: $folderPath" -Level "INFO" -Operation 'Folder'

        # Créer les dossiers un par un si le chemin est imbriqué
        $pathParts = $ParentPath.Split('/')
        $currentPath = $LibraryName

        foreach ($part in $pathParts) {
            if (-not [string]::IsNullOrWhiteSpace($part)) {
                $currentPath = "$currentPath/$part"
                Invoke-SPMWithRetry -Operation 'Resolve-PnPFolder' -ScriptBlock {
                    Resolve-PnPFolder -SiteRelativePath $currentPath -Connection $script:Connection -ErrorAction Stop
                } | Out-Null
            }
        }

        Write-SPMLog "Dossier parent créé: $folderPath" -Level "SUCCESS" -Operation 'Folder'
        return $true
    }
    catch {
        Write-SPMLog "Erreur lors de la création du chemin parent '$ParentPath': $($_.Exception.Message)" -Level "ERROR" -Operation 'Folder' -Data @{
            exceptionType = $_.Exception.GetType().FullName
            stackTrace = $_.ScriptStackTrace
        }
        return $false
    }
}

function New-NormalFolder {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string]$LibraryName,
        [string]$FolderName,
        [string]$ParentPath
    )

    $fullPath = if ([string]::IsNullOrWhiteSpace($ParentPath)) {
        "$LibraryName/$FolderName"
    }
    else {
        "$LibraryName/$ParentPath/$FolderName"
    }

    try {
        $root = Get-SiteRelativeRoot
        $folderUrl = "$root/$fullPath"

        if (Test-SPMPathExists -ServerRelativeUrl $folderUrl -Connection $script:Connection) {
            Write-SPMLog "Le dossier existe déjà: $fullPath" -Level "WARNING" -Operation 'Folder'
            return @{ Success = $true; AlreadyExists = $true; Path = $fullPath }
        }

        if (-not $PSCmdlet.ShouldProcess($folderUrl, 'Créer le dossier')) {
            return @{ Success = $true; AlreadyExists = $false; Path = $fullPath; Simulated = $true }
        }

        Write-SPMLog "Création du dossier: $fullPath" -Level "INFO" -Operation 'Folder'
        Invoke-SPMWithRetry -Operation 'Resolve-PnPFolder' -ScriptBlock {
            Resolve-PnPFolder -SiteRelativePath $fullPath -Connection $script:Connection -ErrorAction Stop
        } | Out-Null
        Write-SPMLog "Dossier créé avec succès: $fullPath" -Level "SUCCESS" -Operation 'Folder'

        return @{ Success = $true; AlreadyExists = $false; Path = $fullPath }
    }
    catch {
        Write-SPMLog "Erreur lors de la création du dossier '$FolderName': $($_.Exception.Message)" -Level "ERROR" -Operation 'Folder'
        return @{ Success = $false; Error = $_.Exception.Message; Path = $fullPath }
    }
}

function Get-DocumentSetContentType {
    <#
    .SYNOPSIS
    Détecte automatiquement le Content Type Document Set d'une bibliothèque
    
    .PARAMETER LibraryName
    Nom de la bibliothèque
    
    .PARAMETER PreferredContentTypeName
    Nom du Content Type préféré (optionnel) - ex: "Dossier Projet", "Dossier Evenement"
    #>
    param(
        [string]$LibraryName,
        [string]$PreferredContentTypeName
    )
    
    # Créer une clé de cache unique incluant le nom du Content Type si spécifié
    $cacheKey = if (-not [string]::IsNullOrWhiteSpace($PreferredContentTypeName)) {
        "$($LibraryName.ToLower())|$($PreferredContentTypeName.ToLower())"
    }
    else {
        $LibraryName.ToLower()
    }
    
    # Vérifier si déjà en cache
    if ($script:ContentTypeCache.ContainsKey($cacheKey)) {
        $cached = $script:ContentTypeCache[$cacheKey]
        Write-SPMLog "✅ Content Type en cache pour '$LibraryName': $($cached.Name)" -Level "INFO"
        return $cached.Id
    }
    
    try {
        Write-SPMLog "🔍 Détection automatique du Content Type Document Set pour '$LibraryName'..." -Level "INFO"
        
        $contentTypes = Invoke-SPMWithRetry -Operation 'Get-PnPContentType' -ScriptBlock {
            Get-PnPContentType -List $LibraryName -Connection $script:Connection -ErrorAction Stop
        }

        # Chercher les Content Types de type Document Set (commence par 0x0120D520)
        # Utiliser .Id ou .StringValue selon ce qui est disponible
        $docSets = @($contentTypes | Where-Object {
                $ctId = if ($_.Id.StringValue) { $_.Id.StringValue } else { $_.Id.ToString() }
                $ctId -like "0x0120D520*"
            })

        if ($docSets.Count -eq 0) {
            Write-SPMLog "⚠️ Aucun Content Type Document Set trouvé dans '$LibraryName'" -Level "WARNING"
            Write-SPMLog "Vérifiez que les Document Sets sont activés sur cette bibliothèque" -Level "WARNING"
            return $null
        }
        
        $selectedDocSet = $null
        
        # Si un nom de Content Type préféré est spécifié, l'utiliser
        if (-not [string]::IsNullOrWhiteSpace($PreferredContentTypeName)) {
            Write-SPMLog "🔍 Recherche du Content Type spécifié: '$PreferredContentTypeName'" -Level "INFO"
            
            $matchedByName = $docSets | Where-Object { $_.Name -eq $PreferredContentTypeName } | Select-Object -First 1

            if ($matchedByName) {
                $selectedDocSet = $matchedByName
                Write-SPMLog "✅ Content Type trouvé par nom: $($selectedDocSet.Name)" -Level "SUCCESS"
            }
            else {
                Write-SPMLog "⚠️  Content Type '$PreferredContentTypeName' non trouvé dans '$LibraryName'" -Level "WARNING"
                Write-SPMLog "Content Types disponibles: $($docSets.Name -join ', ')" -Level "WARNING"
                Write-SPMLog "Utilisation de la détection automatique..." -Level "INFO"
            }
        }
        
        # Si pas de sélection par nom, utiliser l'algorithme automatique
        if (-not $selectedDocSet) {
            if ($docSets.Count -eq 1) {
                $selectedDocSet = $docSets[0]
            }
            else {
                # Si plusieurs Document Sets, prendre le premier qui n'est pas le Document Set de base
                $customDocSet = $docSets | Where-Object { $_.Name -ne "Document Set" } | Select-Object -First 1
                
                if ($customDocSet) {
                    $selectedDocSet = $customDocSet
                    Write-SPMLog "ℹ️  Document Set personnalisé sélectionné (trouvé $($docSets.Count) types)" -Level "INFO"
                }
                else {
                    # Prendre le premier
                    $selectedDocSet = $docSets[0]
                }
            }
        }
        
        # Extraire l'ID correctement
        $contentTypeId = if ($selectedDocSet.Id.StringValue) { 
            $selectedDocSet.Id.StringValue 
        }
        else { 
            $selectedDocSet.Id.ToString() 
        }
        
        Write-SPMLog "✅ Content Type sélectionné: $($selectedDocSet.Name)" -Level "SUCCESS"
        Write-SPMLog "   ID: $contentTypeId" -Level "INFO"
        
        # Afficher les autres Document Sets disponibles si plusieurs
        if ($docSets.Count -gt 1) {
            Write-SPMLog "ℹ️  Autres Document Sets disponibles dans '$LibraryName':" -Level "INFO"
            foreach ($ds in $docSets) {
                $dsId = if ($ds.Id.StringValue) { $ds.Id.StringValue } else { $ds.Id.ToString() }
                Write-SPMLog "   - $($ds.Name): $dsId" -Level "INFO"
            }
        }
        
        # Mettre en cache pour optimisation
        $script:ContentTypeCache[$cacheKey] = @{
            Name = $selectedDocSet.Name
            Id = $contentTypeId
        }
        
        return $contentTypeId
        
    }
    catch {
        Write-SPMLog "❌ Erreur lors de la détection du Content Type: $($_.Exception.Message)" -Level "ERROR"
        Write-SPMLog "Stack trace: $($_.ScriptStackTrace)" -Level "ERROR"
        return $null
    }
}

function New-SPDocumentSet {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string]$LibraryName,
        [string]$DocSetName,
        [string]$ParentPath,
        [string]$MetadataType,
        [string]$MetadataFieldName,
        [string]$MetadataValue,
        [string]$ContentTypeId,
        [string]$ContentTypeName
    )
    
    # Détecter automatiquement le Content Type de la bibliothèque
    # IMPORTANT: Passer le ContentTypeName pour sélectionner le bon type
    $detectedContentTypeId = Get-DocumentSetContentType -LibraryName $LibraryName -PreferredContentTypeName $ContentTypeName
    
    if ($detectedContentTypeId) {
        Write-SPMLog "✅ Content Type détecté pour '$LibraryName'" -Level "SUCCESS"
        $ContentTypeId = $detectedContentTypeId
    }
    else {
        # Utiliser le ContentTypeId global si la détection échoue
        if ([string]::IsNullOrWhiteSpace($ContentTypeId)) {
            $ContentTypeId = $script:ContentTypeId
        }
        Write-SPMLog "Utilisation du Content Type configuré: $ContentTypeId" -Level "INFO"
    }
    
    try {
        # Construire les chemins (bibliothèque-relative pour la création, serveur-relative pour les vérifications)
        $listRelativeFolder = if ([string]::IsNullOrWhiteSpace($ParentPath)) {
            $LibraryName
        }
        else {
            "$LibraryName/$ParentPath"
        }
        
        $root = Get-SiteRelativeRoot
        $docSetFullPath = "$root/$listRelativeFolder/$DocSetName"

        # Vérifier si le Document Set existe déjà
        if (Test-SPMPathExists -ServerRelativeUrl $docSetFullPath -Connection $script:Connection) {
            Write-SPMLog "Le Document Set existe déjà: $docSetFullPath" -Level "WARNING" -Operation 'DocSet'
            return @{
                Success = $true
                AlreadyExists = $true
                Path = $docSetFullPath
            }
        }

        if (-not $PSCmdlet.ShouldProcess($docSetFullPath, "Créer le Document Set (type '$ContentTypeId')")) {
            return @{ Success = $true; AlreadyExists = $false; Path = $docSetFullPath; Simulated = $true }
        }

        # Créer le Document Set
        Write-SPMLog "Création du Document Set: $DocSetName" -Level "INFO" -Operation 'DocSet'
        Invoke-SPMWithRetry -Operation 'Add-PnPDocumentSet' -ScriptBlock {
            Add-PnPDocumentSet -List $LibraryName -ContentType $ContentTypeId -Name $DocSetName `
                -Folder $listRelativeFolder -Connection $script:Connection -ErrorAction Stop
        } | Out-Null
        Write-SPMLog "Document Set créé: $DocSetName" -Level "SUCCESS" -Operation 'DocSet'

        # Appliquer les métadonnées
        $metadataResult = @{ Applied = $false }

        if (-not [string]::IsNullOrWhiteSpace($MetadataType) -and $MetadataType -ne "None") {
            $folderRefPath = if ([string]::IsNullOrWhiteSpace($ParentPath)) {
                "$root/$LibraryName"
            }
            else {
                "$root/$LibraryName/$ParentPath"
            }

            $metadataResult = Set-DocumentSetMetadata `
                -ListName $LibraryName `
                -DocSetName $DocSetName `
                -FolderRefPath $folderRefPath `
                -MetadataType $MetadataType `
                -MetadataFieldName $MetadataFieldName `
                -MetadataValue $MetadataValue
        }
        
        return @{
            Success = $true
            AlreadyExists = $false
            Path = $docSetFullPath
            MetadataApplied = $metadataResult.Applied
            MetadataType = $MetadataType
        }
    }
    catch {
        Write-SPMLog "Erreur lors de la création du Document Set '$DocSetName': $($_.Exception.Message)" -Level "ERROR"
        Write-SPMLog "Type d'exception: $($_.Exception.GetType().FullName)" -Level "ERROR"
        if ($_.ScriptStackTrace) { Write-SPMLog "Stack trace: $($_.ScriptStackTrace)" -Level "ERROR" }
        Write-SPMLog "Détails bruts: $($_ | Out-String)" -Level "ERROR"
        return @{
            Success = $false
            Error = $_.Exception.Message
            Path = $docSetFullPath
        }
    }
}

# ============================================================================
# En-tête du traitement
# ============================================================================

Clear-Host
Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║     📁 SharePoint Folder & Document Set Creator V2 📁       ║" -ForegroundColor Cyan
Write-Host "║              From CSV Configuration File                     ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

Write-SPMLog "Démarrage du script de création de dossiers et Document Sets V2" -Level "INFO"
Write-SPMLog "Fichier CSV: $CsvPath" -Level "INFO"
Write-SPMLog "Fichier de log: $logPath" -Level "INFO"
Write-SPMLog "Configuration - ContentTypeId: $ContentTypeId" -Level "INFO"
Write-SPMLog "Configuration - TermGroup: $TermGroupName" -Level "INFO"
Write-SPMLog "Configuration - TermSet: $TermSetName" -Level "INFO"

# ============================================================================
# Validation du fichier CSV
# ============================================================================

if (-not (Test-Path $CsvPath)) {
    Write-SPMLog "ERREUR: Fichier CSV introuvable: $CsvPath" -Level "ERROR"
    Write-Host ""
    throw "Fichier CSV introuvable : $CsvPath"
}

Write-SPMLog "Chargement du fichier CSV..." -Level "INFO"
$csvData = Import-Csv -Path $CsvPath -Encoding UTF8

if ($csvData.Count -eq 0) {
    Write-SPMLog "ERREUR: Le fichier CSV est vide" -Level "ERROR"
    Write-Host ""
    throw "Le fichier CSV ne contient aucune ligne de données : $CsvPath"
}

Write-SPMLog "Fichier CSV chargé: $($csvData.Count) lignes trouvées" -Level "SUCCESS"

# Valider les colonnes requises (nouveau format V2)
$requiredColumns = @("SiteURL", "LibraryName", "FolderName", "FolderType")
$csvColumns = $csvData[0].PSObject.Properties.Name

$missingColumns = $requiredColumns | Where-Object { $_ -notin $csvColumns }
if ($missingColumns.Count -gt 0) {
    Write-SPMLog "ERREUR: Colonnes manquantes dans le CSV: $($missingColumns -join ', ')" -Level "ERROR"
    Write-Host ""
    Write-Host "❌ Colonnes requises manquantes: $($missingColumns -join ', ')" -ForegroundColor Red
    Write-Host "   Colonnes V2 attendues: SiteURL, LibraryName, FolderName, FolderType, ParentPath, ContentTypeName, MetadataType, MetadataFieldName, MetadataValue" -ForegroundColor Yellow
    throw "Colonnes requises manquantes : $($missingColumns -join ', ')"
}

# Vérifier si c'est le nouveau format V2 ou l'ancien
$isV2Format = "MetadataType" -in $csvColumns

if ($isV2Format) {
    Write-Host "✅ Format V2 détecté (support multi-types de métadonnées)" -ForegroundColor Green
    Write-SPMLog "Format CSV V2 détecté avec support multi-types" -Level "SUCCESS"
}
else {
    Write-Host "⚠️  Format V1 détecté (ancien format avec ClassificationCode uniquement)" -ForegroundColor Yellow
    Write-SPMLog "Format CSV V1 détecté, rétrocompatibilité activée" -Level "WARNING"
}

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
$ignoredCount = 0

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
    
    # Support V1 et V2
    if ($isV2Format) {
        $metadataType = if ($row.MetadataType) { $row.MetadataType } else { "None" }
        $metadataFieldName = $row.MetadataFieldName
        $metadataValue = $row.MetadataValue
        $contentTypeName = $row.ContentTypeName  # Nouveau: nom du Content Type à utiliser
    }
    else {
        # Rétrocompatibilité V1
        $metadataType = if ($row.ClassificationCode) { "Classification" } else { "None" }
        $metadataFieldName = "Classification_x0020_Code"  # Valeur par défaut
        $metadataValue = $row.ClassificationCode
        $contentTypeName = ""
    }
    
    Write-Host "───────────────────────────────────────────────────────────────" -ForegroundColor DarkGray
    Write-SPMLog "Traitement ligne $lineNumber : $folderName ($folderType) - Metadata: $metadataType" -Level "INFO"
    
    # Validation des données
    if ([string]::IsNullOrWhiteSpace($siteUrl) -or 
        [string]::IsNullOrWhiteSpace($libraryName) -or 
        [string]::IsNullOrWhiteSpace($folderName) -or 
        [string]::IsNullOrWhiteSpace($folderType)) {
        
        Write-SPMLog "Ligne $lineNumber ignorée: champs obligatoires manquants" -Level "WARNING"
        $ignoredCount++
        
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
        Write-SPMLog "Ligne $lineNumber ignorée: type de dossier invalide '$folderType'" -Level "WARNING"
        $ignoredCount++
        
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
        # Connexion au site : le pool réutilise la connexion existante.
        # Plus de Disconnect/Import-Module/Connect à chaque site, donc plus
        # d'invite MFA répétée ni de rechargement du module.
        if ($currentSite -ne $siteUrl) {
            try {
                $connectSplat = @{ Url = $siteUrl; ClientId = $ClientId }
                if ($CertificateThumbprint) {
                    if (-not $TenantId) { throw "TenantId est obligatoire pour l'authentification par certificat." }
                    $connectSplat.Thumbprint = $CertificateThumbprint
                    $connectSplat.Tenant = $TenantId
                }
                else {
                    $connectSplat.Interactive = $true
                    if ($TenantId) { $connectSplat.Tenant = $TenantId }
                }

                $script:Connection = Connect-SPMSite @connectSplat
                $script:WebServerRelativeUrl = $null   # recalculé pour le nouveau site
                $currentSite = $siteUrl
            }
            catch {
                Write-SPMLog "Erreur de connexion au site $siteUrl : $($_.Exception.Message)" -Level "ERROR" -Operation 'Connect'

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

        # Vérifier que la bibliothèque existe avant de continuer
        try {
            Invoke-SPMWithRetry -Operation 'Get-PnPList' -ScriptBlock {
                Get-PnPList -Identity $libraryName -Connection $script:Connection -ErrorAction Stop
            } | Out-Null
        }
        catch {
            Write-SPMLog "Bibliothèque introuvable ou accès refusé: '$libraryName' sur $siteUrl - $($_.Exception.Message)" -Level "WARNING"
            $resolvedLibrary = Resolve-LibraryName -LibraryName $libraryName

            if ($resolvedLibrary) {
                Write-SPMLog "Bibliothèque trouvée par résolution automatique: '$resolvedLibrary' (à partir de '$libraryName')" -Level "INFO"
                $libraryName = $resolvedLibrary
            }
            else {
                Write-SPMLog "Aucune correspondance trouvée pour la bibliothèque '$libraryName'. Abandon de la ligne." -Level "ERROR"
                $errorCount++

                $results.Add([PSCustomObject]@{
                        LineNumber = $lineNumber
                        SiteURL = $siteUrl
                        LibraryName = $libraryName
                        FolderName = $folderName
                        FolderType = $folderType
                        Status = "Error"
                        Message = "Bibliothèque introuvable ou accès refusé"
                    }) | Out-Null

                continue
            }
        }
        
        # S'assurer que le dossier parent existe (optionnel)
        if (-not $SkipParentFolderCreation -and -not [string]::IsNullOrWhiteSpace($parentPath)) {
            $parentCreated = Initialize-FolderPath -LibraryName $libraryName -ParentPath $parentPath

            if (-not $parentCreated) {
                Write-SPMLog "Impossible de créer le chemin parent, abandon de la ligne" -Level "ERROR"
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
        elseif ($SkipParentFolderCreation -and -not [string]::IsNullOrWhiteSpace($parentPath)) {
            Write-SPMLog "Skip parent folder creation pour '$parentPath' (option activée)" -Level "INFO"
        }
        
        # Créer le dossier ou Document Set selon le type
        $result = $null
        
        if ($folderType -eq "DOSSIERNORMAL") {
            Write-SPMLog "Création d'un dossier normal..." -Level "INFO"
            $result = New-NormalFolder -LibraryName $libraryName -FolderName $folderName -ParentPath $parentPath
        }
        elseif ($folderType -eq "DOCSET") {
            if (-not [string]::IsNullOrWhiteSpace($contentTypeName)) {
                Write-SPMLog "Création d'un Document Set avec Content Type spécifié: '$contentTypeName'..." -Level "INFO"
            }
            else {
                Write-SPMLog "Création d'un Document Set (détection automatique du Content Type)..." -Level "INFO"
            }
            
            $result = New-SPDocumentSet `
                -LibraryName $libraryName `
                -DocSetName $folderName `
                -ParentPath $parentPath `
                -MetadataType $metadataType `
                -MetadataFieldName $metadataFieldName `
                -MetadataValue $metadataValue `
                -ContentTypeId $script:ContentTypeId `
                -ContentTypeName $contentTypeName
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
                if ($folderType -eq "DOCSET" -and $result.MetadataApplied) {
                    $message += " avec métadonnée ($($result.MetadataType))"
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
                MetadataType = $metadataType
                MetadataFieldName = $metadataFieldName
                MetadataValue = $metadataValue
                Status = $status
                Message = $message
                Path = $result.Path
            }) | Out-Null
    }
    catch {
        Write-SPMLog "Erreur inattendue ligne $lineNumber : $($_.Exception.Message)" -Level "ERROR"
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
Write-Host "   • ⏭️  Lignes ignorées:    $ignoredCount" -ForegroundColor DarkYellow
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
Write-SPMLog "Résultats exportés vers: $resultsPath" -Level "SUCCESS"

# Afficher les erreurs s'il y en a
if ($errorCount -gt 0) {
    Write-Host "❌ Éléments en erreur:" -ForegroundColor Red
    $results | Where-Object { $_.Status -eq "Error" } | ForEach-Object {
        Write-Host "   • Ligne $($_.LineNumber): $($_.FolderName) - $($_.Message)" -ForegroundColor Red
    }
    Write-Host ""
}

Write-SPMLog "Traitement terminé - Succès: $successCount, Erreurs: $errorCount, Existants: $skippedCount, Ignorés: $ignoredCount" -Level "INFO"
Write-Host "✅ Script terminé avec succès!" -ForegroundColor Green
Write-Host ""

# Statistiques de résilience (throttling, nouvelles tentatives)
$spmStats = Get-SPMStatistics
Write-Host "🛡️  Résilience:" -ForegroundColor Yellow
Write-Host "   • Appels PnP:            $($spmStats.Calls)" -ForegroundColor White
Write-Host "   • Nouvelles tentatives:  $($spmStats.Retries)" -ForegroundColor White
Write-Host "   • Événements throttling: $($spmStats.ThrottleEvents)" -ForegroundColor $(if ($spmStats.ThrottleEvents -gt 0) { 'Yellow' } else { 'White' })
Write-Host "   • Temps d'attente total: $([math]::Round($spmStats.ThrottleWaitMs / 1000, 1)) s" -ForegroundColor White
Write-Host "   • Échecs définitifs:     $($spmStats.Failures)" -ForegroundColor $(if ($spmStats.Failures -gt 0) { 'Red' } else { 'White' })
Write-Host ""
Write-Host "   • Journal NDJSON:        $jsonLogPath" -ForegroundColor Gray
Write-Host ""

Write-SPMLog "Statistiques de résilience" -Level "INFO" -Operation 'Summary' -Data @{
    calls = $spmStats.Calls
    retries = $spmStats.Retries
    throttleEvents = $spmStats.ThrottleEvents
    throttleWaitMs = $spmStats.ThrottleWaitMs
    failures = $spmStats.Failures
    created = $successCount
    alreadyExists = $skippedCount
    errors = $errorCount
}

# Déconnexion : une seule fois, en fin de traitement
Disconnect-SPMAllSites
