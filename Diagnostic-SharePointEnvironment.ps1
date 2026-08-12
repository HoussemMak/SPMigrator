# ============================================================================
# Script de diagnostic d'environnement SharePoint
# ============================================================================
# Description: Collecte automatiquement les informations de configuration
#              nécessaires pour le script SharePoint-CreateFolders-FromCSV.ps1
# Usage: Exécutez ce script avant de configurer le script principal
# ============================================================================

param(
    [Parameter(Mandatory = $false)]
    [string]$SiteUrl,
    
    [Parameter(Mandatory = $false)]
    [string]$ClientId = "00000000-0000-0000-0000-000000000000"
)

# Supprimer les avertissements
$env:PNPPOWERSHELL_UPDATECHECK = "false"
$env:PNP_DISABLETELEMETRY = "true"
$global:WarningPreference = 'SilentlyContinue'
$global:ProgressPreference = 'SilentlyContinue'

# Importer le module PnP.PowerShell
try {
    Import-Module PnP.PowerShell -DisableNameChecking -ErrorAction Stop
}
catch {
    Write-Host "❌ Erreur: Le module PnP.PowerShell n'est pas installé" -ForegroundColor Red
    Write-Host "Installez-le avec: Install-Module -Name PnP.PowerShell -Scope CurrentUser" -ForegroundColor Yellow
    exit 1
}

Clear-Host
Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║         🔍 Diagnostic d'environnement SharePoint 🔍         ║" -ForegroundColor Cyan
Write-Host "║       Collecte des informations de configuration            ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# Demander l'URL du site si non fournie
if ([string]::IsNullOrWhiteSpace($SiteUrl)) {
    Write-Host "📌 Entrez l'URL de votre site SharePoint" -ForegroundColor Cyan
    Write-Host "   Exemple: https://contoso.sharepoint.com/sites/monsite" -ForegroundColor Gray
    $SiteUrl = Read-Host "URL du site"
}

if ([string]::IsNullOrWhiteSpace($SiteUrl)) {
    Write-Host "❌ URL du site requise" -ForegroundColor Red
    exit 1
}

Write-Host ""
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host "  Connexion au site SharePoint..." -ForegroundColor Yellow
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host ""

try {
    Connect-PnPOnline -Url $SiteUrl -Interactive -ClientId $ClientId -WarningAction SilentlyContinue -ErrorAction Stop
    Write-Host "✅ Connexion établie avec succès" -ForegroundColor Green
    Write-Host ""
}
catch {
    Write-Host "❌ Erreur de connexion: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    Write-Host "Vérifiez:" -ForegroundColor Yellow
    Write-Host "  1. L'URL du site est correcte" -ForegroundColor Yellow
    Write-Host "  2. Vous avez les permissions d'accès au site" -ForegroundColor Yellow
    Write-Host "  3. Le ClientId est valide" -ForegroundColor Yellow
    exit 1
}

# Créer un hashtable pour stocker les résultats
$diagnosticResults = @{
    SiteUrl = $SiteUrl
    ClientId = $ClientId
    TenantId = ""
    ContentTypes = @()
    TermGroups = @()
    TaxonomyFields = @()
    Recommendations = @()
}

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host "  1️⃣  Informations du Tenant" -ForegroundColor Cyan
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host ""

try {
    # Extraire le nom du tenant de l'URL
    if ($SiteUrl -match "https://([^.]+)\.sharepoint\.com") {
        $tenantName = $Matches[1]
        $suggestedTenantId = "$contoso.onmicrosoft.com"
        
        $diagnosticResults.TenantId = $suggestedTenantId
        
        Write-Host "📌 Informations détectées:" -ForegroundColor Green
        Write-Host "   Nom du tenant:     $tenantName" -ForegroundColor White
        Write-Host "   TenantId suggéré:  $suggestedTenantId" -ForegroundColor White
        Write-Host ""
        
        $diagnosticResults.Recommendations += "Utilisez '$suggestedTenantId' comme TenantId"
    }
}
catch {
    Write-Host "⚠️ Impossible d'extraire les informations du tenant" -ForegroundColor Yellow
    Write-Host ""
}

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host "  2️⃣  Types de contenu (Content Types)" -ForegroundColor Cyan
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host ""

