<#
    Application de la métadonnée après transfert.

    Pourquoi cette brique existe alors que les travaux de copie sont censés tout
    préserver : parce que « censé » n'est pas une mesure. Les journaux d'une
    migration réelle rapportent Created et Modified divergents sur 5 fichiers
    échantillonnés sur 5, pendant que le bilan de la même copie annonçait
    « préservée » pour 48 fichiers. Un moteur ne doit pas rapporter ce qu'il
    suppose, mais ce qu'il a écrit.

    Trois principes, tous appris sur le terrain :

      * ÉCRITURE IDEMPOTENTE. -UpdateType SystemUpdate n'incrémente pas la
        version et ne touche pas Modified/Editor de son propre fait. Réappliquer
        une métadonnée déjà correcte ne coûte donc qu'un aller-retour.

      * REPLI CHAMP PAR CHAMP. Set-PnPListItem échoue en bloc : un seul principal
        irrésolvable — « Application SharePoint » — faisait échouer les quatre
        champs d'authorship, dates comprises, alors que les dates seraient
        passées. On réessaie donc champ par champ, et on nomme ceux qui résistent.

      * DOSSIER APRÈS CONTENU. Déposer un fichier dans un dossier met à jour le
        Modified et le « Modifié par » de ce dossier. Écrire la métadonnée d'un
        dossier avant d'y copier ses enfants revient à l'écrire pour rien. Cette
        règle appartient au PARCOURS, pas à ce fichier — voir Invoke-SPMigration.
#>

# Champs que l'on ne recopie jamais : identité de l'élément, chemin, plomberie
# de version, drapeaux de conformité. Les écrire casse la cible.
$script:SPMNeverCopyField = @(
    'ID', 'GUID', 'UniqueId', 'FileRef', 'FileDirRef', 'FileLeafRef', 'FSObjType',
    'ContentType', 'ContentTypeId', 'Attachments', 'Order', 'DocIcon', 'LinkFilename',
    'LinkFilenameNoMenu', 'LinkFilename2', 'ServerUrl', 'EncodedAbsUrl', 'BaseName',
    'FileSizeDisplay', 'File_x0020_Size', 'File_x0020_Type', 'HTML_x0020_File_x0020_Type',
    'ItemChildCount', 'FolderChildCount', 'CheckoutUser', 'CheckedOutUserId',
    'IsCheckedoutToLocal', 'CheckedOutTitle', 'SyncClientId', 'ProgId', 'ScopeId',
    'MetaInfo', 'owshiddenversion', 'WorkflowVersion', 'WorkflowInstanceID',
    '_UIVersion', '_UIVersionString', '_Level', '_IsCurrentVersion', '_HasCopyDestinations',
    '_CopySource', '_ModerationStatus', '_ModerationComments', '_EditMenuTableStart',
    '_EditMenuTableStart2', '_EditMenuTableEnd', '_CommentFlags', '_CommentCount',
    '_ComplianceFlags', '_ComplianceTag', '_ComplianceTagWrittenTime',
    '_ComplianceTagUserId', '_IsRecord', '_VirusStatus', '_VirusVendorID', '_VirusInfo',
    'AppAuthor', 'AppEditor', 'SharedWithUsers', 'SharedWithDetails', 'InstanceID',
    'TemplateUrl', 'xd_ProgID', 'xd_Signature', 'SortBehavior', 'PrincipalCount',
    'NoExecute', 'OriginatorId', 'AccessPolicy', 'A2ODMountCount', 'BSN',
    'RestrictContentTypeId', 'TaxCatchAll', 'TaxCatchAllLabel',
    'MediaServiceFastMetadata', 'MediaServiceAutoKeyPoints', 'MediaServiceKeyPoints',
    'MediaServiceOCR', 'MediaServiceGenerationTime', 'MediaServiceEventHashCode',
    'MediaServiceDateTaken', 'MediaServiceLocation', 'MediaServiceAutoTags',
    'MediaServiceSearchProperties', 'MediaServiceObjectDetectorVersions',
    'MediaServiceMetadata', 'MediaLengthInSeconds'
)

$script:SPMAuthorshipField = @('Created', 'Modified', 'Author', 'Editor')

# Colonnes transférables par bibliothèque de destination. Une migration touche
# des milliers d'éléments dans quelques bibliothèques : l'interrogation du
# schéma n'a pas à être refaite à chaque élément.
$script:SPMFieldCache = @{}

function Clear-SPMFieldCache {
    [CmdletBinding()]
    param()
    $script:SPMFieldCache.Clear()
}

