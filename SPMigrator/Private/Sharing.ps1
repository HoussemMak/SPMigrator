<#
    Liens de partage.

    Ils ne se migrent pas : les travaux de copie ne les transportent pas, et
    rien dans PnP ne les rejoue. `SharedWithUsers` et `SharedWithDetails`
    figurent d'ailleurs parmi les champs qu'on ne copie jamais.

    Ce qu'on peut faire — et qui vaut infiniment mieux que le silence — c'est
    DIRE combien de liens seront rompus, et pour qui. « Voici les N liens et les
    M invités externes qui cesseront de fonctionner le jour J » est une phrase
    qu'un client lit avant la migration et contresigne. La même information
    découverte après ressemble à une panne.
#>

function Get-SPMSharingInventory {
    <#
    .SYNOPSIS
        Recense les liens de partage d'un ensemble de fichiers et de dossiers.

    .DESCRIPTION
        Un appel par élément : c'est cher, et c'est pourquoi cet inventaire est
        explicitement demandé plutôt qu'inclus d'office. Sur une bibliothèque
        de cent mille fichiers, on l'exécute sur un périmètre restreint ou on
        accepte le temps que cela prend.

        Un élément dont les liens ne se lisent pas est compté à part, jamais
        confondu avec un élément sans partage : « zéro lien » et « on n'a pas
        pu regarder » ne donnent pas la même phrase à faire signer.

    .OUTPUTS
        Objet { Inspected, Shared, Links, ExternalGuests, Unreadable, Details }.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items,
        [Parameter(Mandatory)]$Connection,
        [int]$MaxItems = 0
    )

    $aVoir = if ($MaxItems -gt 0 -and $Items.Count -gt $MaxItems) { $Items[0..($MaxItems - 1)] } else { $Items }

    $details = [System.Collections.Generic.List[object]]::new()
    $invites = [System.Collections.Generic.HashSet[string]]::new()
    $liens = 0
    $illisibles = 0

    foreach ($item in $aVoir) {
        $url = "$($item.ServerRelativeUrl)"
        if (-not $url) { continue }

        $estDossier = [bool]$item.IsFolder

        # « Aucun lien » et « on n'a pas pu regarder » doivent se distinguer :
        # ils ne donnent pas la même phrase à faire signer. Or les deux
        # reviennent à $null — une fonction qui rend une collection vide rend
        # $null. Seule l'exception les sépare : on ne passe donc PAS
        # -PassThruErrors, et l'échec est attrapé ici.
        $propres = @()
        try {
            $resultat = if ($estDossier) {
                Invoke-SPMWithRetry -Operation 'Get-PnPFolderSharingLink' -MaxRetries 1 -ScriptBlock {
                    Get-PnPFolderSharingLink -Folder $url -Connection $Connection -ErrorAction Stop
                }
            }
            else {
                Invoke-SPMWithRetry -Operation 'Get-PnPFileSharingLink' -MaxRetries 1 -ScriptBlock {
                    Get-PnPFileSharingLink -Identity $url -Connection $Connection -ErrorAction Stop
                }
            }
            $propres = @($resultat | Where-Object { $null -ne $_ })
        }
        catch {
            $illisibles++
            Write-SPMLog -Level DEBUG -Operation 'Sharing' -Message (
                "Partages non lisibles sur $url : $(($_.Exception.Message -split [char]10)[0])"
            )
            continue
        }

        if (-not $propres.Count) { continue }

        $types = [System.Collections.Generic.List[string]]::new()
        foreach ($lien in $propres) {
            $liens++

            $scope = $null
            try { $scope = "$($lien.Link.Scope)" } catch { $scope = $null }
            if (-not $scope) { try { $scope = "$($lien.Scope)" } catch { $scope = 'inconnu' } }
            $types.Add($scope)

            # Les destinataires : ceux qui perdront l'accès, nommément.
            $cibles = @()
            try { $cibles = @($lien.GrantedToIdentitiesV2) } catch { $cibles = @() }
            foreach ($c in $cibles) {
                $courriel = $null
                try { $courriel = "$($c.User.Email)" } catch { $courriel = $null }
                if (-not $courriel) { try { $courriel = "$($c.User.UserPrincipalName)" } catch { $courriel = $null } }
                if ($courriel) { [void]$invites.Add($courriel.ToLowerInvariant()) }
            }
        }

        $details.Add([pscustomobject]@{
                Path = $url
                IsFolder = $estDossier
                Links = $propres.Count
                Scopes = @($types | Sort-Object -Unique)
            })
    }

    # « anonymous » : le lien fonctionne sans authentification. C'est celui dont
    # la rupture surprend le plus, parce que personne ne sait qui s'en sert.
    $anonymes = @($details | Where-Object { 'anonymous' -in $_.Scopes }).Count

    $resume = [pscustomobject]@{
        Inspected = @($aVoir).Count
        Shared = $details.Count
        Links = $liens
        AnonymousLinks = $anonymes
        ExternalGuests = @($invites)
        Unreadable = $illisibles
        Truncated = ($MaxItems -gt 0 -and $Items.Count -gt $MaxItems)
        Details = $details.ToArray()
    }

    $niveau = if ($liens -or $illisibles) { 'WARNING' } else { 'SUCCESS' }
    Write-SPMLog -Level $niveau -Operation 'Sharing' -Message (
        "Partages : $liens lien(s) sur $($details.Count) élément(s), " +
        "$($anonymes) anonyme(s), $(@($invites).Count) destinataire(s) distinct(s)" +
        $(if ($illisibles) { ", $illisibles élément(s) NON lisibles" })
    ) -Data @{ links = $liens; shared = $details.Count; guests = @($invites).Count; unreadable = $illisibles }

    if ($liens) {
        Write-SPMLog -Level WARNING -Operation 'Sharing' -Message (
            "Ces $liens lien(s) ne seront PAS migrés : ils cesseront de fonctionner à la bascule. " +
            'Faites-les valider avant, pas constater après.'
        )
    }

    return $resume
}
