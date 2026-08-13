#Requires -Version 7.4
<#
.SYNOPSIS
    Menu interactif du moteur SPMigrator.

.DESCRIPTION
    Point d'entrée unique. Chaque entrée du menu appelle une fonction publique
    du module — le menu n'implémente aucune logique de migration, il ne fait
    que rassembler les paramètres et afficher les résultats. Toute correction
    du moteur profite donc au menu sans qu'il ait à changer.

    Trois principes de sûreté :

      * LA SIMULATION D'ABORD. La migration réelle et la simulation sont deux
        entrées distinctes, et la simulation précède la réelle dans la liste.
        On ne déclenche pas un transfert en se trompant d'une touche.

      * AUCUNE ACTION SANS PLAN VALIDÉ. Les entrées d'exécution refusent de
        s'exécuter tant qu'un plan n'est pas chargé, et signalent s'il n'a pas
        encore passé le pré-vol.

      * AUCUNE ERREUR N'INTERROMPT LA SESSION. Une action qui échoue affiche
        sa cause et rend la main au menu, l'état conservé.

.PARAMETER PlanPath
    Plan à charger au démarrage, pour éviter de le ressaisir.

.PARAMETER CsvPath
    Lot CSV à charger au démarrage (voir examples/example-migration-batch.csv).

.EXAMPLE
    ./Start-SPMigrator.ps1

.EXAMPLE
    ./Start-SPMigrator.ps1 -PlanPath ./examples/plan-sharepoint-to-sharepoint.json

.EXAMPLE
    ./Start-SPMigrator.ps1 -CsvPath ./examples/example-migration-batch.csv
#>
[CmdletBinding()]
param(
    [string]$PlanPath,
    [string]$CsvPath,
    [string]$ClientId = $env:SPM_CLIENT_ID,
    [string]$Tenant = $env:SPM_TENANT,
    [string]$Thumbprint = $env:SPM_CERT_THUMBPRINT
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'SPMigrator/SPMigrator.psd1') -Force

# Certaines briques du moteur sont internes — énumération des bibliothèques,
# segment d'URL. On les appelle dans la portée du module plutôt que de les
# réimplémenter ici : une seule définition, un seul endroit à corriger.
$script:Mod = Get-Module SPMigrator

# ---------------------------------------------------------------------------
# Les identifiants reçus en paramètre doivent atteindre le plan.
#
# `New-SPMigrationPlan` résout ${SPM_CLIENT_ID} exclusivement depuis
# l'environnement, et lève sinon. Accepter -ClientId, l'afficher « defini » en
# en-tête, puis laisser le chargement du plan échouer sur une variable absente
# était le plus sûr moyen de bloquer l'opérateur dès la première touche.
# ---------------------------------------------------------------------------
if ($ClientId) { $env:SPM_CLIENT_ID = $ClientId }
if ($Tenant) { $env:SPM_TENANT = $Tenant }
if ($Thumbprint) { $env:SPM_CERT_THUMBPRINT = $Thumbprint }

# ---------------------------------------------------------------------------
# Une session sans trace sur disque n'est pas exploitable après un incident :
# Clear-Host efface l'écran à chaque retour au menu. Le journal est donc ouvert
# avant toute action, et son chemin rappelé en en-tête.
# ---------------------------------------------------------------------------
$script:LogDir = Join-Path $PSScriptRoot 'Logs'
New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null
$script:SessionStamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$script:SessionLog = Join-Path $script:LogDir "session_$($script:SessionStamp).log"
Set-SPMConfiguration -LogPath $script:SessionLog `
    -JsonLogPath (Join-Path $script:LogDir "session_$($script:SessionStamp).ndjson") `
    -ConsoleOutput $false

# ============================================================================
# État de la session
# ============================================================================
$script:Plan = $null
$script:PlanOrigin = $null
$script:PlanChecked = $false
$script:StatePath = $null
$script:Batch = @()
$script:BatchOrigin = $null

$script:Palette = @{
    Titre = 'Cyan'; Ok = 'Green'; Attention = 'Yellow'; Erreur = 'Red'; Discret = 'DarkGray'
}

# ============================================================================
# Affichage
# ============================================================================
function Write-Rule {
    param([string]$Color = $script:Palette.Discret)
    Write-Host ('─' * 74) -ForegroundColor $Color
}

function Write-Title {
    param([Parameter(Mandatory)][string]$Text)
    Write-Host ''
    Write-Rule $script:Palette.Titre
    Write-Host " $Text" -ForegroundColor $script:Palette.Titre
    Write-Rule $script:Palette.Titre
}

function Write-Field {
    param([string]$Label, [string]$Value, [string]$Color = 'Gray')
    Write-Host ("  {0,-22} " -f $Label) -NoNewline -ForegroundColor $script:Palette.Discret
    Write-Host $Value -ForegroundColor $Color
}

