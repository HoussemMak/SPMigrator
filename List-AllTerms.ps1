# ============================================================================
# List All Terms - Lister tous les termes du magasin de métadonnées
# ============================================================================
# Description: Liste tous les termes disponibles dans un Term Set
#              pour vérifier les codes de classification valides
# Usage: .\List-AllTerms.ps1 -SiteUrl "https://..." -TermGroup "..." -TermSet "..."
# ============================================================================

param(
    [Parameter(Mandatory = $false)]
    [string]$SiteUrl,
    
    [Parameter(Mandatory = $false)]
    [string]$ClientId = "00000000-0000-0000-0000-000000000000",
    
    [Parameter(Mandatory = $false)]
    [string]$TermGroupName = "GID-Global",
    
    [Parameter(Mandatory = $false)]
    [string]$TermSetName = "Plan Classification",
    
    [Parameter(Mandatory = $false)]
    [switch]$ExportToCsv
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
Write-Host "║          📋 Liste des termes de classification 📋           ║" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# Demander l'URL si non fournie
if ([string]::IsNullOrWhiteSpace($SiteUrl)) {
    Write-Host "📌 Entrez l'URL de votre site SharePoint:" -ForegroundColor Cyan
    $SiteUrl = Read-Host "URL"
}

if ([string]::IsNullOrWhiteSpace($SiteUrl)) {
    Write-Host "❌ URL requise" -ForegroundColor Red
    exit 1
}

Write-Host ""
Write-Host "Configuration:" -ForegroundColor Yellow
Write-Host "  Site:         $SiteUrl" -ForegroundColor White
Write-Host "  Term Group:   $TermGroupName" -ForegroundColor White
Write-Host "  Term Set:     $TermSetName" -ForegroundColor White
Write-Host ""
Write-Host "Connexion..." -ForegroundColor Gray

try {
    Connect-PnPOnline -Url $SiteUrl -Interactive -ClientId $ClientId -WarningAction SilentlyContinue -ErrorAction Stop
    Write-Host "✅ Connexion établie" -ForegroundColor Green
    Write-Host ""
}
catch {
    Write-Host "❌ Erreur de connexion: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

Write-Host "Vérification du Term Group et Term Set..." -ForegroundColor Gray

try {
    # D'abord, vérifier si le Term Group existe
    $termGroup = Get-PnPTermGroup -Identity $TermGroupName -ErrorAction SilentlyContinue
    
    if (-not $termGroup) {
        Write-Host "❌ Term Group '$TermGroupName' non trouvé" -ForegroundColor Red
        Write-Host ""
        Write-Host "Groupes disponibles:" -ForegroundColor Yellow
        $allGroups = Get-PnPTermGroup -ErrorAction SilentlyContinue
        if ($allGroups) {
            foreach ($group in $allGroups) {
                Write-Host "  • $($group.Name)" -ForegroundColor White
            }
        }
        else {
            Write-Host "  Aucun groupe accessible" -ForegroundColor Gray
        }
        Write-Host ""
        exit 1
    }
    
    Write-Host "✅ Term Group trouvé: $TermGroupName" -ForegroundColor Green
    
    # Ensuite, vérifier si le Term Set existe
    $termSet = Get-PnPTermSet -TermGroup $TermGroupName -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $TermSetName }
    
    if (-not $termSet) {
        Write-Host "❌ Term Set '$TermSetName' non trouvé dans le groupe '$TermGroupName'" -ForegroundColor Red
        Write-Host ""
        Write-Host "Term Sets disponibles dans '$TermGroupName':" -ForegroundColor Yellow
        $allTermSets = Get-PnPTermSet -TermGroup $TermGroupName -ErrorAction SilentlyContinue
        if ($allTermSets) {
            foreach ($ts in $allTermSets) {
                Write-Host "  • $($ts.Name)" -ForegroundColor White
            }
        }
        else {
            Write-Host "  Aucun Term Set trouvé" -ForegroundColor Gray
        }
        Write-Host ""
        exit 1
    }
    
    Write-Host "✅ Term Set trouvé: $TermSetName" -ForegroundColor Green
    Write-Host ""
    
}
catch {
    Write-Host "❌ Erreur lors de la vérification: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    Write-Host "Conseil: Vérifiez que vous avez les permissions d'accès au magasin de termes" -ForegroundColor Yellow
    exit 1
}

Write-Host "Récupération des termes..." -ForegroundColor Gray
Write-Host ""

try {
    # Récupérer tous les termes du Term Set
    $terms = Get-PnPTerm -TermSet $TermSetName -TermGroup $TermGroupName -Recursive -ErrorAction Stop
    
    # Convertir en tableau si ce n'est pas déjà fait
    if ($terms -isnot [array]) {
        $terms = @($terms)
    }
    
    if ($terms.Count -eq 0 -or $null -eq $terms) {
        Write-Host "⚠️ Aucun terme trouvé dans le Term Set '$TermSetName'" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Le Term Set existe mais ne contient aucun terme." -ForegroundColor Gray
        Write-Host "Ajoutez des termes via SharePoint Admin Center → Term Store" -ForegroundColor Gray
        exit 1
    }
    
    Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Green
    Write-Host "║         Termes trouvés: $($terms.Count.ToString().PadLeft(4)) terme(s)                      ║" -ForegroundColor Green
    Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Green
    Write-Host ""
    
    # Créer une collection pour l'export
    $termList = @()
    
    # Fonction récursive pour afficher les termes avec indentation
    function Show-TermHierarchy {
        param(
            [Parameter(Mandatory = $true)]
            $Terms,
            [int]$Level = 0,
            [string]$ParentPath = ""
        )
        
        # S'assurer que $Terms est un tableau
        if ($Terms -isnot [array]) {
            $Terms = @($Terms)
        }
        
        foreach ($term in $Terms) {
            if ($null -eq $term) { continue }
            
            try {
                $indent = "  " * $Level
                $prefix = if ($Level -eq 0) { "📁" } else { "└─" }
                
                # Chemin complet
                $fullPath = if ($ParentPath) { "$ParentPath / $($term.Name)" } else { $term.Name }
                
                Write-Host "$indent$prefix $($term.Name)" -ForegroundColor White
                Write-Host "$indent   ID: $($term.Id)" -ForegroundColor Gray
                
                # Ajouter à la liste d'export
                $labelText = ""
                try {
                    if ($term.Labels -and $term.Labels.Count -gt 0) {
                        $labelText = ($term.Labels | ForEach-Object { $_.Value }) -join "; "
                    }
                }
                catch {
                    $labelText = "N/A"
                }
                
                $script:termList += [PSCustomObject]@{
                    Name = $term.Name
                    Id = $term.Id
                    Path = $fullPath
                    Level = $Level
                    Labels = $labelText
                }
                
                # Si le terme a des enfants, les afficher récursivement
                try {
                    if ($term.Terms -and $term.Terms.Count -gt 0) {
                        Show-TermHierarchy -Terms $term.Terms -Level ($Level + 1) -ParentPath $fullPath
                    }
                }
                catch {
                    # Erreur non bloquante : l'appelant poursuit avec une valeur par defaut.
                    Write-Debug "Ignore : $($_.Exception.Message)"
                }
            }
            catch {
                Write-Host "$indent⚠️ Erreur lors du traitement d'un terme: $($_.Exception.Message)" -ForegroundColor Yellow
            }
        }
    }
    
    # Afficher tous les termes
    Show-TermHierarchy -Terms $terms
    
    Write-Host ""
    Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
    Write-Host ""
    
    # Export vers CSV si demandé
    if ($ExportToCsv -or $terms.Count -gt 20) {
        $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
        $exportPath = ".\Logs\TermsList_$timestamp.csv"
        
        if (-not (Test-Path ".\Logs")) {
            New-Item -ItemType Directory -Path ".\Logs" | Out-Null
        }
        
        $termList | Export-Csv -Path $exportPath -NoTypeInformation -Encoding UTF8
        
        Write-Host "📄 Liste exportée vers: $exportPath" -ForegroundColor Green
        Write-Host ""
    }
    
    # Afficher un résumé pratique
    Write-Host "💡 Pour utiliser ces termes dans votre CSV:" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "   Copiez EXACTEMENT le nom du terme (sensible à la casse)" -ForegroundColor Gray
    Write-Host "   Exemples de la colonne ClassificationCode:" -ForegroundColor Gray
    Write-Host ""
    
    # Afficher quelques exemples
    $termList | Select-Object -First 5 | ForEach-Object {
        Write-Host "      $($_.Name)" -ForegroundColor White
    }
    
    if ($termList.Count -gt 5) {
        Write-Host "      ..." -ForegroundColor Gray
    }
    
    Write-Host ""
    
}
catch {
    Write-Host "❌ Erreur: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    
    if ($_.Exception.Message -like "*term set*not found*" -or $_.Exception.Message -like "*does not exist*") {
        Write-Host "Le Term Set '$TermSetName' semble ne pas exister ou être inaccessible" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Pour lister les Term Sets disponibles, exécutez:" -ForegroundColor Yellow
        Write-Host "  Connect-PnPOnline -Url '$SiteUrl' -Interactive" -ForegroundColor Gray
        Write-Host "  Get-PnPTermGroup | Select-Object Name" -ForegroundColor Gray
        Write-Host "  Get-PnPTermSet -TermGroup 'NomDuGroupe'" -ForegroundColor Gray
    }
    elseif ($_.Exception.Message -like "*index*") {
        Write-Host "Erreur d'accès au magasin de termes." -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Causes possibles:" -ForegroundColor Yellow
        Write-Host "  • Permissions insuffisantes sur le magasin de termes" -ForegroundColor Gray
        Write-Host "  • Le Term Group ou Term Set n'existe pas" -ForegroundColor Gray
        Write-Host "  • Le magasin de termes est vide ou corrompu" -ForegroundColor Gray
        Write-Host ""
        Write-Host "Solution:" -ForegroundColor Cyan
        Write-Host "  Vérifiez vos permissions et l'existence des termes via:" -ForegroundColor Gray
        Write-Host "  SharePoint Admin Center → Content services → Term store" -ForegroundColor Gray
    }
    
    exit 1
}

# Déconnexion
try {
    Disconnect-PnPOnline -ErrorAction SilentlyContinue
}
catch {
    # Erreur non bloquante : l'appelant poursuit avec une valeur par defaut.
    Write-Debug "Ignore : $($_.Exception.Message)"
}

Write-Host "✅ Terminé" -ForegroundColor Green
Write-Host ""

