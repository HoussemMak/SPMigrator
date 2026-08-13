#Requires -Version 7.4
<#
.SYNOPSIS
    Vérifie le moteur contre un vrai tenant SANS rien y écrire.

.DESCRIPTION
    Le barreau manquant entre « les tests hors ligne passent » et « la migration
    a fonctionné ». Les 190 tests unitaires prouvent que le code est cohérent ;
    ils ne prouvent pas que SharePoint accepte ce qu'il envoie. Ce script établit
    la seconde moitié, en lecture seule.

    Sept contrôles, du moins cher au plus engageant :

      1. Prérequis      — PowerShell, PnP, module
      2. Connexions     — source et destination, jetons valides
      3. Chemins        — les URL réelles se décodent-elles correctement ?
      4. Énumération    — la source rend-elle des éléments ? (le défaut n°1
                          était une énumération vide qui ne levait aucune erreur)
      5. Schéma         — les bibliothèques et colonnes existent-elles à
                          destination, et le versionnage y est-il actif ?
      6. Pré-vol        — validation en ligne complète
      7. Simulation     — Invoke-SPMigration -WhatIf, aucune écriture

    AUCUNE ÉCRITURE, sauf si -ProbeCopy est demandé : ce contrôle copie alors UN
    fichier dans un dossier sonde qu'il supprime ensuite. C'est le seul moyen de
    savoir si l'API de travaux de copie est autorisée sur votre tenant — question
    qui décide de tout le reste, et qui coûte trente secondes.

.PARAMETER ProbeCopy
    Ajoute le contrôle 8 : copie réelle d'un fichier vers un dossier sonde
    temporaire, puis suppression. Seul contrôle qui écrit.

.EXAMPLE
    ./Tests/Integration/Test-EngineReadiness.ps1 `
        -SourceUrl 'https://contoso.sharepoint.com/sites/A/Documents partages' `
        -TargetUrl 'https://contoso.sharepoint.com/sites/B/Archives'

.EXAMPLE
    # Avec la sonde de copie — recommandé avant toute migration réelle
    ./Tests/Integration/Test-EngineReadiness.ps1 -SourceUrl $src -TargetUrl $dst -ProbeCopy
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourceUrl,
    [Parameter(Mandatory)][string]$TargetUrl,
    [string]$ClientId = $env:SPM_CLIENT_ID,
    [string]$Tenant = $env:SPM_TENANT,
    [string]$Thumbprint = $env:SPM_CERT_THUMBPRINT,
    [switch]$ProbeCopy,
    [string]$ReportPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
Import-Module (Join-Path $repoRoot 'SPMigrator/SPMigrator.psd1') -Force
Set-SPMConfiguration -ConsoleOutput $false

# Les briques de chemin et d'énumération sont internes au module : on les
# appelle dans sa portée, comme le font les tests unitaires.
$mod = Get-Module SPMigrator

$controles = [System.Collections.Generic.List[object]]::new()

# La sonde n'a de sens que si la bibliothèque de destination existe. Créer un
# dossier sous un chemin qui n'appartient à aucune liste donne « Accès refusé »,
# qu'on lit alors comme un bridage de l'API de copie. Ce faux signal a coûté
# assez cher à ce projet pour qu'on l'empêche.
$script:DestinationPrete = $true

function Add-Result {
    param(
        [string]$Etape, [string]$Nom,
        [ValidateSet('OK', 'ECHEC', 'AVERTISSEMENT', 'IGNORE')][string]$Etat,
        [string]$Detail
    )
    $controles.Add([pscustomobject]@{ Etape = $Etape; Controle = $Nom; Etat = $Etat; Detail = $Detail })

    $couleur = switch ($Etat) {
        'OK' { 'Green' } 'ECHEC' { 'Red' } 'AVERTISSEMENT' { 'Yellow' } default { 'DarkGray' }
    }
    Write-Host ("  {0,-3} {1,-42} " -f $Etape, $Nom) -NoNewline
    Write-Host ("{0,-14}" -f $Etat) -ForegroundColor $couleur -NoNewline
    Write-Host " $Detail" -ForegroundColor DarkGray
}

Write-Host ''
Write-Host ' APTITUDE DU MOTEUR — lecture seule' -ForegroundColor White
Write-Host ('-' * 78) -ForegroundColor DarkGray
Write-Host "  Source      : $SourceUrl" -ForegroundColor DarkGray
Write-Host "  Destination : $TargetUrl" -ForegroundColor DarkGray
if ($ProbeCopy) {
    Write-Host '  Sonde de copie ACTIVE : un fichier sera copie puis supprime.' -ForegroundColor Yellow
}
Write-Host ''