# ============================================================================
# Saisie
# ============================================================================
function Read-Text {
    <#
        Demande une valeur, en proposant un defaut. Une entree vide retient le
        defaut ; c est ce qui rend le menu utilisable sans tout ressaisir.
    #>
    param([Parameter(Mandatory)][string]$Prompt, [string]$Default)

    $suffix = if ($Default) { " [$Default]" } else { '' }
    $answer = Read-Host "  $Prompt$suffix"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
    return $answer.Trim()
}

function Read-Flag {
    param([Parameter(Mandatory)][string]$Prompt, [bool]$Default = $false)

    $hint = if ($Default) { 'O/n' } else { 'o/N' }
    $answer = Read-Host "  $Prompt [$hint]"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
    return $answer.Trim().ToLowerInvariant() -in @('o', 'oui', 'y', 'yes', '1', 'v', 'vrai')
}

function ConvertTo-Flag {
    <#
        Les colonnes booleennes d un CSV arrivent en texte, et personne ne
        saisit la meme chose : true, TRUE, oui, 1, vrai. On accepte tout ce
        qui est sans ambiguite, et on refuse le reste plutot que de deviner.
    #>
    param([string]$Value, [bool]$Default = $false)

    if ([string]::IsNullOrWhiteSpace($Value)) { return $Default }
    switch ($Value.Trim().ToLowerInvariant()) {
        { $_ -in @('true', 'vrai', 'oui', 'o', 'yes', 'y', '1') } { return $true }
        { $_ -in @('false', 'faux', 'non', 'n', 'no', '0') } { return $false }
        default { throw "Valeur booleenne non reconnue : « $Value » (attendu true/false)" }
    }
}

function Invoke-Safely {
    <#
        Une action qui echoue ne doit pas faire tomber la session : l operateur
        perdrait le plan charge et devrait tout recommencer.
    #>
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][scriptblock]$Action)

    try {
        & $Action
    }
    catch {
        Write-Host ''
        Write-Host "  ECHEC — $Name" -ForegroundColor $script:Palette.Erreur
        Write-Host "  $($_.Exception.Message)" -ForegroundColor $script:Palette.Erreur
        if ($_.ScriptStackTrace) {
            Write-Verbose $_.ScriptStackTrace
        }
    }
}

function Test-PlanLoaded {
    <#
        Refuser en renvoyant l operateur vers une autre entree, c est le laisser
        dans une impasse. On propose donc de charger le plan sur-le-champ.
    #>
    if ($script:Plan) { return $true }

    Write-Host ''
    Write-Host '  Cette action exige un plan, et aucun n est charge.' -ForegroundColor $script:Palette.Attention
    Write-Host '  Un plan decrit UNE source et UNE destination : sans lui, le moteur' -ForegroundColor $script:Palette.Discret
    Write-Host '  ne sait ni quoi transferer, ni vers ou.' -ForegroundColor $script:Palette.Discret
    Write-Host ''

    if (-not (Read-Flag -Prompt 'Charger un plan maintenant' -Default $true)) { return $false }

    Invoke-Safely 'Chargement du plan' { Invoke-LoadPlan }
    return [bool]$script:Plan
}

