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
# La version vient du manifeste, jamais d'une constante recopiee : deux
# numeros qui divergent valent moins que pas de numero du tout.
$script:Version = try { (Get-Module SPMigrator).Version.ToString() } catch { '?' }

$script:Plan = $null
$script:PlanOrigin = $null
$script:PlanChecked = $false
$script:StatePath = $null
$script:Batch = @()
$script:BatchOrigin = $null

$script:Palette = @{
    Titre = 'Cyan'; Ok = 'Green'; Attention = 'Yellow'; Erreur = 'Red'; Discret = 'DarkGray'
}

# ----------------------------------------------------------------- couleurs
# Les seize couleurs de Write-Host suffisent a distinguer, pas a composer. Les
# sequences ANSI donnent la nuance ; elles ne sont posees que si l'hote les
# rend, et jamais si NO_COLOR est defini — une convention que respectent les
# terminaux comme les chaines d'integration, ou un echappement non interprete
# transformerait le menu en soupe de caracteres.
$script:Couleur = -not $env:NO_COLOR -and $Host.UI.SupportsVirtualTerminal

function Get-Ansi {
    param([int]$R, [int]$G, [int]$B, [switch]$Gras)
    if (-not $script:Couleur) { return '' }
    $e = [char]27
    "$e[$(if ($Gras) { '1;' })38;2;$R;$G;$($B)m"
}

$script:Fin = if ($script:Couleur) { "$([char]27)[0m" } else { '' }
$script:Teinte = @{
    Vif = Get-Ansi 79 179 168 -Gras     # turquoise : l'identite de l'outil
    Doux = Get-Ansi 47 116 110          # sa version sourde, pour les traits
    Encre = Get-Ansi 228 233 232        # texte principal
    Gris = Get-Ansi 130 145 145         # secondaire
    Alerte = Get-Ansi 217 160 91        # ce qui ecrit
    Danger = Get-Ansi 232 119 111       # ce qui manque
    Bien = Get-Ansi 106 176 118         # ce qui est pret
}

function Write-Banner {
    <#
        L'en-tete d'un outil qui ecrit dans SharePoint doit se reconnaitre au
        premier coup d'oeil : savoir CE QU'ON A LANCE avant de taper un chiffre
        n'est pas une coquetterie quand une entree deplace des documents.

        Le cadre est calcule, jamais aligne a la main : un numero de version
        d'une longueur imprevue tordrait une bordure ecrite en dur.
    #>
    $t = $script:Teinte
    $f = $script:Fin
    $largeur = 32

    # Le sigle et le cadre sont poses ligne a ligne : les demi-caracteres du
    # bloc ASCII n'ont pas la meme largeur selon les polices, mais leur nombre,
    # lui, est fixe.
    $sigle = @(
        '███████╗██████╗ ███╗   ███╗'
        '██╔════╝██╔══██╗████╗ ████║'
        '███████╗██████╔╝██╔████╔██║'
        '╚════██║██╔═══╝ ██║╚██╔╝██║'
        '███████║██║     ██║ ╚═╝ ██║'
        '╚══════╝╚═╝     ╚═╝     ╚═╝'
    )
    $lignes = @(
        @{ Texte = "SPMigrator v$script:Version"; Teinte = $t.Encre }
        @{ Texte = 'Migration SharePoint Online'; Teinte = $t.Gris }
        @{ Texte = 'copie serveur : versions et'; Teinte = $t.Gris }
        @{ Texte = 'authorship preserves'; Teinte = $t.Gris }
    )

    Write-Host ''
    for ($i = 0; $i -lt $sigle.Count; $i++) {
        Write-Host "  $($t.Vif)$($sigle[$i])$f  " -NoNewline

        if ($i -eq 0) { Write-Host "$($t.Doux)┌$('─' * $largeur)┐$f" }
        elseif ($i -eq $sigle.Count - 1) { Write-Host "$($t.Doux)└$('─' * $largeur)┘$f" }
        else {
            $l = $lignes[$i - 1]
            $texte = $l.Texte.PadRight($largeur - 2)
            Write-Host "$($t.Doux)│$f  $($l.Teinte)$texte$f$($t.Doux)│$f"
        }
    }
    Write-Host ''
}