# --- 1. Prérequis -----------------------------------------------------------
try {
    $pre = Test-SPMPrerequisite
    $ok = $pre.PSObject.Properties['Ok'] -and $pre.Ok
    $etat = if ($ok) { 'OK' } else { 'ECHEC' }
    $detail = if ($ok) { 'environnement conforme' } else { 'voir Test-SPMPrerequisite' }
    Add-Result '1' 'Prerequis (PowerShell, PnP, module)' $etat $detail
}
catch {
    Add-Result '1' 'Prerequis' 'ECHEC' ($_.Exception.Message -split [char]10)[0]
}

# --- 2. Connexions ----------------------------------------------------------
$srcSite = $null; $dstSite = $null; $srcConn = $null; $dstConn = $null
try {
    $srcSite = & $mod { param($u) Get-SPMSiteUrlFromResourceUrl -Url $u } $SourceUrl
    $dstSite = & $mod { param($u) Get-SPMSiteUrlFromResourceUrl -Url $u } $TargetUrl

    $splat = @{ ClientId = $ClientId }
    if ($Thumbprint) { $splat.Thumbprint = $Thumbprint; $splat.Tenant = $Tenant }
    else { $splat.Interactive = $true }

    $srcConn = Connect-SPMSite @splat -Url $srcSite
    $dstConn = Connect-SPMSite @splat -Url $dstSite
    Add-Result '2' 'Connexions source et destination' 'OK' 'jetons valides sur les deux sites'
}
catch {
    Add-Result '2' 'Connexions' 'ECHEC' ($_.Exception.Message -split [char]10)[0]
    Write-Host ''
    Write-Host '  Sans connexion, les controles suivants sont sans objet.' -ForegroundColor Red
    return
}

# --- 3. Décodage des chemins ------------------------------------------------
# Le défaut le plus coûteux du moteur était ici : [Uri]::AbsolutePath rend du
# percent-encodé, que PnP accepte sans erreur en retournant zéro élément.
$srcPath = $null
try {
    $srcPath = & $mod { param($u) Get-SPMServerRelativePath -Url $u } $SourceUrl
    $dstPath = & $mod { param($u) Get-SPMServerRelativePath -Url $u } $TargetUrl

    if ($srcPath -match '%' -or $dstPath -match '%') {
        Add-Result '3' 'Chemins decodes' 'ECHEC' "encodage residuel : $srcPath"
    }
    else {
        $accent = if ($srcPath -match '[^\x00-\x7F]| ') { ' (avec espace ou accent)' } else { '' }
        Add-Result '3' 'Chemins decodes' 'OK' "$srcPath$accent"
    }
}
catch {
    Add-Result '3' 'Chemins decodes' 'ECHEC' ($_.Exception.Message -split [char]10)[0]
}

# --- 4. Énumération de la source -------------------------------------------
$items = @()
try {
    $items = @(& $mod { param($p, $c)
            Clear-SPMEnumerationFailure
            Get-SPMFolderInventory -FolderUrl $p -Connection $c
        } $srcPath $srcConn)
    $echecs = @(& $mod { Get-SPMEnumerationFailure })

    if ($echecs.Count) {
        Add-Result '4' 'Enumeration de la source' 'ECHEC' `
            "$($echecs.Count) dossier(s) illisible(s) — leur contenu ne serait PAS migre"
    }
    elseif (-not $items.Count) {
        Add-Result '4' 'Enumeration de la source' 'ECHEC' `
            'zero element : l URL ne designe pas ce que vous croyez, ou l acces manque'
    }
    else {
        $fichiers = @($items | Where-Object { -not $_.IsFolder }).Count
        $dossiers = $items.Count - $fichiers
        Add-Result '4' 'Enumeration de la source' 'OK' "$fichiers fichier(s), $dossiers dossier(s)"
    }
}
catch {
    Add-Result '4' 'Enumeration de la source' 'ECHEC' ($_.Exception.Message -split [char]10)[0]
}