# ============================================================================
# Conversion CSV -> plans
# ============================================================================
function ConvertTo-PlanHashtable {
    <#
        Traduit une ligne de lot en plan. La validation n est PAS refaite ici :
        l objet est remis a New-SPMigrationPlan, qui est la seule autorite sur
        ce qu est un plan valide.
    #>
    param(
        [Parameter(Mandatory)][pscustomobject]$Row,
        [string]$AuthMode = 'interactive'
    )

    $type = if ($Row.SourceType) { "$($Row.SourceType)".Trim().ToLowerInvariant() } else { 'sharepoint' }

    $source = if ($type -eq 'fileshare') {
        @{ type = 'fileshare'; path = $Row.Source }
    }
    else {
        @{ type = 'sharepoint'; url = $Row.Source }
    }

    $auth = @{ mode = $AuthMode; clientId = $ClientId }
    if ($AuthMode -eq 'certificate') {
        $auth.tenant = $Tenant
        $auth.thumbprint = $Thumbprint
    }

    $blocked = @()
    if ($Row.PSObject.Properties['BlockedExtensions'] -and $Row.BlockedExtensions) {
        $blocked = @($Row.BlockedExtensions -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }

    return @{
        version     = 1
        name        = $Row.Name
        source      = $source
        destination = @{ url = $Row.Destination }
        auth        = $auth
        options     = @{
            preserveVersions = ConvertTo-Flag $Row.PreserveVersions -Default $true
            incremental      = ConvertTo-Flag $Row.Incremental
            recurse          = ConvertTo-Flag $Row.Recurse -Default $true
            overwrite        = ConvertTo-Flag $Row.Overwrite
            async            = $true
        }
        validation  = @{
            blockedExtensions = $blocked
        }
    }
}

function Import-Batch {
    param([Parameter(Mandatory)][string]$Path, [string]$AuthMode = 'interactive')

    if (-not (Test-Path -LiteralPath $Path)) { throw "Lot CSV introuvable : $Path" }

    $rows = @(Import-Csv -LiteralPath $Path -Encoding utf8)
    if (-not $rows.Count) { throw "Le lot « $Path » ne contient aucune ligne." }

    $requis = 'Name', 'Source', 'Destination'
    $colonnes = @($rows[0].PSObject.Properties.Name)
    $manquantes = @($requis | Where-Object { $_ -notin $colonnes })
    if ($manquantes.Count) {
        throw "Colonnes obligatoires absentes du CSV : $($manquantes -join ', ')"
    }

    $resultat = foreach ($row in $rows) {
        $actif = if ($row.PSObject.Properties['Enabled']) { ConvertTo-Flag $row.Enabled -Default $true } else { $true }

        $entree = [pscustomobject]@{
            Nom     = $row.Name
            Actif   = $actif
            Plan    = $null
            Erreur  = $null
            Prevol  = $null
        }

        if (-not $actif) { $entree; continue }

        try {
            $entree.Plan = New-SPMigrationPlan -InputObject (ConvertTo-PlanHashtable -Row $row -AuthMode $AuthMode)
        }
        catch {
            $entree.Erreur = ($_.Exception.Message -split [char]10)[0]
        }
        $entree
    }

    return @($resultat)
}

# ============================================================================
# Actions
# ============================================================================
function Invoke-CheckPrerequisites {
    Write-Title 'Prerequis'
    $r = Test-SPMPrerequisite
    $r | Format-List | Out-String -Width 100 | Write-Host
    if ($r.PSObject.Properties['Ok'] -and $r.Ok) {
        Write-Host '  Tout est en place.' -ForegroundColor $script:Palette.Ok
    }
    else {
        Write-Host '  Des prerequis manquent — voir ci-dessus.' -ForegroundColor $script:Palette.Attention
    }
}

function Invoke-LoadPlan {
    Write-Title 'Charger un plan'
    # Défaut sur le plan en mode INTERACTIF : celui en mode certificate exige
    # trois variables d'environnement, et échoue donc au premier essai sur un
    # poste qui n'en a qu'une.
    $chemin = Read-Text -Prompt 'Chemin du plan (.json/.yaml)' -Default (
        $script:PlanOrigin ?? (Join-Path $PSScriptRoot 'examples/plan-fileshare-to-sharepoint.json')
    )
    if (-not $chemin) { return }

    $script:Plan = New-SPMigrationPlan -Path $chemin
    $script:PlanOrigin = $chemin
    $script:PlanChecked = $false
    $script:StatePath = $null

    Write-Host ''
    Write-Host "  Plan « $($script:Plan.Name) » charge." -ForegroundColor $script:Palette.Ok
    Write-Field 'Source' "$($script:Plan.Source.Type) — $($script:Plan.Source.Url ?? $script:Plan.Source.Path)"
    Write-Field 'Destination' $script:Plan.Destination.Url
    Write-Field 'Authentification' $script:Plan.Auth.Mode
    Write-Host '  Le pre-vol n a pas encore ete passe (entree 4).' -ForegroundColor $script:Palette.Attention
}

function Invoke-LoadBatch {
    Write-Title 'Charger un lot CSV'
    $chemin = Read-Text -Prompt 'Chemin du CSV' -Default (
        $script:BatchOrigin ?? (Join-Path $PSScriptRoot 'examples/example-migration-batch.csv')
    )
    if (-not $chemin) { return }

    $mode = Read-Text -Prompt 'Mode d authentification (interactive/certificate)' -Default 'interactive'
    $script:Batch = Import-Batch -Path $chemin -AuthMode $mode
    $script:BatchOrigin = $chemin

    Write-Host ''
    $script:Batch | Select-Object Nom, Actif, @{
        Name = 'Etat'; Expression = {
            if (-not $_.Actif) { 'desactivee' } elseif ($_.Erreur) { "INVALIDE : $($_.Erreur)" } else { 'plan valide' }
        }
    } | Format-Table -AutoSize | Out-String -Width 110 | Write-Host

    $valides = @($script:Batch | Where-Object { $_.Actif -and -not $_.Erreur })
    $invalides = @($script:Batch | Where-Object { $_.Actif -and $_.Erreur })
    Write-Host "  $($valides.Count) plan(s) valide(s), $($invalides.Count) invalide(s), $(@($script:Batch | Where-Object { -not $_.Actif }).Count) desactivee(s)." `
        -ForegroundColor $(if ($invalides.Count) { $script:Palette.Attention } else { $script:Palette.Ok })

    if ($valides.Count -eq 1) {
        $script:Plan = $valides[0].Plan
        $script:PlanOrigin = "$chemin (ligne « $($valides[0].Nom) »)"
        $script:PlanChecked = $false
        Write-Host "  Plan unique : « $($script:Plan.Name) » devient le plan courant." -ForegroundColor $script:Palette.Ok
    }
}

function Invoke-ValidatePlan {
    if (-not (Test-PlanLoaded)) { return }
    Write-Title "Pre-vol — $($script:Plan.Name)"

    $enLigne = Read-Flag -Prompt 'Verifier aussi le contenu reel (necessite une connexion)' -Default $true
    $max = 0
    if ($enLigne) {
        $saisie = Read-Text -Prompt 'Nombre d elements a inspecter (0 = tous)' -Default '0'
        $max = [int]$saisie
    }

    $r = if ($enLigne) {
        Test-SPMigrationPlan -Plan $script:Plan -Online -MaxItems $max
    }
    else {
        Test-SPMigrationPlan -Plan $script:Plan
    }

    Write-Host ''
    $r | Format-List | Out-String -Width 110 | Write-Host

    $script:PlanChecked = [bool]($r.PSObject.Properties['Ok'] -and $r.Ok)
    if ($script:PlanChecked) {
        Write-Host '  Pre-vol passe.' -ForegroundColor $script:Palette.Ok
    }
    else {
        Write-Host '  Pre-vol en echec — corrigez avant de migrer.' -ForegroundColor $script:Palette.Erreur
    }
}

function Invoke-Inventory {
    Write-Title 'Inventaire d un site'
    $url = Read-Text -Prompt 'URL du site'
    if (-not $url) { return }

    $lib = Read-Text -Prompt 'Bibliotheque (vide = toutes)'
    $sortie = Read-Text -Prompt 'Fichier de sortie (vide = affichage seul)'

    $splat = @{ SiteUrl = $url }
    if ($lib) { $splat.LibraryName = $lib }
    if ($sortie) { $splat.OutputPath = $sortie }
    if ($ClientId) { $splat.ClientId = $ClientId }

    $r = New-SPSiteInventory @splat
    Write-Host ''
    $r | Format-List | Out-String -Width 110 | Write-Host
}

function Invoke-CopyStructure {
    Write-Title 'Copier le schema (colonnes, types de contenu, listes)'
    Write-Host '  Le schema doit exister AVANT le contenu : sans colonnes, la' -ForegroundColor $script:Palette.Discret
    Write-Host '  metadonnee n a nulle part ou atterrir.' -ForegroundColor $script:Palette.Discret
    Write-Host ''

    $src = Read-Text -Prompt 'Site source' -Default ($script:Plan ? $script:Plan.Source.Url : $null)
    if (-not $src) { return }
    $dst = Read-Text -Prompt 'Site destination'
    if (-not $dst) { return }

    Write-Host ''
    Write-Host '  Methode :' -ForegroundColor $script:Palette.Discret
    Write-Host '    Auto        modele PnP, repli bibliotheque par bibliotheque si refus'
    Write-Host '    PerLibrary  creation directe seulement (bibliotheques et colonnes)'
    Write-Host '    Template    modele PnP seul, echoue si le service refuse'
    Write-Host ''
    $methode = Read-Text -Prompt 'Methode' -Default 'Auto'

    if ($methode -eq 'PerLibrary') {
        # Pas de modele a extraire : la voie directe n'en a pas besoin.
        $splat = @{ SourceSiteUrl = $src; TargetSiteUrl = $dst }
        if ($ClientId) { $splat.ClientId = $ClientId }
        if (Read-Flag -Prompt 'Reprendre aussi l URL d origine des bibliotheques') {
            $splat.MatchUrl = $true
        }
        $r = Copy-SPSiteSchema @splat -Confirm:$false
        Write-Host ''
        $r | Format-List | Out-String -Width 110 | Write-Host
        return
    }

    $tpl = Read-Text -Prompt 'Fichier de modele (.xml)' -Default (
        Join-Path $script:LogDir 'modele-site.xml')

    $splat = @{ SourceSiteUrl = $src; TargetSiteUrl = $dst; TemplatePath = $tpl; Method = $methode }
    if ($ClientId) { $splat.ClientId = $ClientId }

    $r = Copy-SPSiteStructure @splat -Confirm:$false
    Write-Host ''
    $r | Format-List | Out-String -Width 110 | Write-Host
}

function Invoke-Migrate {
    param([switch]$Simulation, [switch]$Resume)

    if (-not (Test-PlanLoaded)) { return }

    $titre = if ($Simulation) { 'Migration — SIMULATION' }
    elseif ($Resume) { 'Migration — REPRISE' }
    else { 'Migration — EXECUTION REELLE' }
    Write-Title "$titre — $($script:Plan.Name)"

    if (-not $script:PlanChecked -and -not $Simulation) {
        Write-Host '  Ce plan n a pas passe le pre-vol (entree 4).' -ForegroundColor $script:Palette.Attention
        if (-not (Read-Flag -Prompt 'Continuer quand meme')) { return }
    }

    # Chemin d'état aligné sur celui du moteur : Logs/, et nom assaini. Un nom
    # de plan contenant une barre oblique ou un deux-points produisait sinon un
    # chemin invalide, découvert au moment de la première écriture.
    $defautEtat = $script:StatePath ?? (Join-Path $script:LogDir (
            "$($script:Plan.Name -replace '[^\w\-]', '_').state.ndjson"))
    $etat = Read-Text -Prompt 'Fichier d etat' -Default $defautEtat
    $script:StatePath = $etat

    $splat = @{ Plan = $script:Plan; StatePath = $etat }
    if ($Resume) { $splat.Resume = $true }
    if ($script:Plan.Options.incremental) { $splat.Incremental = $true }

    Write-Host ''
    Write-Field 'Source' ($script:Plan.Source.Url ?? $script:Plan.Source.Path)
    Write-Field 'Destination' $script:Plan.Destination.Url
    Write-Field 'Versions preservees' "$($script:Plan.Options.preserveVersions)"
    Write-Field 'Etat' $etat
    Write-Host ''

    if ($Simulation) {
        $r = Invoke-SPMigration @splat -WhatIf
    }
    else {
        Write-Host '  Ceci va transferer du contenu reel.' -ForegroundColor $script:Palette.Attention
        if (-not (Read-Flag -Prompt 'Confirmer')) {
            Write-Host '  Annule.' -ForegroundColor $script:Palette.Discret
            return
        }
        # La confirmation vient d'être posée en francais, en connaissance du
        # plan. Laisser Invoke-SPMigration (ConfirmImpact High) en reposer une
        # seconde en anglais n'ajoute aucune securite : ca apprend a valider
        # sans lire.
        $r = Invoke-SPMigration @splat -Confirm:$false
    }

    Write-Host ''
    if ($r) { $r | Format-List | Out-String -Width 110 | Write-Host }
}

function Invoke-MigrateSite {
    <#
        Migre TOUT un site : une bibliothèque après l'autre.

        Un plan décrit une source et une destination — il ne connaît pas la
        notion de site. Migrer un site entier revient donc à enchaîner un plan
        par bibliothèque, ce que personne ne devrait avoir à écrire à la main.

        Le TITRE d'une bibliothèque n'est pas son URL : « Admin » peut vivre à
        /Documents partages. La source se dérive donc de l'URL réelle, la
        destination du titre — puisque c'est ainsi que Copy-SPSiteSchema l'a créée.
    #>
    param([switch]$Simulation)

    Write-Title $(if ($Simulation) { 'Migrer un SITE entier — SIMULATION' } else { 'Migrer un SITE entier' })

    $srcSite = (Read-Text -Prompt 'Site source').TrimEnd('/')
    if (-not $srcSite) { return }
    $dstSite = (Read-Text -Prompt 'Site destination').TrimEnd('/')
    if (-not $dstSite) { return }

    $srcConn = Connect-SPMSite -Url $srcSite -ClientId $ClientId -Interactive
    $srcRoot = (Invoke-SPMWithRetry -Operation 'web/src' -ScriptBlock {
            Get-PnPWeb -Connection $srcConn
        }).ServerRelativeUrl.TrimEnd('/')

    $libs = @(& $script:Mod { param($c) Get-SPMSourceLibrary -Connection $c } $srcConn)
    if (-not $libs.Count) {
        Write-Host '  Aucune bibliotheque exploitable a la source.' -ForegroundColor $script:Palette.Attention
        return
    }

    $lots = foreach ($lib in $libs) {
        $segment = & $script:Mod { param($l, $r) Get-SPMLibraryUrlSegment -Library $l -WebRoot $r } $lib $srcRoot
        [pscustomobject]@{
            Bibliotheque = $lib.Title
            Elements = $lib.ItemCount
            Source = "$srcSite/$($segment ?? $lib.Title)"
            Destination = "$dstSite/$($lib.Title)"
        }
    }

    Write-Host ''
    $lots | Format-Table Bibliotheque, Elements, Source, Destination -AutoSize |
        Out-String -Width 160 | Write-Host

    if (-not $Simulation) {
        Write-Host '  Le schema doit exister a destination. Sans colonnes, la metadonnee' -ForegroundColor $script:Palette.Discret
        Write-Host '  n a nulle part ou atterrir.' -ForegroundColor $script:Palette.Discret
        if (Read-Flag -Prompt 'Poser le schema d abord (Copy-SPSiteSchema)' -Default $true) {
            $schemaSplat = @{ SourceSiteUrl = $srcSite; TargetSiteUrl = $dstSite }
            if ($ClientId) { $schemaSplat.ClientId = $ClientId }
            $s = Copy-SPSiteSchema @schemaSplat -Confirm:$false
            Write-Host "  Schema : $($s.Created) creee(s), $($s.FieldsAdded) colonne(s)." -ForegroundColor $script:Palette.Ok
        }

        Write-Host ''
        Write-Host "  $($lots.Count) bibliotheque(s) vont etre migrees REELLEMENT." -ForegroundColor $script:Palette.Attention
        if (-not (Read-Flag -Prompt 'Confirmer')) {
            Write-Host '  Annule.' -ForegroundColor $script:Palette.Discret
            return
        }
    }

    $bilan = foreach ($lot in $lots) {
        Write-Host ''
        Write-Host "  ── $($lot.Bibliotheque)" -ForegroundColor $script:Palette.Titre

        $ligne = [pscustomobject]@{
            Bibliotheque = $lot.Bibliotheque; Reussies = 0; Ignorees = 0
            Echecs = 0; Metadonnee = '-'; Etat = '-'
        }

        try {
            $p = New-SPMigrationPlan -InputObject @{
                name = ($lot.Bibliotheque -replace '[^\w\-]', '_')
                source = @{ type = 'sharepoint'; url = $lot.Source }
                destination = @{ url = $lot.Destination }
                auth = @{ mode = 'interactive'; clientId = $ClientId }
            }

            $etat = Join-Path $script:LogDir "$($p.Name).state.ndjson"
            $r = if ($Simulation) {
                Invoke-SPMigration -Plan $p -StatePath $etat -SkipPreflight -WhatIf
            }
            else {
                Invoke-SPMigration -Plan $p -StatePath $etat -SkipPreflight -Confirm:$false
            }

            $ligne.Reussies = $r.Succeeded
            $ligne.Ignorees = $r.Skipped
            $ligne.Echecs = $r.Failed
            $ligne.Metadonnee = "$($r.MetadataApplied) ok / $($r.MetadataFailed) en reserve"
            $ligne.Etat = if ($r.Failed) { 'ECHECS' } elseif ($Simulation) { 'simule' } else { 'OK' }
        }
        catch {
            $ligne.Etat = "ECHEC : $(($_.Exception.Message -split [char]10)[0])"
            Write-Host "    $($ligne.Etat)" -ForegroundColor $script:Palette.Erreur
        }

        $ligne
    }

    Write-Host ''
    Write-Rule $script:Palette.Titre
    $bilan | Format-Table -AutoSize | Out-String -Width 130 | Write-Host

    $totalEchecs = ($bilan | Measure-Object Echecs -Sum).Sum
    $meta = @($bilan | Where-Object { $_.Metadonnee -notmatch '/ 0 en reserve' -and $_.Metadonnee -ne '-' })

    if ($totalEchecs) {
        Write-Host "  $totalEchecs unite(s) en echec — relancez, les elements deja presents seront ignores." `
            -ForegroundColor $script:Palette.Erreur
    }
    if ($meta.Count) {
        Write-Host '  Des champs de metadonnee n ont pas ete appliques : voir le journal de session.' `
            -ForegroundColor $script:Palette.Attention
    }
    Write-Host "  Journal : $($script:SessionLog)" -ForegroundColor $script:Palette.Discret
}

function Invoke-CopyPermissions {
    Write-Title 'Rejouer les permissions uniques'
    Write-Host '  Les travaux de copie ne transportent pas les permissions :' -ForegroundColor $script:Palette.Discret
    Write-Host '  c est une etape distincte, a lancer apres le contenu.' -ForegroundColor $script:Palette.Discret
    Write-Host ''

    $srcSite = Read-Text -Prompt 'Site source'
    if (-not $srcSite) { return }
    $dstSite = Read-Text -Prompt 'Site destination'
    $srcList = Read-Text -Prompt 'Bibliotheque source'
    $dstList = Read-Text -Prompt 'Bibliotheque destination' -Default $srcList
    # AUCUN défaut ici, volontairement. Proposer examples/example-identity-map.csv
    # revenait à charger une table de correspondances FICTIVES dans un rejeu de
    # permissions réel d'une simple pression sur Entrée.
    $carte = Read-Text -Prompt 'Carte d identites CSV (vide = aucune)'

    if ($carte -and ((Resolve-Path -LiteralPath $carte -ErrorAction SilentlyContinue)?.Path -like "*$([IO.Path]::DirectorySeparatorChar)examples$([IO.Path]::DirectorySeparatorChar)*")) {
        Write-Host ''
        Write-Host '  Refus : ce fichier vient de examples/. Il contient des correspondances' -ForegroundColor $script:Palette.Erreur
        Write-Host '  de demonstration, pas vos identites. Copiez-le et adaptez-le d abord.' -ForegroundColor $script:Palette.Erreur
        return
    }

    $splat = @{
        SourceSiteUrl = $srcSite; TargetSiteUrl = $dstSite
        SourceList = $srcList; TargetList = $dstList
    }
    if ($carte) { $splat.IdentityMapPath = $carte }
    if ($ClientId) { $splat.ClientId = $ClientId }
    if (Read-Flag -Prompt 'Rompre l heritage a destination') { $splat.BreakInheritance = $true }

    $r = Copy-SPMigrationPermission @splat -Confirm:$false
    Write-Host ''
    $r | Format-List | Out-String -Width 110 | Write-Host
}

function Invoke-Report {
    Write-Title 'Rapport'
    # Dans une session neuve, $script:StatePath est vide : proposer $null oblige
    # l'opérateur à retrouver le chemin lui-même. On propose le plus récent.
    $defaut = $script:StatePath
    if (-not $defaut) {
        $defaut = (Get-ChildItem -Path $script:LogDir -Filter '*.state.ndjson' -File -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1)?.FullName
    }

    $etat = Read-Text -Prompt 'Fichier d etat (.state.ndjson)' -Default $defaut
    if (-not $etat) {
        Write-Host ''
        Write-Host "  Aucun fichier d etat trouve dans $($script:LogDir)." -ForegroundColor $script:Palette.Attention
        return
    }

    $splat = @{ StatePath = $etat }
    $html = Read-Text -Prompt 'Sortie HTML (vide = aucune)'
    if ($html) { $splat.HtmlPath = $html }

    $r = Get-SPMigrationReport @splat
    Write-Host ''
    $r | Format-List | Out-String -Width 110 | Write-Host
    if ($html) { Write-Host "  Rapport HTML : $html" -ForegroundColor $script:Palette.Ok }
}

function Invoke-RunBatch {
    Write-Title 'Executer le lot CSV'

    if (-not $script:Batch.Count) {
        Write-Host '  Aucun lot charge (entree 3).' -ForegroundColor $script:Palette.Attention
        return
    }

    $aTraiter = @($script:Batch | Where-Object { $_.Actif -and -not $_.Erreur })
    if (-not $aTraiter.Count) {
        Write-Host '  Aucune ligne exploitable dans ce lot.' -ForegroundColor $script:Palette.Attention
        return
    }

    $simulation = Read-Flag -Prompt 'Simulation seulement' -Default $true

    Write-Host ''
    Write-Host "  $($aTraiter.Count) ligne(s) a traiter, $(if ($simulation) { 'en simulation' } else { 'REELLEMENT' })." `
        -ForegroundColor $(if ($simulation) { $script:Palette.Discret } else { $script:Palette.Attention })

    if (-not $simulation -and -not (Read-Flag -Prompt 'Confirmer le transfert reel')) {
        Write-Host '  Annule.' -ForegroundColor $script:Palette.Discret
        return
    }

    $bilan = foreach ($entree in $aTraiter) {
        Write-Host ''
        Write-Host "  ── $($entree.Nom)" -ForegroundColor $script:Palette.Titre

        $ligne = [pscustomobject]@{ Nom = $entree.Nom; Prevol = '-'; Migration = '-' }

        try {
            $prevol = Test-SPMigrationPlan -Plan $entree.Plan
            $ligne.Prevol = if ($prevol.Ok) { 'OK' } else { 'ECHEC' }
            if (-not $prevol.Ok) {
                Write-Host '    pre-vol en echec — ligne ignoree' -ForegroundColor $script:Palette.Erreur
                $ligne
                continue
            }

            $etat = Join-Path $PSScriptRoot "$($entree.Plan.Name).state.ndjson"
            $r = if ($simulation) {
                Invoke-SPMigration -Plan $entree.Plan -StatePath $etat -WhatIf
            }
            else {
                Invoke-SPMigration -Plan $entree.Plan -StatePath $etat -Confirm:$false
            }
            $ligne.Migration = if ($r -and $r.PSObject.Properties['Failed'] -and $r.Failed) { "$($r.Failed) echec(s)" } else { 'OK' }
        }
        catch {
            $ligne.Migration = "ECHEC : $(($_.Exception.Message -split [char]10)[0])"
            Write-Host "    $($ligne.Migration)" -ForegroundColor $script:Palette.Erreur
        }

        $ligne
    }

    Write-Host ''
    Write-Rule $script:Palette.Titre
    $bilan | Format-Table -AutoSize | Out-String -Width 110 | Write-Host
}

# ============================================================================
# Menu
# ============================================================================
function Show-Menu {
    Clear-Host
    Write-Host ''
    Write-Host '   SPMigrator — moteur de migration SharePoint Online' -ForegroundColor White
    Write-Rule

    $planTxt = if ($script:Plan) {
        "$($script:Plan.Name)  ($(if ($script:PlanChecked) { 'pre-vol OK' } else { 'pre-vol non passe' }))"
    }
    else { 'aucun' }
    $planCol = if (-not $script:Plan) { $script:Palette.Discret }
    elseif ($script:PlanChecked) { $script:Palette.Ok }
    else { $script:Palette.Attention }

    $lotTxt = if ($script:Batch.Count) { "$($script:Batch.Count) ligne(s)" } else { 'aucun' }
    $idTxt = if ($ClientId) { 'defini' } else { 'ABSENT — requis' }
    $idCol = if ($ClientId) { $script:Palette.Ok } else { $script:Palette.Erreur }

    Write-Field 'Plan courant' $planTxt $planCol
    Write-Field 'Lot CSV' $lotTxt
    Write-Field 'ClientId' $idTxt $idCol
    # Clear-Host efface tout à chaque tour : le chemin du journal est la seule
    # chose qui survit à un incident, il reste donc affiché en permanence.
    Write-Field 'Journal de session' $script:SessionLog
    Write-Rule

    Write-Host ''
    Write-Host '   ETAT' -ForegroundColor $script:Palette.Titre
    Write-Host '     1  Verifier les prerequis'
    Write-Host ''
    # Les entrees qui exigent un plan sont marquees : c est la premiere cause
    # d echec au demarrage, et le menu doit le dire avant qu on appuie.
    $marque = if ($script:Plan) { '' } else { '   ← exige un plan' }

    Write-Host '   PREPARATION' -ForegroundColor $script:Palette.Titre
    Write-Host '     2  Charger un plan' -NoNewline
    Write-Host $(if ($script:Plan) { '' } else { '   ← COMMENCEZ ICI' }) -ForegroundColor $script:Palette.Ok
    Write-Host '     3  Charger un lot CSV'
    Write-Host '     4  Pre-vol : valider le plan courant' -NoNewline
    Write-Host $marque -ForegroundColor $script:Palette.Discret
    Write-Host '     5  Inventaire d un site'
    Write-Host ''
    Write-Host '   EXECUTION' -ForegroundColor $script:Palette.Titre
    Write-Host '     6  Copier le schema (avant le contenu)'
    Write-Host '     7  Migrer le contenu — SIMULATION' -ForegroundColor $script:Palette.Ok -NoNewline
    Write-Host $marque -ForegroundColor $script:Palette.Discret
    Write-Host '     8  Migrer le contenu — REEL' -ForegroundColor $script:Palette.Attention -NoNewline
    Write-Host $marque -ForegroundColor $script:Palette.Discret
    Write-Host '     9  Reprendre une migration interrompue' -NoNewline
    Write-Host $marque -ForegroundColor $script:Palette.Discret
    Write-Host '    10  Rejouer les permissions'
    Write-Host '    11  Executer le lot CSV'
    Write-Host ''
    Write-Host '   APRES' -ForegroundColor $script:Palette.Titre
    Write-Host '    12  Rapport de migration'
    Write-Host ''
    Write-Host '   SITE ENTIER  — un plan par bibliotheque, enchaines' -ForegroundColor $script:Palette.Titre
    Write-Host '    13  Migrer un site — SIMULATION' -ForegroundColor $script:Palette.Ok
    Write-Host '    14  Migrer un site — REEL (schema + toutes les bibliotheques)' -ForegroundColor $script:Palette.Attention
    Write-Host ''
    Write-Host '     0  Quitter'
    Write-Host ''
}

# ---------------------------------------------------------------- démarrage
if ($PlanPath) {
    Invoke-Safely 'Chargement du plan initial' {
        $script:Plan = New-SPMigrationPlan -Path $PlanPath
        $script:PlanOrigin = $PlanPath
    }
}
if ($CsvPath) {
    Invoke-Safely 'Chargement du lot initial' {
        $script:Batch = Import-Batch -Path $CsvPath
        $script:BatchOrigin = $CsvPath
    }
}

$continuer = $true
while ($continuer) {
    Show-Menu
    $choix = (Read-Host '   Choix').Trim()

    switch ($choix) {
        '1' { Invoke-Safely 'Prerequis' { Invoke-CheckPrerequisites } }
        '2' { Invoke-Safely 'Chargement du plan' { Invoke-LoadPlan } }
        '3' { Invoke-Safely 'Chargement du lot' { Invoke-LoadBatch } }
        '4' { Invoke-Safely 'Pre-vol' { Invoke-ValidatePlan } }
        '5' { Invoke-Safely 'Inventaire' { Invoke-Inventory } }
        '6' { Invoke-Safely 'Copie du schema' { Invoke-CopyStructure } }
        '7' { Invoke-Safely 'Simulation' { Invoke-Migrate -Simulation } }
        '8' { Invoke-Safely 'Migration' { Invoke-Migrate } }
        '9' { Invoke-Safely 'Reprise' { Invoke-Migrate -Resume } }
        '10' { Invoke-Safely 'Permissions' { Invoke-CopyPermissions } }
        '11' { Invoke-Safely 'Lot CSV' { Invoke-RunBatch } }
        '12' { Invoke-Safely 'Rapport' { Invoke-Report } }
        '13' { Invoke-Safely 'Simulation de site' { Invoke-MigrateSite -Simulation } }
        '14' { Invoke-Safely 'Migration de site' { Invoke-MigrateSite } }
        '0' { $continuer = $false }
        default {
            Write-Host ''
            Write-Host "  Choix inconnu : « $choix »" -ForegroundColor $script:Palette.Attention
        }
    }

    if ($continuer) {
        Write-Host ''
        Read-Host '   Entree pour revenir au menu' | Out-Null
    }
}

Write-Host ''
Write-Host '  Session terminee.' -ForegroundColor $script:Palette.Discret
Write-Host ''