function Write-Section {
    param([Parameter(Mandatory)][string]$Text, [string]$Note)
    $t = $script:Teinte
    $f = $script:Fin
    Write-Host ''
    Write-Host "  $($t.Doux)──$f $($t.Vif)$Text$f " -NoNewline
    if ($Note) { Write-Host "$($t.Gris)$Note$f" } else { Write-Host '' }
}

function Write-Entry {
    <#
        Une ligne de menu : numero, libelle, et le cas echeant ce qui manque
        pour qu elle fonctionne. Dire « exige un plan » AVANT la touche vaut
        mieux que de le dire apres.
    #>
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string]$Label,
        [string]$Hint,
        [ValidateSet('normal', 'ecrit', 'sur', 'bloque')][string]$Kind = 'normal'
    )
    $t = $script:Teinte
    $f = $script:Fin

    $couleurCle = switch ($Kind) {
        'ecrit' { $t.Alerte } 'sur' { $t.Bien } 'bloque' { $t.Gris } default { $t.Vif }
    }
    $couleurTexte = if ($Kind -eq 'bloque') { $t.Gris } else { $t.Encre }

    Write-Host "     $couleurCle$("{0,2}" -f $Key)$f  " -NoNewline
    Write-Host "$couleurTexte$Label$f" -NoNewline

    if ($Hint) { Write-Host "  $($t.Gris)$Hint$f" } else { Write-Host '' }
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

    # Format-List sur un tableau de constats deroulait des blocs illisibles,
    # sans tri ni remede. Ce qui compte tient en quatre colonnes, erreurs
    # d abord : c est dans cet ordre qu on corrige.
    Write-Host ''
    Write-Field 'Elements inspectes' "$($r.Statistics.ItemsInspected)"
    Write-Field 'Erreurs' "$($r.ErrorCount)" $(if ($r.ErrorCount) { $script:Palette.Erreur } else { $script:Palette.Ok })
    Write-Field 'Avertissements' "$($r.WarnCount)" $script:Palette.Attention
    if ($r.Statistics.PSObject.Properties['Labeled'] -and $r.Statistics.Labeled) {
        Write-Field 'Sous etiquette' "$($r.Statistics.Labeled)" $script:Palette.Attention
    }

    $ordre = @{ 'Error' = 0; 'Warning' = 1; 'Info' = 2 }
    $constats = @($r.Findings | Sort-Object @{ Expression = { $ordre["$($_.Severity)"] } }, Rule)

    if ($constats.Count) {
        $colonnes = @(
            @{ L = 'Gravite'; E = 'Severity'; W = 8 }
            @{ L = 'Regle'; E = 'Rule'; W = 24 }
            @{ L = 'Chemin'; E = { if ($_.Path) { $_.Path } else { '—' } }; W = 44 }
            @{ L = 'Remede'; E = { if ($_.Remediation) { $_.Remediation } else { $_.Message } } }
        )
        Write-Host ''
        $constats | Select-Object -First 40 | Format-Table $colonnes |
            Out-String -Width 190 | Write-Host

        if ($constats.Count -gt 40) {
            Write-Host "  ... $($constats.Count - 40) constat(s) de plus, voir le journal." -ForegroundColor $script:Palette.Discret
        }
    }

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
    $url = Read-SiteUrl 'URL du site'
    if (-not $url) { return }

    $lib = Read-Text -Prompt 'Bibliotheque (vide = toutes)'
    $sortie = Read-Text -Prompt 'Fichier de sortie (vide = affichage seul)'

    # Un appel par element : on le propose, on ne l impose pas.
    $partages = Read-Flag 'Recenser les liens de partage (lent : un appel par element)' $false

    $splat = @{ SiteUrl = $url }
    if ($lib) { $splat.LibraryName = $lib }
    if ($sortie) { $splat.OutputPath = $sortie }
    if ($ClientId) { $splat.ClientId = $ClientId }
    if ($partages) { $splat.IncludeSharingLinks = $true }

    $r = New-SPSiteInventory @splat
    Write-Host ''
    $r | Select-Object * -ExcludeProperty Detail, Sharing | Format-List | Out-String -Width 110 | Write-Host

    if ($r.Detail) {
        $r.Detail | Format-Table Library, Files, Folders, SizeGB, CheckedOut, MaxDepth -AutoSize |
            Out-String -Width 160 | Write-Host
    }

    # Les liens de partage sont ce qu on fait signer AVANT la bascule : ils
    # meritent mieux qu une propriete noyee dans un Format-List.
    if ($r.Sharing) {
        Write-Host '  Liens de partage — NON migres, ils cesseront de fonctionner :' -ForegroundColor $script:Palette.Attention
        Write-Field 'Elements partages' "$($r.Sharing.Shared) sur $($r.Sharing.Inspected)"
        Write-Field 'Liens' "$($r.Sharing.Links)"
        Write-Field 'dont anonymes' "$($r.Sharing.AnonymousLinks)" $(if ($r.Sharing.AnonymousLinks) { $script:Palette.Erreur } else { $script:Palette.Discret })
        Write-Field 'Destinataires distincts' "$(@($r.Sharing.ExternalGuests).Count)"
        if ($r.Sharing.Unreadable) {
            Write-Field 'Non lisibles' "$($r.Sharing.Unreadable)" $script:Palette.Attention
        }
    }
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

    # Sur une reprise, le fichier d etat EST le sujet : on le choisit dans la
    # liste de ceux qui existent, avec ce qu ils contiennent, plutot que de le
    # retaper de memoire apres trois heures de transfert perdues.
    $etat = if ($Resume) { Select-StateFile -Default $defautEtat }
    else { Read-Text -Prompt 'Fichier d etat' -Default $defautEtat }
    $script:StatePath = $etat

    $splat = @{ Plan = $script:Plan; StatePath = $etat }
    if ($Resume) { $splat.Resume = $true }
    if ($script:Plan.Options.incremental) { $splat.Incremental = $true }

    # Le pre-vol en ligne enumere toute la source. Le rejouer alors qu il vient
    # de passer double l attente avant le premier octet transfere, pour un
    # verdict qu on connait deja. On le saute — et on le DIT, sans quoi
    # l operateur croirait qu il n a pas eu lieu.
    if ($script:PlanChecked) {
        $splat.SkipPreflight = $true
        Write-Host '  Pre-vol deja passe sur ce plan : il n est pas rejoue.' -ForegroundColor $script:Palette.Discret
    }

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
function Select-FromList {
    <#
        Choisir plutot que saisir. Une URL tapee au clavier ne se verifie
        qu apres l authentification, et une faute de frappe se lit alors comme
        « zero element » — c est-a-dire comme un dossier vide.

        La saisie libre reste possible : la recherche peut etre indisponible sur
        un locataire, et l outil ne doit pas devenir inutilisable pour autant.
    #>
    param(
        [Parameter(Mandatory)][object[]]$Items,
        [Parameter(Mandatory)][string]$Label,
        [Parameter(Mandatory)][scriptblock]$Display,
        [Parameter(Mandatory)][scriptblock]$Value
    )
    $t = $script:Teinte
    $f = $script:Fin

    if (-not $Items.Count) { return $null }

    Write-Host ''
    for ($i = 0; $i -lt $Items.Count; $i++) {
        Write-Host "     $($t.Vif)$('{0,2}' -f ($i + 1))$f  " -NoNewline
        Write-Host "$($t.Encre)$(& $Display $Items[$i])$f"
    }
    Write-Host ''

    $reponse = (Read-Host "  $Label (numero, ou Entree pour saisir a la main)").Trim()
    if (-not $reponse) { return $null }

    $n = 0
    if ([int]::TryParse($reponse, [ref]$n) -and $n -ge 1 -and $n -le $Items.Count) {
        return (& $Value $Items[$n - 1])
    }

    Write-Host "  Numero hors liste : saisie a la main." -ForegroundColor $script:Palette.Attention
    return $null
}