# --- 5. Schéma de destination ----------------------------------------------
try {
    $libTitle = & $mod { param($p, $c) Get-SPMListTitleForPath -ServerRelativeUrl $p -Connection $c } $dstPath $dstConn

    if (-not $libTitle) {
        # Ne pas se contenter de « introuvable » : dire ce qui EXISTE permet de
        # distinguer une bibliotheque absente d'une resolution defaillante.
        $presentes = @(Invoke-SPMWithRetry -Operation 'lists/diag' -PassThruErrors -ScriptBlock {
                Get-PnPList -Connection $dstConn -ErrorAction Stop
            } | Where-Object { $_.BaseTemplate -eq 101 -and -not $_.Hidden } |
                ForEach-Object { $_.Title })

        $detail = if ($presentes.Count) {
            "chemin cherche : $dstPath — bibliotheques presentes : $($presentes -join ', ')"
        }
        else { "chemin cherche : $dstPath — aucune bibliotheque lisible a destination" }

        Add-Result '5' 'Bibliotheque de destination' 'ECHEC' $detail
        $script:DestinationPrete = $false
    }
    else {
        $lib = Invoke-SPMWithRetry -Operation 'list/dst' -ScriptBlock {
            Get-PnPList -Identity $libTitle -Connection $dstConn -ErrorAction Stop
        }
        if (-not $lib.EnableVersioning) {
            Add-Result '5' 'Versionnage a destination' 'ECHEC' `
                "« $libTitle » sans versionnage : l historique copie n aura nulle part ou s ecrire"
        }
        else {
            Add-Result '5' 'Bibliotheque et versionnage' 'OK' `
                "« $libTitle », versionnage actif ($($lib.MajorVersionLimit) versions)"
        }
    }
}
catch {
    Add-Result '5' 'Schema de destination' 'ECHEC' ($_.Exception.Message -split [char]10)[0]
}

