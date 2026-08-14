function Get-SPMSite {
    <#
    .SYNOPSIS
        Énumère les sites visibles par le compte courant.

    .DESCRIPTION
        Toutes les entrées du menu demandaient des URL au clavier, sans rien
        vérifier avant l'authentification. Une URL mal tapée ne se découvrait
        qu'après la connexion, et souvent bien plus tard — sous la forme d'un
        « zéro élément » qui se lit comme un dossier vide.

        La recherche répond avec de simples droits d'utilisateur : pas besoin
        d'être administrateur du locataire pour lister ce qu'on peut déjà voir.
        C'est ce qui permet à une équipe de migration de travailler sans
        privilège de niveau tenant.

    .PARAMETER Filter
        Restreint aux sites dont le titre ou l'URL contient ce texte.

    .PARAMETER MaxResults
        Plafond de résultats. La recherche SharePoint pagine par 500.

    .EXAMPLE
        Get-SPMSite -SiteUrl https://contoso.sharepoint.com -Filter 'RH'

    .OUTPUTS
        Objets { Title, Url }, triés par titre.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory, Position = 0)][string]$SiteUrl,
        [string]$Filter,
        [ValidateRange(1, 500)][int]$MaxResults = 100,
        $Connection,
        [string]$ClientId = $env:SPM_CLIENT_ID,
        [string]$Tenant = $env:SPM_TENANT,
        [string]$Thumbprint = $env:SPM_CERT_THUMBPRINT
    )

    $conn = $Connection
    if (-not $conn) {
        $splat = @{ ClientId = $ClientId }
        if ($Thumbprint) {
            if (-not $Tenant) { throw 'Tenant est obligatoire avec un certificat.' }
            $splat.Thumbprint = $Thumbprint; $splat.Tenant = $Tenant
        }
        else { $splat.Interactive = $true }
        $conn = Connect-SPMSite @splat -Url $SiteUrl
    }

    # contentclass:STS_Site — les collections de sites. STS_Web ajouterait les
    # sous-sites, dont la migration ne se pilote pas de la même façon.
    $requete = 'contentclass:STS_Site'
    if ($Filter) {
        $propre = $Filter -replace '["\\]', ''
        $requete += " AND (Title:*$propre* OR Path:*$propre*)"
    }

    $resultats = Invoke-SPMWithRetry -Operation 'Submit-PnPSearchQuery/sites' -PassThruErrors -ScriptBlock {
        Submit-PnPSearchQuery -Query $requete -MaxResults $MaxResults `
            -SelectProperties 'Title', 'Path' -TrimDuplicates:$false `
            -Connection $conn -ErrorAction Stop
    }

    if (-not $resultats) {
        Write-SPMLog -Level WARNING -Operation 'Sites' -Message (
            'La recherche ne rend aucun site. Elle peut être indisponible sur ce locataire, ' +
            "ou l'index ne pas avoir encore vu vos sites : saisissez l'URL à la main."
        )
        return @()
    }

    $lignes = @()
    foreach ($r in @($resultats.ResultRows)) {
        # Une ligne de résultat est un dictionnaire : y accéder par propriété
        # échouerait en mode strict.
        $titre = $null; $chemin = $null
        try { $titre = $r['Title'] } catch { $titre = $null }
        try { $chemin = $r['Path'] } catch { $chemin = $null }
        if (-not $chemin) { continue }

        $lignes += [pscustomobject]@{
            Title = if ($titre) { "$titre" } else { '(sans titre)' }
            Url = "$chemin".TrimEnd('/')
        }
    }

    $uniques = @($lignes | Sort-Object Url -Unique | Sort-Object Title)

    Write-SPMLog -Level INFO -Operation 'Sites' -Message "$($uniques.Count) site(s) visible(s)$(if ($Filter) { " pour « $Filter »" })"

    return $uniques
}
