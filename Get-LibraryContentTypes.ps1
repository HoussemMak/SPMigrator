# ============================================================================
# Get Library Content Types - Détecte les Content Types d'une bibliothèque
# ============================================================================
# Description: Liste les Content Types Document Set disponibles dans une bibliothèque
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
Write-Host "`n╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║      🔍 Content Types de la Bibliothèque                     ║" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════════════════════════════╝`n" -ForegroundColor Cyan

# Demander les paramètres si non fournis
if ([string]::IsNullOrWhiteSpace($SiteUrl)) {
    Write-Host "📌 URL du site SharePoint:" -ForegroundColor Cyan
    $SiteUrl = Read-Host "URL"
}

if ([string]::IsNullOrWhiteSpace($LibraryName)) {
    Write-Host "📌 Nom de la bibliothèque:" -ForegroundColor Cyan
    $LibraryName = Read-Host "Bibliothèque"
}

Write-Host ""
Write-Host "Connexion..." -ForegroundColor Gray

try {
    Connect-PnPOnline -Url $SiteUrl -Interactive -ClientId $ClientId -WarningAction SilentlyContinue -ErrorAction Stop
    Write-Host "✅ Connecté`n" -ForegroundColor Green
}
catch {
    Write-Host "❌ Erreur de connexion" -ForegroundColor Red
    exit 1
}

try {
    Write-Host "Récupération des Content Types de '$LibraryName'..." -ForegroundColor Gray
    # Verifie l'existence de la bibliotheque : -ErrorAction Stop leve si absente.
    Get-PnPList -Identity $LibraryName -ErrorAction Stop | Out-Null
    $contentTypes = Get-PnPContentType -List $LibraryName -ErrorAction Stop
    
    Write-Host "✅ $($contentTypes.Count) Content Type(s) trouvé(s)`n" -ForegroundColor Green
    
    Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Cyan
    Write-Host "  TOUS LES CONTENT TYPES" -ForegroundColor Cyan
    Write-Host "═══════════════════════════════════════════════════════════════`n" -ForegroundColor Cyan
    
    foreach ($ct in $contentTypes) {
        $isDocSet = $ct.Id.StringValue -like "0x0120D520*"
        
        if ($isDocSet) {
            Write-Host "📋 $($ct.Name)" -ForegroundColor Yellow
            Write-Host "   ID: $($ct.Id.StringValue)" -ForegroundColor Green
            Write-Host "   ⭐ TYPE: DOCUMENT SET" -ForegroundColor Yellow
        }
        else {
            Write-Host "📄 $($ct.Name)" -ForegroundColor White
            Write-Host "   ID: $($ct.Id.StringValue)" -ForegroundColor Gray
        }
        Write-Host ""
    }
    
    # Trouver les Document Sets
    $docSets = $contentTypes | Where-Object { $_.Id.StringValue -like "0x0120D520*" }
    
    if ($docSets.Count -gt 0) {
        Write-Host "═══════════════════════════════════════════════════════════════" -ForegroundColor Green
        Write-Host "  📋 DOCUMENT SETS DISPONIBLES" -ForegroundColor Green
        Write-Host "═══════════════════════════════════════════════════════════════`n" -ForegroundColor Green
        
        foreach ($ds in $docSets) {
            Write-Host "✅ $($ds.Name)" -ForegroundColor Yellow
            Write-Host "   Content Type ID: $($ds.Id.StringValue)" -ForegroundColor Green
            Write-Host ""
        }
        
        # Recommandation
        if ($docSets.Count -eq 1) {
            Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
            Write-Host "║          📝 UTILISEZ CE CONTENT TYPE ID                      ║" -ForegroundColor Cyan
            Write-Host "╚══════════════════════════════════════════════════════════════╝`n" -ForegroundColor Cyan
            
            Write-Host "Pour la bibliothèque '$LibraryName':" -ForegroundColor Yellow
            Write-Host "  ContentTypeId: $($docSets[0].Id.StringValue)" -ForegroundColor White
            Write-Host ""
            
            # Sauvegarder
            $configPath = ".\Config-ContentType-$LibraryName.txt"
            @"
# Content Type pour la bibliothèque '$LibraryName'
# Détecté le $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")

LibraryName=$LibraryName
ContentTypeName=$($docSets[0].Name)
ContentTypeId=$($docSets[0].Id.StringValue)
"@ | Out-File -FilePath $configPath -Encoding UTF8
            
            Write-Host "💾 Configuration sauvegardée: $configPath" -ForegroundColor Green
            Write-Host ""
        }
        else {
            Write-Host "⚠️ Plusieurs Document Sets trouvés" -ForegroundColor Yellow
            Write-Host "Choisissez celui qui correspond à votre besoin`n" -ForegroundColor Gray
        }
    }
    else {
        Write-Host "⚠️ Aucun Document Set trouvé dans cette bibliothèque" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Actions:" -ForegroundColor Yellow
        Write-Host "  • Activez les Document Sets sur cette bibliothèque" -ForegroundColor Gray
        Write-Host "  • Ajoutez le type de contenu Document Set" -ForegroundColor Gray
    }
    
}
catch {
    Write-Host "❌ Erreur: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    Disconnect-PnPOnline -ErrorAction SilentlyContinue
}

Write-Host ""