function Get-SPMCopyableField {
    <#
    .SYNOPSIS
        Colonnes réellement transférables d'une bibliothèque de destination.

    .DESCRIPTION
        Les colonnes en lecture seule, masquées, ou de plomberie sont écartées.
        Le filtre s'applique à la DESTINATION : une colonne absente de la cible
        n'a nulle part où atterrir, et tenter de l'écrire ne produirait qu'une
        erreur par élément.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$LibraryTitle,
        [Parameter(Mandatory)]$Connection
    )

    $key = "$($Connection.Url)|$LibraryTitle"
    if ($script:SPMFieldCache.ContainsKey($key)) { return $script:SPMFieldCache[$key] }

    $fields = @(Invoke-SPMWithRetry -Operation "fields/$LibraryTitle" -PassThruErrors -ScriptBlock {
            Get-PnPField -List $LibraryTitle -Connection $Connection -ErrorAction Stop
        })

    $keep = @($fields | Where-Object {
            -not $_.ReadOnlyField -and -not $_.Hidden -and
            $_.InternalName -notin $script:SPMNeverCopyField -and
            "$($_.TypeAsString)" -notmatch '^(Attachments|Computed|Counter|Lookup)$'
        } | ForEach-Object { $_.InternalName })

    $script:SPMFieldCache[$key] = $keep
    return $keep
}

function Get-SPMItemForPath {
    <#
    .SYNOPSIS
        Élément de liste correspondant à un chemin, fichier ou dossier.

    .DESCRIPTION
        Deux cmdlets distinctes selon la nature : `Get-PnPFile -AsListItem` pour
        un fichier, `Get-PnPFolder -AsListItem` pour un dossier. Retourne $null
        plutôt que de lever, l'appelant comptant l'échec.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ServerRelativeUrl,
        [Parameter(Mandatory)][ValidateSet('File', 'Folder')][string]$Kind,
        [Parameter(Mandatory)]$Connection
    )

    return Invoke-SPMWithRetry -Operation "item/$Kind" -PassThruErrors -ScriptBlock {
        if ($Kind -eq 'File') {
            Get-PnPFile -Url $ServerRelativeUrl -AsListItem -Connection $Connection -ErrorAction Stop
        }
        else {
            Get-PnPFolder -Url $ServerRelativeUrl -AsListItem -Connection $Connection -ErrorAction Stop
        }
    }
}

function ConvertTo-SPMSettableValue {
    <#
    .SYNOPSIS
        Traduit une valeur de champ source vers la forme que Set-PnPListItem accepte.

    .DESCRIPTION
        Retourne $null quand la valeur n'est pas transférable — l'appelant
        l'ignore alors, plutôt que d'écrire une chaîne vide qui effacerait la
        valeur de destination.
    #>
    [CmdletBinding()]
    param($Value)

    if ($null -eq $Value) { return $null }

    # Collections : multi-utilisateur, multi-taxonomie, multi-choix.
    if ($Value -is [array] -or ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string])) {
        $items = @(foreach ($v in $Value) { ConvertTo-SPMSettableValue -Value $v })
        $items = @($items | Where-Object { $null -ne $_ })
        return $(if ($items.Count) { , $items } else { $null })
    }

    $p = $Value.PSObject.Properties

    # Taxonomie : « Étiquette|GUID » est la forme attendue.
    if ($p['TermGuid'] -and $Value.TermGuid) {
        $label = if ($p['Label']) { $Value.Label } else { '' }
        return "$label|$($Value.TermGuid)"
    }
    # Utilisateur : le courriel est le plus portable d'un site à l'autre.
    if ($p['Email'] -and $Value.Email) { return $Value.Email }
    # Groupe, ou compte sans courriel : le nom de connexion reste résolvable.
    if ($p['LoginName'] -and $Value.LoginName) { return $Value.LoginName }
    # Lien hypertexte ou image.
    if ($p['Url'] -and $Value.Url) {
        $desc = if ($p['Description'] -and $Value.Description) { $Value.Description } else { $Value.Url }
        return "$($Value.Url), $desc"
    }
    # Recherche, ou principal sans identité résolvable : on garde le libellé.
    if ($p['LookupValue'] -and $Value.LookupValue) { return $Value.LookupValue }

    return $Value
}

function Set-SPMValueSet {
    <#
    .SYNOPSIS
        Écrit un jeu de valeurs, avec repli champ par champ.

    .DESCRIPTION
        Set-PnPListItem écrit tout ou rien. Un champ fautif faisait donc perdre
        les autres — y compris des dates qui seraient passées sans lui. En cas
        d'échec groupé on réessaie champ par champ, et on retourne la liste de
        ceux qui résistent, pour que le bilan les nomme.

    .OUTPUTS
        Tableau des noms internes de champs non appliqués. Vide = tout est passé.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$LibraryTitle,
        [Parameter(Mandatory)]$ItemId,
        [Parameter(Mandatory)][hashtable]$Values,
        [Parameter(Mandatory)]$Connection,
        [string]$Operation = 'metadata'
    )

    if (-not $Values.Count) { return @() }

    try {
        Invoke-SPMWithRetry -Operation "Set-PnPListItem/$Operation" -MaxRetries 1 -ScriptBlock {
            Set-PnPListItem -List $LibraryTitle -Identity $ItemId -Values $Values `
                -UpdateType SystemUpdate -Connection $Connection -ErrorAction Stop
        } | Out-Null
        return @()
    }
    catch {
        Write-SPMLog -Level DEBUG -Operation $Operation -Message (
            "Écriture groupée refusée, passage champ par champ : $($_.Exception.Message)"
        )
    }

    $failed = @()
    foreach ($key in $Values.Keys) {
        $single = @{ $key = $Values[$key] }
        try {
            Invoke-SPMWithRetry -Operation "Set-PnPListItem/$Operation/$key" -MaxRetries 1 -ScriptBlock {
                Set-PnPListItem -List $LibraryTitle -Identity $ItemId -Values $single `
                    -UpdateType SystemUpdate -Connection $Connection -ErrorAction Stop
            } | Out-Null
        }
        catch {
            $failed += $key
            Write-SPMLog -Level WARNING -Operation $Operation -Message (
                "Champ « $key » non appliqué : $(($_.Exception.Message -split [char]10)[0])"
            )
        }
    }
    return $failed
}