try {
    Write-Host "Recherche des Content Types de type Document Set..." -ForegroundColor Gray
    $contentTypes = Get-PnPContentType -ErrorAction SilentlyContinue
    
    # Filtrer les Document Sets (commence par 0x0120D520)
    $docSetTypes = $contentTypes | Where-Object { $_.Id -like "0x0120D520*" }
    
    if ($docSetTypes.Count -gt 0) {
        Write-Host ""
        Write-Host "📌 Document Sets trouvés:" -ForegroundColor Green
        Write-Host ""
        
        foreach ($ct in $docSetTypes) {
            Write-Host "   ✓ Nom: $($ct.Name)" -ForegroundColor White
            Write-Host "     ID:  $($ct.Id)" -ForegroundColor Gray
            Write-Host ""
            
            $diagnosticResults.ContentTypes += @{
                Name = $ct.Name
                Id = $ct.Id
            }
        }
        
        # Recommandation
        $defaultDocSet = $docSetTypes | Where-Object { $_.Name -eq "Document Set" } | Select-Object -First 1
        if ($defaultDocSet) {
            $diagnosticResults.Recommendations += "Utilisez '$($defaultDocSet.Id)' comme ContentTypeId (Document Set standard)"
        }
        else {
            $diagnosticResults.Recommendations += "Utilisez '$($docSetTypes[0].Id)' comme ContentTypeId"
        }
    }
    else {
        Write-Host "⚠️ Aucun Document Set trouvé sur ce site" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Actions possibles:" -ForegroundColor Yellow
        Write-Host "  • Activez la fonctionnalité Document Sets sur le site" -ForegroundColor Gray
        Write-Host "  • Ajoutez le type de contenu Document Set à votre bibliothèque" -ForegroundColor Gray
        Write-Host ""
        
        $diagnosticResults.Recommendations += "Activez les Document Sets sur votre site avant d'utiliser le script"
    }
}
catch {
    Write-Host "❌ Erreur lors de la récupération des Content Types: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
}

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host "  3️⃣  Magasin de termes (Term Store)" -ForegroundColor Cyan
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host ""

try {
    Write-Host "Récupération des groupes de termes..." -ForegroundColor Gray
    $termGroups = Get-PnPTermGroup -ErrorAction Stop
    
    if ($termGroups.Count -gt 0) {
        Write-Host ""
        Write-Host "📌 Groupes de termes trouvés:" -ForegroundColor Green
        Write-Host ""
        
        foreach ($group in $termGroups) {
            Write-Host "   📁 Groupe: $($group.Name)" -ForegroundColor White
            
            try {
                $termSets = Get-PnPTermSet -TermGroup $group.Name -ErrorAction SilentlyContinue
                
                $groupInfo = @{
                    GroupName = $group.Name
                    TermSets = @()
                }
                
                foreach ($termSet in $termSets) {
                    Write-Host "      └─ 📋 Term Set: $($termSet.Name)" -ForegroundColor Gray
                    $groupInfo.TermSets += $termSet.Name
                }
                
                $diagnosticResults.TermGroups += $groupInfo
                Write-Host ""
            }
            catch {
                Write-Host "      ⚠️ Impossible d'accéder aux Term Sets de ce groupe" -ForegroundColor Yellow
                Write-Host ""
            }
        }
        
        # Recommandations
        $gidGlobal = $termGroups | Where-Object { $_.Name -eq "GID-Global" }
        if ($gidGlobal) {
            $diagnosticResults.Recommendations += "Utilisez 'GID-Global' comme TermGroupName (détecté)"
            
            # Chercher Plan Classification
            try {
                $planClassif = Get-PnPTermSet -TermGroup "GID-Global" -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq "Plan Classification" }
                if ($planClassif) {
                    $diagnosticResults.Recommendations += "Utilisez 'Plan Classification' comme TermSetName (détecté)"
                }
            }
            catch {
                # Erreur non bloquante : l'appelant poursuit avec une valeur par defaut.
                Write-Debug "Ignore : $($_.Exception.Message)"
            }
        }
        else {
            if ($termGroups.Count -gt 0) {
                $diagnosticResults.Recommendations += "Utilisez '$($termGroups[0].Name)' comme TermGroupName"
            }
        }
    }
    else {
        Write-Host "⚠️ Aucun groupe de termes trouvé" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Raisons possibles:" -ForegroundColor Yellow
        Write-Host "  • Vous n'avez pas les permissions d'accès au magasin de termes" -ForegroundColor Gray
        Write-Host "  • Le magasin de termes n'est pas configuré" -ForegroundColor Gray
        Write-Host ""
        
        $diagnosticResults.Recommendations += "Contactez votre administrateur SharePoint pour accéder au magasin de termes"
    }
}
catch {
    Write-Host "❌ Erreur lors de l'accès au magasin de termes: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    Write-Host "💡 Cela peut être normal si:" -ForegroundColor Yellow
    Write-Host "   • Vous n'êtes pas administrateur du magasin de termes" -ForegroundColor Gray
    Write-Host "   • Le magasin de termes n'est pas utilisé dans votre environnement" -ForegroundColor Gray
    Write-Host ""
}

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host "  4️⃣  Champs de métadonnées (Taxonomy Fields)" -ForegroundColor Cyan
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host ""