function Read-SiteUrl {
    <#
        Demande une URL de site, en proposant d abord celles que le compte voit.
    #>
    param([Parameter(Mandatory)][string]$Prompt, [string]$Default)

    $racine = Read-Text 'Site de reference pour la recherche (Entree pour saisir directement)' $Default
    if (-not $racine) { return Read-Text $Prompt $Default }

    $sites = @()
    try { $sites = @(Get-SPMSite -SiteUrl $racine) }
    catch {
        Write-Host "  Recherche indisponible : $(($_.Exception.Message -split [char]10)[0])" -ForegroundColor $script:Palette.Attention
    }

    if ($sites.Count) {
        $choisi = Select-FromList -Items $sites -Label $Prompt `
            -Display { param($s) "{0,-42} {1}" -f $s.Title, $s.Url } -Value { param($s) $s.Url }
        if ($choisi) { return $choisi }
    }

    return Read-Text $Prompt $racine
}

function Select-StateFile {
    <#
        Les fichiers d etat trouves, avec leur date et ce qu ils contiennent,
        choisis par numero. Taper un chemin de memoire pour reprendre une
        migration interrompue est exactement ce qu on fait mal quand on vient
        de perdre trois heures de transfert.
    #>
    param([string]$Default)

    $fichiers = @(Get-ChildItem -Path $script:LogDir -Filter '*.state.ndjson' -File -EA SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 10)

    if (-not $fichiers.Count) { return Read-Text 'Fichier d etat' $Default }

    $resumes = foreach ($f in $fichiers) {
        # Le dernier statut de chaque cle : c est ce que le moteur relira.
        $cles = @{}
        foreach ($ligne in [System.IO.File]::ReadLines($f.FullName)) {
            if ([string]::IsNullOrWhiteSpace($ligne)) { continue }
            try { $r = $ligne | ConvertFrom-Json; $cles[$r.key] = "$($r.status)" } catch { continue }
        }
        $termine = @($cles.Values | Where-Object { $_ -eq 'Completed' }).Count
        $echoue = @($cles.Values | Where-Object { $_ -eq 'Failed' }).Count

        [pscustomobject]@{
            Fichier = $f
            Resume = "{0,-34} {1}  {2,4} unite(s), {3} terminee(s), {4} en echec" -f `
                $f.Name, $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm'), $cles.Count, $termine, $echoue
        }
    }

    $choisi = Select-FromList -Items @($resumes) -Label 'Fichier d etat' `
        -Display { param($r) $r.Resume } -Value { param($r) $r.Fichier.FullName }

    if ($choisi) { return $choisi }
    return Read-Text 'Fichier d etat' $Default
}

function Invoke-Help {
    <#
        L ordre complet d une migration vit dans le README. Un operateur devant
        le menu ne l a pas sous les yeux, et un « Choix inconnu » nu ne lui
        apprend rien.
    #>
    $t = $script:Teinte
    $f = $script:Fin

    Write-Title 'Aide'

    Write-Host ''
    Write-Host "  $($t.Vif)L ordre qui marche$f"
    Write-Host '    1. Prerequis (1) — PowerShell, PnP, module, ClientId'
    Write-Host '    2. Un plan : creez-le (2) ou chargez-en un (3)'
    Write-Host '    3. Pre-vol (5) — ce qui ferait echouer la migration, avant de la lancer'
    Write-Host '    4. Capacite du tenant (6) — la copie serveur est-elle autorisee ICI'
    Write-Host '    5. Schema (9) — les bibliotheques et leurs reglages AVANT le contenu'
    Write-Host '    6. Simulation (8), puis migration reelle (10)'
    Write-Host '    7. Fidelite (17) — ce qui se trouve reellement a destination'
    Write-Host ''

    Write-Host "  $($t.Vif)Enregistrer l application Entra ID (une fois par tenant)$f"
    Write-Host '    Register-PnPEntraIDAppForInteractiveLogin `' -ForegroundColor $script:Palette.Discret
    Write-Host '        -ApplicationName "SPMigrator" -Tenant <votre>.onmicrosoft.com `' -ForegroundColor $script:Palette.Discret
    Write-Host '        -SharePointDelegatePermissions AllSites.FullControl' -ForegroundColor $script:Palette.Discret
    Write-Host ''
    Write-Host '    Puis : $env:SPM_CLIENT_ID = ''<client-id>''' -ForegroundColor $script:Palette.Discret
    Write-Host ''

    Write-Host "  $($t.Vif)Ce qui n est jamais migre$f"
    foreach ($l in @(
            'Permissions uniques — sauf si options.preservePermissions est vrai'
            'Statut d enregistrement — se redeclare, ne s ecrit pas'
            'Liens de partage — recenses par l inventaire, jamais rejoues'
            'Pages, alertes, corbeille, listes hors bibliotheques'
        )) { Write-Host "    · $l" -ForegroundColor $script:Palette.Discret }
    Write-Host ''

    Write-Host "  $($t.Vif)En cas de doute$f"
    Write-Host "    Le journal de session : $script:SessionLog" -ForegroundColor $script:Palette.Discret
    Write-Host '    Le README du depot, section « Ordre des operations »' -ForegroundColor $script:Palette.Discret
}

