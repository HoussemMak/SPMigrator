<#
    Briques de recréation de schéma, partagées par Copy-SPSiteSchema et
    Copy-SPSiteStructure.

    Elles existent parce que le moteur de provisionnement de PnP
    (Invoke-PnPSiteTemplate) échoue en « Access denied » sur des tenants où la
    création directe fonctionne : il tente des opérations de niveau locataire,
    alors qu'une équipe de migration n'a que des droits de site.
#>

# Bibliothèques que SharePoint crée lui-même : les recopier n'a pas de sens, et
# certaines refusent la création. Les deux langues, parce qu'un même tenant
# mélange souvent des sites créés dans l'une et dans l'autre.
$script:SPMSystemLibrary = @(
    'Pièces jointes', 'Attachments'
    'Modèles de formulaire', 'Form Templates'
    'Bibliothèque de styles', 'Style Library'
    'Ressources du site', 'Site Assets'
    'Pages du site', 'Site Pages'
    'Documents partagés du site'
    'Images de la collection de sites', 'Site Collection Images'
    'Galerie de composants WebPart', 'Web Part Gallery'
    'Modèles de liste', 'List Template Gallery'
    'Solutions', 'Solution Gallery'
    'Thèmes', 'Theme Gallery'
    'Composants de contenu', 'Content and Structure Reports'
)

function Get-SPMSourceLibrary {
    <#
    .SYNOPSIS
        Bibliothèques de documents d'un site, hors bibliothèques système.

    .DESCRIPTION
        BaseTemplate 101 = bibliothèque de documents. Les listes masquées et les
        bibliothèques système sont écartées ; -Include et -Exclude affinent.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)]$Connection,
        [string[]]$Include,
        [string[]]$Exclude
    )

    # RootFolder est chargé d'emblée : c'est lui qui porte l'URL réelle de la
    # bibliothèque, distincte de son titre, et le recharger liste par liste
    # coûterait un aller-retour par bibliothèque.
    $lists = @(Invoke-SPMWithRetry -Operation 'lists/src' -ScriptBlock {
            Get-PnPList -Includes RootFolder -Connection $Connection -ErrorAction Stop
        })

    return @($lists | Where-Object {
            $_.BaseTemplate -eq 101 -and
            -not $_.Hidden -and
            $_.Title -notin $script:SPMSystemLibrary -and
            (-not $Include -or $_.Title -in $Include) -and
            (-not $Exclude -or $_.Title -notin $Exclude)
        })
}

function Get-SPMLibraryUrlSegment {
    <#
    .SYNOPSIS
        Segment d'URL d'une bibliothèque, relatif à son site.

    .DESCRIPTION
        Le TITRE d'une bibliothèque et son URL sont deux choses distinctes :
        « Admin » peut vivre à /Documents partages. `New-PnPList -Title` dérive
        l'URL du titre, ce qui produit une copie dont les adresses ne
        correspondent pas à la source.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]$Library,
        [Parameter(Mandatory)][string]$WebRoot
    )

    $rootFolder = $Library.PSObject.Properties['RootFolder']
    if (-not $rootFolder -or -not $Library.RootFolder) { return $null }

    $urlProp = $Library.RootFolder.PSObject.Properties['ServerRelativeUrl']
    if (-not $urlProp -or -not $Library.RootFolder.ServerRelativeUrl) { return $null }

    $url = "$($Library.RootFolder.ServerRelativeUrl)".TrimEnd('/')
    if ($url.StartsWith($WebRoot, [StringComparison]::OrdinalIgnoreCase)) {
        $url = $url.Substring($WebRoot.Length)
    }
    return $url.Trim('/')
}

function Copy-SPMLibraryField {
    <#
    .SYNOPSIS
        Recopie les colonnes personnalisées d'une bibliothèque, une par une.

    .DESCRIPTION
        Le schéma XML est repris tel quel : c'est le seul moyen de conserver le
        type exact, les choix, les valeurs par défaut et le rattachement d'une
        colonne de taxonomie.

        Une colonne refusée n'interrompt pas les suivantes. Perdre une
        bibliothèque entière parce qu'un champ de taxonomie exige un magasin de
        termes absent serait un mauvais échange.

    .OUTPUTS
        Objet { Added, Skipped, Problems }.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$LibraryTitle,
        [Parameter(Mandatory)]$SourceConnection,
        [Parameter(Mandatory)]$DestinationConnection
    )

    $problems = [System.Collections.Generic.List[string]]::new()

    $srcFields = @(Invoke-SPMWithRetry -Operation "fields/src/$LibraryTitle" -PassThruErrors -ScriptBlock {
            Get-PnPField -List $LibraryTitle -Connection $SourceConnection -ErrorAction Stop
        })
    $dstFields = @(Invoke-SPMWithRetry -Operation "fields/dst/$LibraryTitle" -PassThruErrors -ScriptBlock {
            Get-PnPField -List $LibraryTitle -Connection $DestinationConnection -ErrorAction Stop
        })

    $existing = @($dstFields | ForEach-Object { $_.InternalName })

    # FromBaseType : la colonne vient du type de contenu de base, elle existe
    # déjà à destination. Seules les colonnes propres à la bibliothèque comptent.
    $custom = @($srcFields | Where-Object {
            -not $_.FromBaseType -and -not $_.Hidden -and -not $_.ReadOnlyField -and
            $_.InternalName -notin $existing
        })

    $added = 0
    foreach ($field in $custom) {
        $nom = $field.InternalName
        if (-not $PSCmdlet.ShouldProcess("$LibraryTitle :: $nom", 'Ajouter la colonne')) { continue }

        try {
            $xml = $field.SchemaXml
            Invoke-SPMWithRetry -Operation "Add-PnPFieldFromXml/$LibraryTitle/$nom" -MaxRetries 1 -ScriptBlock {
                Add-PnPFieldFromXml -List $LibraryTitle -FieldXml $xml `
                    -Connection $DestinationConnection -ErrorAction Stop
            } | Out-Null
            $added++
        }
        catch {
            $message = ($_.Exception.Message -split [char]10)[0]
            $problems.Add("colonne « $nom » non copiée — $message")
            Write-SPMLog -Level WARNING -Operation 'Schema' -Message (
                "$LibraryTitle : colonne « $nom » non copiée — $message"
            )
        }
    }

    return [pscustomobject]@{
        Added = $added
        Skipped = $custom.Count - $added
        Problems = $problems.ToArray()
    }
}
