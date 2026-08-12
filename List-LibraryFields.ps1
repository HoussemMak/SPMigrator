# Liste tous les champs de la bibliothèque

param(
    [string]$SiteUrl = "https://contoso.sharepoint.com/sites/PRJ-Demo",
    [string]$LibraryName = "tralala",
    [string]$ClientId = "00000000-0000-0000-0000-000000000000"
)

$env:PNPPOWERSHELL_UPDATECHECK = "false"
$env:PNP_DISABLETELEMETRY = "true"
$global:WarningPreference = 'SilentlyContinue'
$global:ProgressPreference = 'SilentlyContinue'

Import-Module PnP.PowerShell -DisableNameChecking -ErrorAction Stop

Clear-Host
Write-Host "`n╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║       📋 Champs de la bibliothèque '$LibraryName'" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════════════════════════════╝`n" -ForegroundColor Cyan

try {
    Write-Host "Connexion..." -ForegroundColor Gray
    Connect-PnPOnline -Url $SiteUrl -Interactive -ClientId $ClientId -WarningAction SilentlyContinue -ErrorAction Stop
    Write-Host "✅ Connecté`n" -ForegroundColor Green
    
    Write-Host "Récupération des champs de taxonomie..." -ForegroundColor Gray
    $fields = Get-PnPField -List $LibraryName | Where-Object { 
        $_.TypeAsString -eq "TaxonomyFieldType" -or $_.TypeAsString -eq "TaxonomyFieldTypeMulti" 
    }
    
    if ($fields.Count -eq 0) {
        Write-Host "⚠️ Aucun champ de taxonomie trouvé`n" -ForegroundColor Yellow
    }
    else {
        Write-Host "✅ $($fields.Count) champ(s) de taxonomie trouvé(s)`n" -ForegroundColor Green
        
        Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
        Write-Host "  CHAMPS DE TAXONOMIE" -ForegroundColor Cyan
        Write-Host "═══════════════════════════════════════════════════════════════`n" -ForegroundColor Cyan
        
        foreach ($field in $fields) {
            Write-Host "✓ Nom affiché:   $($field.Title)" -ForegroundColor Yellow
            Write-Host "  Nom interne:   $($field.InternalName)" -ForegroundColor Green
            Write-Host "  Type:          $($field.TypeAsString)" -ForegroundColor Gray
            Write-Host "  ID:            $($field.Id)" -ForegroundColor DarkGray
            
            # Vérifier si c'est celui qu'on cherche
            if ($field.Title -like "*classification*" -or $field.Title -like "*code*") {
                Write-Host "  ⭐ CANDIDAT POUR LE CHAMP DE CLASSIFICATION !" -ForegroundColor Yellow
            }
            
            Write-Host ""
        }
        
        Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
        Write-Host "  📝 CONFIGURATION À UTILISER" -ForegroundColor Cyan
        Write-Host "═══════════════════════════════════════════════════════════════`n" -ForegroundColor Cyan
        
        # Trouver le champ le plus probable
        $classifField = $fields | Where-Object { $_.Title -like "*classification*" } | Select-Object -First 1
        
        if (-not $classifField) {
            $classifField = $fields | Where-Object { $_.Title -like "*code*" } | Select-Object -First 1
        }
        
        if ($classifField) {
            Write-Host "Champ de classification détecté:" -ForegroundColor Yellow
            Write-Host "  ClassificationFieldName: $($classifField.InternalName)" -ForegroundColor Green
            Write-Host ""
            
            # Sauvegarder
            $configPath = ".\Config-FieldName.txt"
            "ClassificationFieldName=$($classifField.InternalName)" | Out-File -FilePath $configPath -Encoding UTF8
            Write-Host "💾 Configuration sauvegardée: $configPath" -ForegroundColor Green
        }
        else {
            Write-Host "⚠️ Aucun champ évident trouvé" -ForegroundColor Yellow
            Write-Host "Utilisez un des noms internes ci-dessus" -ForegroundColor Gray
        }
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