function Invoke-CreatePlan {
    <#
        Le menu ne savait que CHARGER un plan, alors qu il construisait deja des
        hashtables de plan pour le CSV. Cinq questions suffisent : sans cette
        entree, un premier essai exigeait d ecrire un JSON a la main avant
        d avoir rien vu fonctionner.
    #>
    Write-Title 'Creer un plan'

    $source = Read-SiteUrl 'URL de la bibliotheque ou du dossier SOURCE'
    if (-not $source) { Write-Host '  Annule.' -ForegroundColor $script:Palette.Discret; return }

    $cible = Read-SiteUrl 'URL du dossier de DESTINATION'
    if (-not $cible) { Write-Host '  Annule.' -ForegroundColor $script:Palette.Discret; return }

    $nom = Read-Text 'Nom du plan' 'migration'
    $versions = Read-Flag 'Preserver l historique des versions' $true
    $permissions = Read-Flag 'Reporter les permissions uniques' $false

    $hash = @{
        name = $nom
        source = @{ type = 'sharepoint'; url = $source }
        destination = @{ url = $cible }
        auth = @{ mode = 'interactive'; clientId = '${SPM_CLIENT_ID}' }
        options = @{ preserveVersions = $versions; preservePermissions = $permissions }
    }

    # Valide par le meme chemin que n importe quel plan de fichier : un plan
    # construit ici ne beneficie d aucune indulgence.
    $script:Plan = New-SPMigrationPlan -InputObject $hash
    $script:PlanOrigin = '(cree dans le menu)'
    $script:PlanChecked = $false

    Write-Host ''
    Write-Host "  Plan « $($script:Plan.Name) » cree et charge." -ForegroundColor $script:Palette.Ok

    if (Read-Flag 'L enregistrer sur disque' $false) {
        $chemin = Read-Text 'Chemin du fichier' (Join-Path $PSScriptRoot "$nom.json")
        $hash | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $chemin -Encoding utf8
        $script:PlanOrigin = $chemin
        Write-Host "  Ecrit : $chemin" -ForegroundColor $script:Palette.Ok
    }
}

