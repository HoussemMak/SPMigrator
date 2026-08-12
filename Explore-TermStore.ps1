# ============================================================================
# Explore Term Store - Explorer le magasin de termes pas à pas
# ============================================================================
# Description: Script interactif pour explorer le Term Store et trouver
#              les bons noms de Term Group, Term Set et termes
# Usage: .\Explore-TermStore.ps1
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

# Importer le module
Import-Module PnP.PowerShell -DisableNameChecking -ErrorAction Stop

Clear-Host
Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║            🔍 Explorateur du Term Store 🔍                   ║" -ForegroundColor Cyan
Write-Host "║         Navigation interactive dans les termes               ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# Demander l'URL si non fournie
if ([string]::IsNullOrWhiteSpace($SiteUrl)) {
    Write-Host "📌 Entrez l'URL de votre site SharePoint:" -ForegroundColor Cyan
    Write-Host "   Exemple: https://contoso.sharepoint.com/sites/monsite" -ForegroundColor Gray
    $SiteUrl = Read-Host "URL"
}

if ([string]::IsNullOrWhiteSpace($SiteUrl)) {
    Write-Host "❌ URL requise" -ForegroundColor Red
    exit 1
}

Write-Host ""
Write-Host "Connexion à $SiteUrl..." -ForegroundColor Gray

