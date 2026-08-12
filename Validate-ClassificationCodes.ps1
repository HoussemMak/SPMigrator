# ============================================================================
# Validate Classification Codes - Valider les codes de classification du CSV
# ============================================================================
# Description: Valide tous les codes de classification d'un CSV avant exécution
#              Propose des corrections automatiques si des termes ne sont pas trouvés
# Usage: .\Validate-ClassificationCodes.ps1 -CsvPath ".\FolderCreation.csv"
# ============================================================================

param(
    [Parameter(Mandatory = $false)]
    [string]$CsvPath = ".\FolderCreation.csv",
    
    [Parameter(Mandatory = $false)]
    [string]$SiteUrl,
    
    [Parameter(Mandatory = $false)]
    [string]$ClientId = "00000000-0000-0000-0000-000000000000",
    
    [Parameter(Mandatory = $false)]
    [string]$TermGroupName = "GID-Global",
    
    [Parameter(Mandatory = $false)]
    [string]$TermSetName = "Plan Classification",
    
    [Parameter(Mandatory = $false)]
    [switch]$AutoFix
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
Write-Host "║       ✓ Validation des codes de classification ✓            ║" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# Vérifier que le CSV existe
if (-not (Test-Path $CsvPath)) {
    Write-Host "❌ Fichier CSV introuvable: $CsvPath" -ForegroundColor Red
    exit 1
}

Write-Host "📄 Fichier CSV: $CsvPath" -ForegroundColor White
Write-Host ""

# Charger le CSV
try {
    $csvData = Import-Csv -Path $CsvPath -Encoding UTF8
    Write-Host "✅ CSV chargé: $($csvData.Count) ligne(s)" -ForegroundColor Green
}
catch {
    Write-Host "❌ Erreur de lecture du CSV: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

# Extraire les codes de classification à valider
$codesToValidate = @()
$lineMapping = @{}

foreach ($row in $csvData) {
    $lineNumber = $csvData.IndexOf($row) + 2  # +2 pour compter l'en-tête et base 1
    
    if ($row.FolderType -eq "DOCSET" -and -not [string]::IsNullOrWhiteSpace($row.ClassificationCode)) {
        $code = $row.ClassificationCode.Trim()
        
        if ($code -notin $codesToValidate) {
            $codesToValidate += $code
        }
        
        if (-not $lineMapping.ContainsKey($code)) {
            $lineMapping[$code] = @()
        }
        $lineMapping[$code] += $lineNumber
    }
}

if ($codesToValidate.Count -eq 0) {
    Write-Host "ℹ️  Aucun code de classification à valider dans le CSV" -ForegroundColor Yellow
    Write-Host "   (Aucun Document Set avec ClassificationCode renseigné)" -ForegroundColor Gray
    Write-Host ""
    exit 0
}

Write-Host "📋 Codes de classification trouvés dans le CSV:" -ForegroundColor Cyan
foreach ($code in $codesToValidate) {
    $lines = $lineMapping[$code] -join ", "
    Write-Host "   • $code (ligne(s): $lines)" -ForegroundColor White
}
Write-Host ""

# Demander l'URL si non fournie
if ([string]::IsNullOrWhiteSpace($SiteUrl)) {
    # Essayer d'extraire du CSV
    $firstSiteUrl = ($csvData | Where-Object { -not [string]::IsNullOrWhiteSpace($_.SiteURL) } | Select-Object -First 1).SiteURL
    
    if ($firstSiteUrl) {
        Write-Host "📌 URL du site détectée dans le CSV: $firstSiteUrl" -ForegroundColor Cyan
        $confirm = Read-Host "   Utiliser cette URL? (O/n)"
        
        if ($confirm -ne 'n' -and $confirm -ne 'N') {
            $SiteUrl = $firstSiteUrl
        }
    }
    
    if ([string]::IsNullOrWhiteSpace($SiteUrl)) {
        Write-Host "📌 Entrez l'URL du site SharePoint:" -ForegroundColor Cyan
        $SiteUrl = Read-Host "URL"
    }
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

# Fonction pour calculer la distance de Levenshtein (similarité)
function Get-LevenshteinDistance {
    param([string]$s1, [string]$s2)
    
    $s1 = $s1.ToLower()
    $s2 = $s2.ToLower()
    
    $len1 = $s1.Length
    $len2 = $s2.Length
    $matrix = New-Object 'int[,]' ($len1 + 1), ($len2 + 1)
    
    for ($i = 0; $i -le $len1; $i++) { $matrix[$i, 0] = $i }
    for ($j = 0; $j -le $len2; $j++) { $matrix[0, $j] = $j }
    
    for ($i = 1; $i -le $len1; $i++) {
        for ($j = 1; $j -le $len2; $j++) {
            $cost = if ($s1[$i - 1] -eq $s2[$j - 1]) { 0 } else { 1 }
            $matrix[$i, $j] = [Math]::Min(
                [Math]::Min($matrix[$i - 1, $j] + 1, $matrix[$i, $j - 1] + 1),
                $matrix[$i - 1, $j - 1] + $cost
            )
        }
    }
    
    return $matrix[$len1, $len2]
}

# Fonction pour trouver les termes similaires
function Find-SimilarTerms {
    param(
        [string]$SearchTerm,
        [array]$AllTerms,
        [int]$MaxResults = 5
    )
    
    $similarities = @()
    
    foreach ($term in $AllTerms) {
        # Calculer plusieurs types de similarité
        $distance = Get-LevenshteinDistance -s1 $SearchTerm -s2 $term.Name
        
        # Vérifier si c'est un match partiel
        $partialMatch = $term.Name -like "*$SearchTerm*" -or $SearchTerm -like "*$($term.Name)*"
        
        # Vérifier si ça commence pareil
        $startsWithMatch = $term.Name.ToLower().StartsWith($SearchTerm.ToLower())
        
        # Score composite
        $score = 100 - $distance
        if ($partialMatch) { $score += 20 }
        if ($startsWithMatch) { $score += 30 }
        
        $similarities += [PSCustomObject]@{
            Term = $term
            Score = $score
            Distance = $distance
        }
    }
    
    return $similarities | Sort-Object -Property Score -Descending | Select-Object -First $MaxResults
}

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host "  Validation des codes..." -ForegroundColor Yellow
Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
Write-Host ""

# Récupérer tous les termes disponibles
try {
    Write-Host "Chargement du magasin de termes..." -ForegroundColor Gray
    $allTerms = Get-PnPTerm -TermSet $TermSetName -TermGroup $TermGroupName -Recursive -ErrorAction Stop
    Write-Host "✅ $($allTerms.Count) terme(s) chargé(s)" -ForegroundColor Green
    Write-Host ""
}
catch {
    Write-Host "❌ Impossible de charger les termes: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

# Valider chaque code
$validationResults = @()
$hasErrors = $false
$corrections = @{}

foreach ($code in $codesToValidate) {
    Write-Host "───────────────────────────────────────────────────────────────" -ForegroundColor DarkGray
    Write-Host "Validation: $code" -ForegroundColor Cyan
    
    # Chercher le terme exact
    $exactMatch = $allTerms | Where-Object { $_.Name -eq $code }
    
    if ($exactMatch) {
        Write-Host "✅ VALIDE - Terme trouvé" -ForegroundColor Green
        Write-Host "   ID: $($exactMatch.Id)" -ForegroundColor Gray
        Write-Host "   Lignes CSV: $($lineMapping[$code] -join ', ')" -ForegroundColor Gray
        Write-Host ""
        
        $validationResults += [PSCustomObject]@{
            OriginalCode = $code
            Status = "Valid"
            MatchedTerm = $exactMatch.Name
            TermId = $exactMatch.Id
            Lines = ($lineMapping[$code] -join ', ')
            Suggestion = ""
        }
    }
    else {
        $hasErrors = $true
        Write-Host "❌ INVALIDE - Terme non trouvé" -ForegroundColor Red
        Write-Host "   Lignes CSV: $($lineMapping[$code] -join ', ')" -ForegroundColor Gray
        Write-Host ""
        
        # Chercher des termes similaires
        Write-Host "   🔍 Recherche de termes similaires..." -ForegroundColor Yellow
        $similar = Find-SimilarTerms -SearchTerm $code -AllTerms $allTerms -MaxResults 5
        
        if ($similar.Count -gt 0) {
            Write-Host "   📋 Suggestions (triées par pertinence):" -ForegroundColor Yellow
            Write-Host ""
            
            $index = 1
            foreach ($suggestion in $similar) {
                Write-Host "      [$index] $($suggestion.Term.Name)" -ForegroundColor White
                Write-Host "          Score de similarité: $($suggestion.Score)" -ForegroundColor Gray
                Write-Host "          ID: $($suggestion.Term.Id)" -ForegroundColor Gray
                Write-Host ""
                $index++
            }
            
            # Si AutoFix, proposer de corriger
            if ($AutoFix) {
                Write-Host "   💡 Correction automatique suggérée: $($similar[0].Term.Name)" -ForegroundColor Cyan
                $corrections[$code] = $similar[0].Term.Name
            }
        }
        else {
            Write-Host "   ⚠️ Aucun terme similaire trouvé" -ForegroundColor Yellow
            Write-Host ""
        }
        
        $validationResults += [PSCustomObject]@{
            OriginalCode = $code
            Status = "Invalid"
            MatchedTerm = ""
            TermId = ""
            Lines = ($lineMapping[$code] -join ', ')
            Suggestion = if ($similar.Count -gt 0) { $similar[0].Term.Name } else { "" }
        }
    }
}

Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
Write-Host ""

# Résumé
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Green
Write-Host "║                    📊 RÉSUMÉ DE VALIDATION                   ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Green
Write-Host ""

$validCount = ($validationResults | Where-Object { $_.Status -eq "Valid" }).Count
$invalidCount = ($validationResults | Where-Object { $_.Status -eq "Invalid" }).Count

Write-Host "Total de codes vérifiés:  $($codesToValidate.Count)" -ForegroundColor White
Write-Host "✅ Codes valides:         $validCount" -ForegroundColor Green
Write-Host "❌ Codes invalides:       $invalidCount" -ForegroundColor Red
Write-Host ""

# Export du rapport
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$reportPath = ".\Logs\ValidationReport_$timestamp.csv"

if (-not (Test-Path ".\Logs")) {
    New-Item -ItemType Directory -Path ".\Logs" | Out-Null
}

$validationResults | Export-Csv -Path $reportPath -NoTypeInformation -Encoding UTF8
Write-Host "📄 Rapport de validation exporté: $reportPath" -ForegroundColor Gray
Write-Host ""

# Si corrections disponibles
if ($corrections.Count -gt 0 -and $AutoFix) {
    Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
    Write-Host "  🔧 Corrections automatiques proposées" -ForegroundColor Yellow
    Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Yellow
    Write-Host ""
    
    foreach ($correction in $corrections.GetEnumerator()) {
        Write-Host "   $($correction.Key)  →  $($correction.Value)" -ForegroundColor Cyan
    }
    Write-Host ""
    
    $applyCorrections = Read-Host "Appliquer ces corrections au CSV? (O/n)"
    
    if ($applyCorrections -ne 'n' -and $applyCorrections -ne 'N') {
        # Créer une copie du CSV original
        $backupPath = $CsvPath -replace '\.csv$', "_backup_$timestamp.csv"
        Copy-Item -Path $CsvPath -Destination $backupPath
        Write-Host "📦 Backup créé: $backupPath" -ForegroundColor Gray
        
        # Appliquer les corrections
        foreach ($row in $csvData) {
            if ($row.FolderType -eq "DOCSET" -and -not [string]::IsNullOrWhiteSpace($row.ClassificationCode)) {
                $originalCode = $row.ClassificationCode.Trim()
                if ($corrections.ContainsKey($originalCode)) {
                    $row.ClassificationCode = $corrections[$originalCode]
                }
            }
        }
        
        # Sauvegarder le CSV corrigé
        $csvData | Export-Csv -Path $CsvPath -NoTypeInformation -Encoding UTF8
        
        Write-Host "✅ Corrections appliquées au CSV: $CsvPath" -ForegroundColor Green
        Write-Host ""
    }
}

# Conclusion
if ($hasErrors) {
    Write-Host "⚠️  Des erreurs ont été détectées" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Actions recommandées:" -ForegroundColor Yellow
    Write-Host "  1. Consultez le rapport: $reportPath" -ForegroundColor Gray
    Write-Host "  2. Corrigez les codes dans le CSV" -ForegroundColor Gray
    Write-Host "  3. Relancez ce script pour valider" -ForegroundColor Gray
    Write-Host ""
    Write-Host "Ou exécutez avec -AutoFix pour des corrections automatiques:" -ForegroundColor Yellow
    Write-Host "  .\Validate-ClassificationCodes.ps1 -AutoFix" -ForegroundColor Gray
    Write-Host ""
}
else {
    Write-Host "🎉 Tous les codes de classification sont valides!" -ForegroundColor Green
    Write-Host ""
    Write-Host "Vous pouvez maintenant exécuter:" -ForegroundColor Cyan
    Write-Host "  .\SharePoint-CreateFolders-FromCSV.ps1" -ForegroundColor White
    Write-Host ""
}

# Déconnexion
try {
    Disconnect-PnPOnline -ErrorAction SilentlyContinue
}
catch {
    # Erreur non bloquante : l'appelant poursuit avec une valeur par defaut.
    Write-Debug "Ignore : $($_.Exception.Message)"
}