function Invoke-ProbeCapability {
    <#
        Ce que le locataire AUTORISE, mesure avant de partir plutot que decouvert
        sur la premiere unite.
    #>
    if (-not (Test-PlanLoaded)) { return }
    Write-Title 'Capacite du tenant'

    $sonde = Read-Flag 'Executer la sonde de copie (ecrit un dossier temporaire, puis le supprime)' $false

    $capacite = Test-SPMTenantCapability -SourceUrl $script:Plan.Source.Url `
        -TargetUrl $script:Plan.Destination.Url -ProbeCopy:$sonde -Confirm:$false

    Write-Host ''
    foreach ($c in $capacite.Checks) {
        $couleur = switch ($c.State) {
            'OK' { $script:Palette.Ok } 'ECHEC' { $script:Palette.Erreur }
            'AVERTISSEMENT' { $script:Palette.Attention } default { $script:Palette.Discret }
        }
        Write-Host ("  {0,-32} " -f $c.Check) -NoNewline -ForegroundColor $script:Palette.Discret
        Write-Host ("{0,-15}" -f $c.State) -NoNewline -ForegroundColor $couleur
        Write-Host $c.Detail -ForegroundColor $script:Palette.Discret
    }

    Write-Host ''
    Write-Field 'Transfert' $capacite.RecommendedTransfer
    Write-Field 'Schema' $capacite.RecommendedSchemaMethod
}

function Invoke-Fidelity {
    <#
        Le rapport dit ce que le moteur croit avoir fait. Ceci va voir.
    #>
    if (-not (Test-PlanLoaded)) { return }
    Write-Title 'Fidelite a destination'

    $echantillon = 0
    if (Read-Flag 'Limiter a un echantillon (sinon : 100 % des elements)' $false) {
        $echantillon = [int](Read-Text 'Nombre d elements' '50')
    }

    $resultat = Test-SPMigrationFidelity -SourceUrl $script:Plan.Source.Url `
        -TargetUrl $script:Plan.Destination.Url -SampleSize $echantillon

    Write-Host ''
    Write-Field 'Elements compares' "$($resultat.Compared)"
    Write-Field 'Ecarts' "$($resultat.Errors)" $(if ($resultat.Errors) { $script:Palette.Erreur } else { $script:Palette.Ok })
    Write-Field 'Reserves' "$($resultat.Warnings)" $script:Palette.Attention

    if ($resultat.Findings.Count) {
        Write-Host ''
        $resultat.Findings | Select-Object -First 20 |
            Format-Table Severity, Aspect, Item, Detail -AutoSize | Out-String -Width 160 | Write-Host
    }

    # Le perimetre NON controle s imprime toujours : une verification qui tait
    # ses angles morts donne une confiance qu elle n a pas mesuree.
    Write-Host '  Hors perimetre controle :' -ForegroundColor $script:Palette.Attention
    foreach ($h in $resultat.Scope) { Write-Host "    · $h" -ForegroundColor $script:Palette.Discret }
}