try {
    Write-Host "Recherche dans la bibliothèque 'Documents'..." -ForegroundColor Gray
    $list = Get-PnPList -Identity "Documents" -ErrorAction Stop
    $fields = Get-PnPField -List $list -ErrorAction Stop
    
    # Filtrer les champs de type taxonomie
    $taxFields = $fields | Where-Object { $_.TypeAsString -eq "TaxonomyFieldType" -or $_.TypeAsString -eq "TaxonomyFieldTypeMulti" }
    
    if ($taxFields.Count -gt 0) {
        Write-Host ""
        Write-Host "📌 Champs de taxonomie trouvés dans 'Documents':" -ForegroundColor Green
        Write-Host ""
        
        foreach ($field in $taxFields) {
            Write-Host "   ✓ Nom affiché:   $($field.Title)" -ForegroundColor White
            Write-Host "     Nom interne:   $($field.InternalName)" -ForegroundColor Gray
            Write-Host "     Type:          $($field.TypeAsString)" -ForegroundColor Gray
            Write-Host ""
            
            $diagnosticResults.TaxonomyFields += @{
                DisplayName = $field.Title
                InternalName = $field.InternalName
                Type = $field.TypeAsString
            }
        }
        
        # Recommandation
        $codeClassif = $taxFields | Where-Object { $_.Title -like "*Classification*" -or $_.InternalName -like "*Classification*" } | Select-Object -First 1
        if ($codeClassif) {
            $diagnosticResults.Recommendations += "Utilisez '$($codeClassif.InternalName)' comme ClassificationFieldName (détecté)"
        }
        else {
            $diagnosticResults.Recommendations += "Utilisez '$($taxFields[0].InternalName)' comme ClassificationFieldName"
        }
    }
    else {
        Write-Host "⚠️ Aucun champ de taxonomie trouvé dans 'Documents'" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Actions possibles:" -ForegroundColor Yellow
        Write-Host "  • Ajoutez une colonne de métadonnées gérées à votre bibliothèque" -ForegroundColor Gray
        Write-Host "  • Vérifiez le nom de la bibliothèque (par défaut: 'Documents')" -ForegroundColor Gray
        Write-Host ""
    }
    
    # Chercher dans d'autres bibliothèques
    Write-Host "Recherche dans d'autres bibliothèques..." -ForegroundColor Gray
    $allLists = Get-PnPList | Where-Object { $_.BaseTemplate -eq 101 } # Document Libraries
    
    foreach ($lib in $allLists | Select-Object -First 5) {
        if ($lib.Title -ne "Documents") {
            try {
                $libFields = Get-PnPField -List $lib -ErrorAction SilentlyContinue
                $libTaxFields = $libFields | Where-Object { $_.TypeAsString -eq "TaxonomyFieldType" }
                
                if ($libTaxFields.Count -gt 0) {
                    Write-Host "   Trouvé dans '$($lib.Title)': $($libTaxFields.Count) champ(s) de taxonomie" -ForegroundColor Gray
                }
            }
            catch {
                # Erreur non bloquante : l'appelant poursuit avec une valeur par defaut.
                Write-Debug "Ignore : $($_.Exception.Message)"
            }
        }
    }
    Write-Host ""
    
}
catch {
    Write-Host "⚠️ Bibliothèque 'Documents' non trouvée ou inaccessible" -ForegroundColor Yellow
    Write-Host ""
}