function Set-SPMItemMetadata {
    <#
    .SYNOPSIS
        Applique à un élément de destination la métadonnée de son homologue source.

    .DESCRIPTION
        Trois écritures séparées — type de contenu, colonnes métier, authorship —
        et non une seule. Un échec sur l'authorship n'a aucune raison d'emporter
        les colonnes métier, ni l'inverse.

    .OUTPUTS
        Objet décrivant ce qui a été ÉCRIT, jamais ce qui est supposé préservé.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]$SourceItem,
        [Parameter(Mandatory)]$TargetItem,
        [Parameter(Mandatory)][string]$LibraryTitle,
        [Parameter(Mandatory)]$Connection,
        [switch]$SkipAuthorship
    )

    $etat = [ordered]@{
        ContentType = 'non tenté'
        Fields = 'non tenté'
        Authorship = 'non tenté'
        FailedFields = @()
        Substitutions = @()
    }

    $srcValues = $SourceItem.FieldValues

    # ------------------------------------------------------- type de contenu
    if ($srcValues.ContainsKey('ContentType') -and $srcValues['ContentType']) {
        $ctName = "$($srcValues['ContentType'])"
        try {
            Invoke-SPMWithRetry -Operation 'Set-PnPListItem/contentType' -MaxRetries 1 -ScriptBlock {
                Set-PnPListItem -List $LibraryTitle -Identity $TargetItem.Id -ContentType $ctName `
                    -UpdateType SystemUpdate -Connection $Connection -ErrorAction Stop
            } | Out-Null
            $etat.ContentType = 'appliqué'
        }
        catch {
            $etat.ContentType = 'échec'
            Write-SPMLog -Level WARNING -Operation 'ContentType' -Message (
                "Type de contenu « $ctName » non appliqué : $(($_.Exception.Message -split [char]10)[0])"
            )
        }
    }

    # ---------------------------------------------------- colonnes métier
    $copyable = Get-SPMCopyableField -LibraryTitle $LibraryTitle -Connection $Connection
    $values = @{}
    foreach ($name in $copyable) {
        if (-not $srcValues.ContainsKey($name)) { continue }
        $converted = ConvertTo-SPMSettableValue -Value $srcValues[$name]
        if ($null -eq $converted) { continue }
        if ($converted -is [string] -and $converted -eq '') { continue }
        $values[$name] = $converted
    }

    if ($values.Count) {
        $failed = @(Set-SPMValueSet -LibraryTitle $LibraryTitle -ItemId $TargetItem.Id `
                -Values $values -Connection $Connection -Operation 'fields')
        $etat.FailedFields += $failed
        $etat.Fields = if (-not $failed.Count) { "$($values.Count)/$($values.Count)" }
        else { "$($values.Count - $failed.Count)/$($values.Count)" }
    }
    else {
        $etat.Fields = 'aucune colonne à copier'
    }

    # --------------------------------------------------- dates et auteurs
    if (-not $SkipAuthorship) {
        $auth = @{}
        foreach ($f in $script:SPMAuthorshipField) {
            if (-not $srcValues.ContainsKey($f)) { continue }

            # Un principal système ne se restaure pas : le déclarer ici évite
            # une écriture vouée à l'échec, et le dit dans le bilan.
            if ($f -in 'Author', 'Editor') {
                $classe = Get-SPMPrincipalClass -Principal $srcValues[$f]
                if ($classe -eq 'System') {
                    $etat.Substitutions += "$f=principal système, non restaurable"
                    continue
                }
            }

            $converted = ConvertTo-SPMSettableValue -Value $srcValues[$f]
            if ($null -ne $converted) { $auth[$f] = $converted }
        }

        if ($auth.Count) {
            $failed = @(Set-SPMValueSet -LibraryTitle $LibraryTitle -ItemId $TargetItem.Id `
                    -Values $auth -Connection $Connection -Operation 'authorship')
            $etat.FailedFields += $failed
            $etat.Authorship = if (-not $failed.Count) { 'restaurée' }
            elseif ($failed.Count -lt $auth.Count) { "partielle ($($auth.Count - $failed.Count)/$($auth.Count))" }
            else { 'non restaurée' }
        }
        elseif ($etat.Substitutions.Count) {
            $etat.Authorship = 'principal système : dates seules'
        }
    }

    return [pscustomobject]$etat
}