function Write-Status {
    <#
        La barre d'etat repond a trois questions qu'on se pose avant chaque
        touche : quel plan, a-t-il ete eprouve, et ou retrouver la trace si tout
        s'arrete. Clear-Host efface le reste a chaque tour ; ces trois lignes
        survivent.
    #>
    $t = $script:Teinte
    $f = $script:Fin

    $etatPlan, $couleurPlan = if (-not $script:Plan) { 'aucun plan charge', $t.Gris }
    elseif ($script:PlanChecked) { "$($script:Plan.Name)  ·  pre-vol passe", $t.Bien }
    else { "$($script:Plan.Name)  ·  pre-vol NON passe", $t.Alerte }

    $etatId, $couleurId = if ($env:SPM_CLIENT_ID) { 'defini', $t.Bien } else { 'ABSENT — requis', $t.Danger }
    $etatLot = if ($script:Batch.Count) { "$($script:Batch.Count) ligne(s)" } else { '—' }

    Write-Host "  $($t.Doux)$('─' * 70)$f"
    Write-Host "   $($t.Gris)plan$f     $couleurPlan$etatPlan$f"
    Write-Host "   $($t.Gris)clientid$f $couleurId$etatId$f    $($t.Gris)lot csv$f $($t.Encre)$etatLot$f"
    Write-Host "   $($t.Gris)journal$f  $($t.Gris)$script:SessionLog$f"
    Write-Host "  $($t.Doux)$('─' * 70)$f"
}

function Clear-Screen {
    <#
        Clear-Host manipule le curseur, et leve « The handle is invalid » des
        que la sortie est redirigee — dans un tube, un journal, une chaine
        d integration. Le menu s arretait alors sur sa toute premiere ligne.
        Effacer l ecran est un confort ; il ne doit pas conditionner le
        fonctionnement.
    #>
    try { Clear-Host } catch { Write-Host '' }
}