try {
    Connect-PnPOnline -Url $SiteUrl -Interactive -ClientId $ClientId -WarningAction SilentlyContinue -ErrorAction Stop
    Write-Host "✅ Connexion établie" -ForegroundColor Green
    Write-Host ""
}
catch {
    Write-Host "❌ Erreur de connexion: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

# ============================================================================
# ÉTAPE 1 : Lister les Term Groups
# ============================================================================

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host "  ÉTAPE 1 : Groupes de termes (Term Groups)" -ForegroundColor Yellow
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host ""

try {
    Write-Host "Récupération des groupes de termes..." -ForegroundColor Gray
    $termGroups = Get-PnPTermGroup -ErrorAction Stop
    
    if ($termGroups.Count -eq 0) {
        Write-Host "⚠️ Aucun groupe de termes trouvé" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Raisons possibles:" -ForegroundColor Yellow
        Write-Host "  • Vous n'avez pas les permissions sur le Term Store" -ForegroundColor Gray
        Write-Host "  • Le Term Store n'est pas configuré" -ForegroundColor Gray
        Write-Host "  • Connectez-vous avec un compte administrateur" -ForegroundColor Gray
        exit 1
    }
    
    Write-Host ""
    Write-Host "📁 Groupes de termes disponibles:" -ForegroundColor Green
    Write-Host ""
    
    $index = 1
    $groupList = @()
    
    foreach ($group in $termGroups) {
        Write-Host "   [$index] $($group.Name)" -ForegroundColor White
        Write-Host "       ID: $($group.Id)" -ForegroundColor Gray
        $groupList += $group
        $index++
    }
    
    Write-Host ""
    Write-Host "Entrez le numéro du groupe à explorer (ou 'q' pour quitter):" -ForegroundColor Cyan
    $choice = Read-Host "Choix"
    
    if ($choice -eq 'q' -or $choice -eq 'Q') {
        Write-Host "Terminé" -ForegroundColor Gray
        exit 0
    }
    
    $choiceNum = 0
    if (-not [int]::TryParse($choice, [ref]$choiceNum) -or $choiceNum -lt 1 -or $choiceNum -gt $groupList.Count) {
        Write-Host "❌ Choix invalide" -ForegroundColor Red
        exit 1
    }
    
    $selectedGroup = $groupList[$choiceNum - 1]
    Write-Host ""
    Write-Host "✅ Groupe sélectionné: $($selectedGroup.Name)" -ForegroundColor Green
    Write-Host ""
    
}
catch {
    Write-Host "❌ Erreur: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    Write-Host "Conseil: Assurez-vous d'avoir les permissions administrateur sur le Term Store" -ForegroundColor Yellow
    exit 1
}

# ============================================================================
# ÉTAPE 2 : Lister les Term Sets du groupe sélectionné
# ============================================================================

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host "  ÉTAPE 2 : Jeux de termes (Term Sets) dans '$($selectedGroup.Name)'" -ForegroundColor Yellow
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host ""

try {
    Write-Host "Récupération des Term Sets..." -ForegroundColor Gray
    $termSets = Get-PnPTermSet -TermGroup $selectedGroup.Name -ErrorAction Stop
    
    if ($termSets.Count -eq 0) {
        Write-Host "⚠️ Aucun Term Set trouvé dans ce groupe" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Le groupe existe mais ne contient aucun Term Set." -ForegroundColor Gray
        Write-Host "Ajoutez des Term Sets via SharePoint Admin Center → Term Store" -ForegroundColor Gray
        exit 1
    }
    
    Write-Host ""
    Write-Host "📋 Term Sets disponibles:" -ForegroundColor Green
    Write-Host ""
    
    $index = 1
    $termSetList = @()
    
    foreach ($termSet in $termSets) {
        Write-Host "   [$index] $($termSet.Name)" -ForegroundColor White
        Write-Host "       ID: $($termSet.Id)" -ForegroundColor Gray
        $termSetList += $termSet
        $index++
    }
    
    Write-Host ""
    Write-Host "Entrez le numéro du Term Set à explorer (ou 'q' pour quitter):" -ForegroundColor Cyan
    $choice = Read-Host "Choix"
    
    if ($choice -eq 'q' -or $choice -eq 'Q') {
        Write-Host "Terminé" -ForegroundColor Gray
        exit 0
    }
    
    $choiceNum = 0
    if (-not [int]::TryParse($choice, [ref]$choiceNum) -or $choiceNum -lt 1 -or $choiceNum -gt $termSetList.Count) {
        Write-Host "❌ Choix invalide" -ForegroundColor Red
        exit 1
    }
    
    $selectedTermSet = $termSetList[$choiceNum - 1]
    Write-Host ""
    Write-Host "✅ Term Set sélectionné: $($selectedTermSet.Name)" -ForegroundColor Green
    Write-Host ""
    
}
catch {
    Write-Host "❌ Erreur: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

# ============================================================================
# ÉTAPE 3 : Lister tous les termes du Term Set
# ============================================================================

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host "  ÉTAPE 3 : Termes dans '$($selectedTermSet.Name)'" -ForegroundColor Yellow
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host ""

try {
    Write-Host "Récupération des termes..." -ForegroundColor Gray
    
    # Essayer d'abord sans récursif
    $terms = Get-PnPTerm -TermSet $selectedTermSet.Name -TermGroup $selectedGroup.Name -ErrorAction Stop
    
    # Convertir en tableau
    if ($terms -isnot [array]) {
        $terms = @($terms)
    }
    
    if ($terms.Count -eq 0 -or $null -eq $terms) {
        Write-Host "⚠️ Aucun terme trouvé dans ce Term Set" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Le Term Set existe mais ne contient aucun terme." -ForegroundColor Gray
        Write-Host "Ajoutez des termes via SharePoint Admin Center → Term Store" -ForegroundColor Gray
        exit 1
    }
    
    Write-Host ""
    Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Green
    Write-Host "║         Termes trouvés: $($terms.Count.ToString().PadLeft(4)) terme(s)                      ║" -ForegroundColor Green
    Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Green
    Write-Host ""
    
    # Créer une liste pour l'export
    $termList = @()
    
    Write-Host "📋 Liste des termes:" -ForegroundColor Cyan
    Write-Host ""
    
    foreach ($term in $terms) {
        if ($null -eq $term) { continue }
        
        try {
            Write-Host "   • $($term.Name)" -ForegroundColor White
            Write-Host "     ID: $($term.Id)" -ForegroundColor Gray
            
            # Vérifier s'il a des enfants
            try {
                if ($term.Terms -and $term.Terms.Count -gt 0) {
                    Write-Host "     Enfants: $($term.Terms.Count) terme(s)" -ForegroundColor Gray
                    
                    foreach ($child in $term.Terms) {
                        Write-Host "       └─ $($child.Name)" -ForegroundColor DarkGray
                        
                        $termList += [PSCustomObject]@{
                            Name = $child.Name
                            Id = $child.Id
                            Parent = $term.Name
                            Level = 1
                        }
                    }
                }
            }
            catch {
                # Erreur non bloquante : l'appelant poursuit avec une valeur par defaut.
                Write-Debug "Ignore : $($_.Exception.Message)"
            }
            
            Write-Host ""
            
            $termList += [PSCustomObject]@{
                Name = $term.Name
                Id = $term.Id
                Parent = ""
                Level = 0
            }
            
        }
        catch {
            Write-Host "   ⚠️ Erreur lors du traitement d'un terme" -ForegroundColor Yellow
        }
    }
    
    # Export vers CSV
    $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $exportPath = ".\Logs\Terms_$($selectedGroup.Name)_$($selectedTermSet.Name)_$timestamp.csv"
    
    if (-not (Test-Path ".\Logs")) {
        New-Item -ItemType Directory -Path ".\Logs" | Out-Null
    }
    
    $termList | Export-Csv -Path $exportPath -NoTypeInformation -Encoding UTF8
    
    Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "📄 Liste exportée vers: $exportPath" -ForegroundColor Green
    Write-Host ""
    
    # Résumé de configuration
    Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Green
    Write-Host "║              📋 Configuration pour vos scripts               ║" -ForegroundColor Green
    Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Green
    Write-Host ""
    Write-Host "Utilisez ces valeurs dans vos scripts:" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  TermGroupName:  $($selectedGroup.Name)" -ForegroundColor White
    Write-Host "  TermSetName:    $($selectedTermSet.Name)" -ForegroundColor White
    Write-Host ""
    Write-Host "Pour vos codes de classification (ClassificationCode):" -ForegroundColor Yellow
    Write-Host "  Copiez EXACTEMENT les noms des termes ci-dessus" -ForegroundColor Gray
    Write-Host "  (sensible à la casse, avec espaces et caractères spéciaux)" -ForegroundColor Gray
    Write-Host ""
    
}
catch {
    Write-Host "❌ Erreur: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    
    if ($_.Exception.Message -like "*index*") {
        Write-Host "💡 Solution alternative:" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Le Term Set semble avoir un problème d'accès." -ForegroundColor Gray
        Write-Host "Vérifiez manuellement via:" -ForegroundColor Gray
        Write-Host "  SharePoint Admin Center → Content services → Term store" -ForegroundColor Gray
        Write-Host "  → $($selectedGroup.Name) → $($selectedTermSet.Name)" -ForegroundColor Gray
    }
    
    exit 1
}

Write-Host ""
Write-Host "✅ Exploration terminée" -ForegroundColor Green
Write-Host ""

# Déconnexion
try {
    Disconnect-PnPOnline -ErrorAction SilentlyContinue
}
catch {
    # Erreur non bloquante : l'appelant poursuit avec une valeur par defaut.
    Write-Debug "Ignore : $($_.Exception.Message)"
}