# --- 6. Pré-vol -------------------------------------------------------------
$plan = $null
try {
    $auth = @{ mode = 'interactive'; clientId = $ClientId }
    if ($Thumbprint) { $auth = @{ mode = 'certificate'; clientId = $ClientId; tenant = $Tenant; thumbprint = $Thumbprint } }

    $plan = New-SPMigrationPlan -InputObject @{
        name = 'aptitude'
        source = @{ type = 'sharepoint'; url = $SourceUrl }
        destination = @{ url = $TargetUrl }
        auth = $auth
    }

    $prevol = Test-SPMigrationPlan -Plan $plan -Online
    $erreurs = @($prevol.Findings | Where-Object Severity -eq 'Error')

    if ($prevol.Ok) {
        Add-Result '6' 'Pre-vol en ligne' 'OK' "$($prevol.Statistics.ItemsInspected) element(s) inspecte(s), 0 erreur"
    }
    else {
        Add-Result '6' 'Pre-vol en ligne' 'AVERTISSEMENT' `
            "$($erreurs.Count) erreur(s) — a lire, elles peuvent etre legitimes"
    }
}
catch {
    Add-Result '6' 'Pre-vol en ligne' 'ECHEC' ($_.Exception.Message -split [char]10)[0]
}

# --- 7. Simulation ----------------------------------------------------------
try {
    if (-not $plan) { throw 'plan non construit' }
    $sim = Invoke-SPMigration -Plan $plan -SkipPreflight -WhatIf
    Add-Result '7' 'Simulation (aucune ecriture)' 'OK' "$($sim.Simulated) unite(s) simulee(s)"
}
catch {
    Add-Result '7' 'Simulation' 'ECHEC' ($_.Exception.Message -split [char]10)[0]
}

# --- 8. Sonde de copie (SEUL contrôle qui écrit) ----------------------------
if (-not $ProbeCopy) {
    Add-Result '8' 'Sonde de copie serveur' 'IGNORE' 'relancez avec -ProbeCopy pour trancher'
}
elseif (-not $script:DestinationPrete) {
    Add-Result '8' 'Sonde de copie serveur' 'IGNORE' `
        'destination absente : la sonde ne prouverait rien sur l API de copie'
}
else {
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $sondeNom = "_sonde_$stamp"
    $sondeServeur = "$dstPath/$sondeNom"
    # Le plus petit fichier NON VIDE : un fichier de zéro octet n'éprouve rien,
    # et les dossiers système — dont les pages de formulaire, que le service
    # refuse de copier — sont déjà écartés par l'énumération.
    $candidats = @($items | Where-Object { -not $_.IsFolder -and $_.SizeBytes -gt 0 })
    if (-not $candidats.Count) { $candidats = @($items | Where-Object { -not $_.IsFolder }) }
    $cobaye = $candidats | Sort-Object SizeBytes | Select-Object -First 1

    if (-not $cobaye) {
        Add-Result '8' 'Sonde de copie serveur' 'IGNORE' 'aucun fichier a la source'
    }
    else {
        # Trois opérations distinctes, trois verdicts distincts. Les confondre
        # faisait lire « Accès refusé » comme un bridage de l'API de copie,
        # alors que le refus pouvait porter sur la création du dossier — un
        # diagnostic radicalement différent.
        $sondeSiteRel = $null
        $dossierCree = $false

        try {
            $sondeSiteRel = & $mod { param($p, $c)
                Get-SPMSiteRelativePath -ServerRelativeUrl $p -Connection $c
            } $sondeServeur $dstConn

            Invoke-SPMWithRetry -Operation 'Resolve-PnPFolder/sonde' -MaxRetries 0 -ScriptBlock {
                Resolve-PnPFolder -SiteRelativePath $sondeSiteRel -Connection $dstConn -ErrorAction Stop
            } | Out-Null

            $dossierCree = $true
            Add-Result '8a' 'Creation du dossier sonde' 'OK' $sondeSiteRel
        }
        catch {
            $msg = ($_.Exception.Message -split [char]10)[0]
            Add-Result '8a' 'Creation du dossier sonde' 'ECHEC' "$msg  (chemin : $sondeSiteRel)"
        }

        if ($dossierCree) {
            try {
                Invoke-SPMWithRetry -Operation 'Copy-PnPFile/sonde' -MaxRetries 0 -ScriptBlock {
                    Copy-PnPFile -SourceUrl $cobaye.ServerRelativeUrl -TargetUrl $sondeServeur `
                        -Force -Connection $srcConn -ErrorAction Stop
                } | Out-Null

                Add-Result '8b' 'Copie serveur-a-serveur' 'OK' `
                    "API autorisee sur « $($cobaye.Name) » — versions recuperables"
            }
            catch {
                $msg = ($_.Exception.Message -split [char]10)[0]
                $verdict = if ($msg -match 'Unauthorized|Access denied|Acces refuse|Accès refusé|403') {
                    "REFUSEE par le tenant sur « $($cobaye.Name) » — versions non recuperables"
                }
                else { "echec sur « $($cobaye.Name) » : $msg" }
                Add-Result '8b' 'Copie serveur-a-serveur' 'ECHEC' $verdict
            }
        }
        else {
            Add-Result '8b' 'Copie serveur-a-serveur' 'IGNORE' 'sans dossier cible, la copie ne prouve rien'
        }

        # Nettoyage. Split-Path travaille en séparateurs Windows : sur un chemin
        # SharePoint il produisait un parent faux, et le dossier sonde restait.
        # On découpe sur la barre oblique, seul séparateur qui a cours ici.
        if (-not $dossierCree) {
            Add-Result '8c' 'Suppression du dossier sonde' 'IGNORE' 'rien n a ete cree'
        }
        else {
            try {
                $parent = ''
                if ($sondeSiteRel.Contains('/')) {
                    $parent = $sondeSiteRel.Substring(0, $sondeSiteRel.LastIndexOf('/'))
                }
                Invoke-SPMWithRetry -Operation 'Remove-PnPFolder/sonde' -MaxRetries 0 -ScriptBlock {
                    Remove-PnPFolder -Name $sondeNom -Folder $parent -Force `
                        -Connection $dstConn -ErrorAction Stop
                } | Out-Null
                Add-Result '8c' 'Suppression du dossier sonde' 'OK' 'destination laissee intacte'
            }
            catch {
                Add-Result '8c' 'Suppression du dossier sonde' 'AVERTISSEMENT' `
                    "a supprimer a la main : $sondeServeur — $(($_.Exception.Message -split [char]10)[0])"
            }
        }
    }
}

# --- Verdict ----------------------------------------------------------------
Write-Host ''
Write-Host ('=' * 78) -ForegroundColor Cyan
$echecs = @($controles | Where-Object Etat -eq 'ECHEC')
$avert = @($controles | Where-Object Etat -eq 'AVERTISSEMENT')

if (-not $echecs.Count) {
    Write-Host ' APTE — le moteur peut etre eprouve sur un bac a sable.' -ForegroundColor Green
    if ($avert.Count) {
        Write-Host " $($avert.Count) avertissement(s) a lire avant d aller plus loin." -ForegroundColor Yellow
    }
    if (-not $ProbeCopy) {
        Write-Host ' La sonde de copie n a pas ete lancee : la question des versions reste ouverte.' -ForegroundColor Yellow
    }
}
else {
    Write-Host " NON APTE — $($echecs.Count) controle(s) en echec." -ForegroundColor Red
    Write-Host ' Corrigez-les avant d ecrire quoi que ce soit sur un site reel.' -ForegroundColor Red
}
Write-Host ('=' * 78) -ForegroundColor Cyan
Write-Host ''

if ($ReportPath) {
    $controles | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $ReportPath -Encoding utf8
    Write-Host "  Rapport : $ReportPath" -ForegroundColor Gray
    Write-Host ''
}

return [pscustomobject]@{
    Ok = ($echecs.Count -eq 0)
    Checks = $controles.ToArray()
    Failures = $echecs.Count
    Warnings = $avert.Count
    CopyProbed = [bool]$ProbeCopy
}