function Show-Menu {
    Clear-Screen
    Write-Banner
    Write-Status

    # L'entree qui exige un plan le dit AVANT qu'on appuie : c'est la premiere
    # cause d'echec au demarrage.
    $sansPlan = -not $script:Plan
    $manque = if ($sansPlan) { 'exige un plan' } else { '' }
    $genre = { param($bloque, $defaut) if ($bloque) { 'bloque' } else { $defaut } }

    Write-Section 'DEMARRER'
    Write-Entry '1' 'Verifier les prerequis'
    Write-Entry '2' 'Creer un plan' $(if ($sansPlan) { 'cinq questions, aucun fichier a ecrire' })
    Write-Entry '3' 'Charger un plan' $(if ($sansPlan) { '← ou commencez ici' }) -Kind $(if ($sansPlan) { 'sur' } else { 'normal' })
    Write-Entry '4' 'Charger un lot CSV'

    Write-Section 'EPROUVER' 'aucune ecriture'
    Write-Entry '5' 'Pre-vol : valider le plan courant' $manque -Kind (& $genre $sansPlan 'normal')
    Write-Entry '6' 'Sonder la capacite du tenant' $manque -Kind (& $genre $sansPlan 'normal')
    Write-Entry '7' 'Inventaire d un site'
    Write-Entry '8' 'Migrer le contenu — SIMULATION' $manque -Kind (& $genre $sansPlan 'sur')

    Write-Section 'EXECUTER' 'ecrit a destination'
    Write-Entry '9' 'Copier le schema (avant le contenu)'
    Write-Entry '10' 'Migrer le contenu — REEL' $manque -Kind (& $genre $sansPlan 'ecrit')
    Write-Entry '11' 'Reprendre une migration interrompue' $manque -Kind (& $genre $sansPlan 'ecrit')
    Write-Entry '12' 'Rejouer les permissions' -Kind 'ecrit'
    Write-Entry '13' 'Executer le lot CSV' -Kind 'ecrit'

    Write-Section 'SITE ENTIER' 'un plan par bibliotheque, enchaines'
    Write-Entry '14' 'Migrer un site — SIMULATION' -Kind 'sur'
    Write-Entry '15' 'Migrer un site — REEL' 'schema + toutes les bibliotheques' -Kind 'ecrit'

    Write-Section 'APRES'
    Write-Entry '16' 'Rapport de migration'
    Write-Entry '17' 'Verifier la fidelite a destination' $manque -Kind (& $genre $sansPlan 'normal')

    Write-Host ''
    Write-Entry 'a' 'Aide — l ordre des operations, et ce qui n est jamais migre'
    Write-Entry '0' 'Quitter' -Kind 'bloque'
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
        '2' { Invoke-Safely 'Creation du plan' { Invoke-CreatePlan } }
        '3' { Invoke-Safely 'Chargement du plan' { Invoke-LoadPlan } }
        '4' { Invoke-Safely 'Chargement du lot' { Invoke-LoadBatch } }
        '5' { Invoke-Safely 'Pre-vol' { Invoke-ValidatePlan } }
        '6' { Invoke-Safely 'Capacite du tenant' { Invoke-ProbeCapability } }
        '7' { Invoke-Safely 'Inventaire' { Invoke-Inventory } }
        '8' { Invoke-Safely 'Simulation' { Invoke-Migrate -Simulation } }
        '9' { Invoke-Safely 'Copie du schema' { Invoke-CopyStructure } }
        '10' { Invoke-Safely 'Migration' { Invoke-Migrate } }
        '11' { Invoke-Safely 'Reprise' { Invoke-Migrate -Resume } }
        '12' { Invoke-Safely 'Permissions' { Invoke-CopyPermissions } }
        '13' { Invoke-Safely 'Lot CSV' { Invoke-RunBatch } }
        '14' { Invoke-Safely 'Simulation de site' { Invoke-MigrateSite -Simulation } }
        '15' { Invoke-Safely 'Migration de site' { Invoke-MigrateSite } }
        '16' { Invoke-Safely 'Rapport' { Invoke-Report } }
        '17' { Invoke-Safely 'Fidelite' { Invoke-Fidelity } }
        { $_ -in 'a', 'A', '?', 'h' } { Invoke-Safely 'Aide' { Invoke-Help } }
        '0' { $continuer = $false }
        default {
            # Un « Choix inconnu » nu n apprend rien. Le menu sait ce qu il
            # accepte : autant le dire, et proposer l aide.
            Write-Host ''
            Write-Host "  Choix inconnu : « $choix »" -ForegroundColor $script:Palette.Attention
            Write-Host '  Entrees valides : 1 a 17, « a » pour l aide, « 0 » pour quitter.' -ForegroundColor $script:Palette.Discret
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