# ============================================================================
# Résumé et recommandations
# ============================================================================

Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Green
Write-Host "║                    📋 RÉSUMÉ DU DIAGNOSTIC                   ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Green
Write-Host ""

Write-Host "🎯 Configuration recommandée pour votre environnement:" -ForegroundColor Cyan
Write-Host ""

# ClientId
Write-Host "ClientId:              $ClientId" -ForegroundColor White

# TenantId
if ($diagnosticResults.TenantId) {
    Write-Host "TenantId:              $($diagnosticResults.TenantId)" -ForegroundColor White
}
else {
    Write-Host "TenantId:              (À déterminer manuellement)" -ForegroundColor Yellow
}

# ContentTypeId
if ($diagnosticResults.ContentTypes.Count -gt 0) {
    Write-Host "ContentTypeId:         $($diagnosticResults.ContentTypes[0].Id)" -ForegroundColor White
}
else {
    Write-Host "ContentTypeId:         (Aucun Document Set trouvé)" -ForegroundColor Yellow
}

# TermGroupName
if ($diagnosticResults.TermGroups.Count -gt 0) {
    Write-Host "TermGroupName:         $($diagnosticResults.TermGroups[0].GroupName)" -ForegroundColor White
}
else {
    Write-Host "TermGroupName:         GID-Global (par défaut)" -ForegroundColor Yellow
}

# TermSetName
if ($diagnosticResults.TermGroups.Count -gt 0 -and $diagnosticResults.TermGroups[0].TermSets.Count -gt 0) {
    Write-Host "TermSetName:           $($diagnosticResults.TermGroups[0].TermSets[0])" -ForegroundColor White
}
else {
    Write-Host "TermSetName:           Plan Classification (par défaut)" -ForegroundColor Yellow
}

# ClassificationFieldName
if ($diagnosticResults.TaxonomyFields.Count -gt 0) {
    Write-Host "ClassificationField:   $($diagnosticResults.TaxonomyFields[0].InternalName)" -ForegroundColor White
}
else {
    Write-Host "ClassificationField:   Code_x0020_Classification (par défaut)" -ForegroundColor Yellow
}

Write-Host ""

# Recommandations
if ($diagnosticResults.Recommendations.Count -gt 0) {
    Write-Host "💡 Recommandations:" -ForegroundColor Yellow
    Write-Host ""
    foreach ($rec in $diagnosticResults.Recommendations) {
        Write-Host "   • $rec" -ForegroundColor Gray
    }
    Write-Host ""
}

# Exporter vers un fichier
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$exportPath = ".\Logs\Diagnostic_$timestamp.txt"

if (-not (Test-Path ".\Logs")) {
    New-Item -ItemType Directory -Path ".\Logs" | Out-Null
}

$diagnosticResults | ConvertTo-Json -Depth 10 | Out-File -FilePath $exportPath -Encoding UTF8

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host "📝 Rapport exporté vers: $exportPath" -ForegroundColor Gray
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host ""

Write-Host "✅ Diagnostic terminé!" -ForegroundColor Green
Write-Host ""
Write-Host "Prochaines étapes:" -ForegroundColor Cyan
Write-Host "  1. Notez les valeurs recommandées ci-dessus" -ForegroundColor White
Write-Host "  2. Exécutez: .\SharePoint-CreateFolders-FromCSV.ps1" -ForegroundColor White
Write-Host "  3. Confirmez ou ajustez les valeurs lors de la configuration" -ForegroundColor White
Write-Host ""

# Déconnexion
try {
    Disconnect-PnPOnline -ErrorAction SilentlyContinue
}
catch {
    # Erreur non bloquante : l'appelant poursuit avec une valeur par defaut.
    Write-Debug "Ignore : $($_.Exception.Message)"
}

