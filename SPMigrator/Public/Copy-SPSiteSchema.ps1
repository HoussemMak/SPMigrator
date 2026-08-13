function Copy-SPSiteSchema {
    <#
    .SYNOPSIS
        Recrée les bibliothèques de documents et leurs colonnes, une par une.

    .DESCRIPTION
        Voie de secours — et sur bien des tenants, voie principale — face à
        `Copy-SPSiteStructure`, qui repose sur `Invoke-PnPSiteTemplate`.

        Le moteur de provisionnement tente des opérations de niveau LOCATAIRE.
        Il échoue donc en « Access denied » sur un compte pourtant administrateur
        des deux sites, ce qui est exactement le cas observé en production. La
        création directe d'une bibliothèque et la recopie de son schéma de
        colonnes n'exigent, elles, que des droits de site — ceux dont dispose une
        équipe de migration.

        Trois différences de comportement, toutes délibérées :

          * NON DESTRUCTIF. Une bibliothèque déjà présente n'est jamais recréée,
            ni vidée. Seules les colonnes manquantes sont ajoutées.
          * PAS D'ARRÊT SUR REFUS. Une colonne refusée est journalisée et le
            traitement continue : perdre une bibliothèque entière parce qu'une
            colonne de taxonomie résiste n'a aucun sens.
          * VERSIONNAGE ALIGNÉ D'ABORD. Sans versionnage à destination,
            l'historique copié n'a nulle part où s'écrire — et on ne s'en aperçoit
            qu'après le transfert.

    .PARAMETER MatchUrl
        Crée la bibliothèque à l'URL de la source plutôt qu'à celle dérivée de
        son titre. `New-PnPList -Title 'Admin'` produit /Admin, alors que la
        source peut vivre à /Documents partages : les liens directs ne suivent
        pas. Écarté par défaut car l'URL visée peut déjà être occupée à
        destination — un conflit est alors signalé, pas contourné.

    .EXAMPLE
        Copy-SPSiteSchema -SourceSiteUrl https://contoso.sharepoint.com/sites/A `
                          -TargetSiteUrl https://contoso.sharepoint.com/sites/B

    .OUTPUTS
        Objet { Ok, Libraries, Created, Skipped, FieldsAdded, Problems }.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$SourceSiteUrl,
        [Parameter(Mandatory)][string]$TargetSiteUrl,
        [string[]]$IncludeLibrary,
        [string[]]$ExcludeLibrary,
        [switch]$MatchUrl,
        [string]$ClientId = $env:SPM_CLIENT_ID,
        [string]$Tenant = $env:SPM_TENANT,
        [string]$Thumbprint = $env:SPM_CERT_THUMBPRINT
    )

    if (-not $ClientId) {
        throw "ClientId est obligatoire. Définissez SPM_CLIENT_ID ou passez -ClientId."
    }

    $connectSplat = @{ ClientId = $ClientId }
    if ($Thumbprint) {
        if (-not $Tenant) { throw 'Tenant est obligatoire avec un certificat.' }
        $connectSplat.Thumbprint = $Thumbprint
        $connectSplat.Tenant = $Tenant
    }
    else { $connectSplat.Interactive = $true }

    $srcConn = Connect-SPMSite @connectSplat -Url $SourceSiteUrl
    $dstConn = Connect-SPMSite @connectSplat -Url $TargetSiteUrl

    $srcRoot = (Invoke-SPMWithRetry -Operation 'web/src' -ScriptBlock {
            Get-PnPWeb -Connection $srcConn -ErrorAction Stop
        }).ServerRelativeUrl.TrimEnd('/')

    $libs = @(Get-SPMSourceLibrary -Connection $srcConn -Include $IncludeLibrary -Exclude $ExcludeLibrary)

    Write-SPMLog -Level INFO -Operation 'Schema' -Message (
        "$($libs.Count) bibliothèque(s) à traiter de $SourceSiteUrl vers $TargetSiteUrl"
    )

    $rows = [System.Collections.Generic.List[object]]::new()
    $problems = [System.Collections.Generic.List[string]]::new()

    # Les titres déjà présents à destination, en UN appel. Interroger chaque
    # bibliothèque une par une pour savoir si elle existe faisait journaliser
    # une ERREUR par bibliothèque absente — « La liste X n'existe pas » — alors
    # que c'est précisément le cas nominal d'une création. Un opérateur voyait
    # sept erreurs rouges défiler pendant une exécution parfaitement réussie.
    $dstTitles = @(Invoke-SPMWithRetry -Operation 'lists/dst' -PassThruErrors -ScriptBlock {
            Get-PnPList -Connection $dstConn -ErrorAction Stop
        } | ForEach-Object { $_.Title })

    foreach ($lib in $libs) {
        $title = $lib.Title
        $row = [ordered]@{
            Library = $title; Action = 'inchangée'; FieldsAdded = 0
            Versioning = '-'; Url = '-'; Problems = @()
        }

        $existing = $null
        if ($title -in $dstTitles) {
            $existing = Invoke-SPMWithRetry -Operation "list/dst/$title" -PassThruErrors -ScriptBlock {
                Get-PnPList -Identity $title -Connection $dstConn -ErrorAction Stop
            }
        }

        # --------------------------------------------------------- création
        if (-not $existing) {
            if (-not $PSCmdlet.ShouldProcess("$TargetSiteUrl :: $title", 'Créer la bibliothèque')) {
                $row.Action = 'simulée'
                $rows.Add([pscustomobject]$row)
                continue
            }

            $newSplat = @{
                Title = $title; Template = 'DocumentLibrary'; OnQuickLaunch = $true
                Connection = $dstConn; ErrorAction = 'Stop'
            }

            if ($MatchUrl) {
                # L'URL d'une bibliothèque n'est pas son titre. « Admin » peut
                # vivre à /Documents partages : sans -Url, les liens directs
                # vers la source ne pointeront jamais vers la copie.
                $srcLibUrl = Get-SPMLibraryUrlSegment -Library $lib -WebRoot $srcRoot
                if ($srcLibUrl) { $newSplat.Url = $srcLibUrl }
            }

            try {
                Invoke-SPMWithRetry -Operation "New-PnPList/$title" -ScriptBlock {
                    New-PnPList @newSplat
                } | Out-Null
                $row.Action = 'créée'
                $row.Url = if ($newSplat.ContainsKey('Url')) { $newSplat.Url } else { '(dérivée du titre)' }
            }
            catch {
                $message = ($_.Exception.Message -split [char]10)[0]
                $row.Action = "ÉCHEC : $message"
                $problems.Add("$title : $message")
                $rows.Add([pscustomobject]$row)
                continue
            }

            $existing = Invoke-SPMWithRetry -Operation "list/dst2/$title" -PassThruErrors -ScriptBlock {
                Get-PnPList -Identity $title -Connection $dstConn -ErrorAction Stop
            }
        }

        # ------------------------------------------------------ versionnage
        if ($existing -and $lib.EnableVersioning -and $PSCmdlet.ShouldProcess("$title", 'Aligner le versionnage')) {
            try {
                $limite = [math]::Max(50, [int]$lib.MajorVersionLimit)
                Invoke-SPMWithRetry -Operation "Set-PnPList/$title" -ScriptBlock {
                    Set-PnPList -Identity $title -EnableVersioning $true -MajorVersions $limite `
                        -Connection $dstConn -ErrorAction Stop
                } | Out-Null
                $row.Versioning = "activé ($limite)"
            }
            catch {
                $row.Versioning = 'non appliqué'
                $problems.Add("$title : versionnage non appliqué — $(($_.Exception.Message -split [char]10)[0])")
            }
        }

        # --------------------------------------------------------- colonnes
        if ($existing) {
            $ajout = Copy-SPMLibraryField -LibraryTitle $title -SourceConnection $srcConn `
                -DestinationConnection $dstConn -WhatIf:$WhatIfPreference
            $row.FieldsAdded = $ajout.Added
            $row.Problems = $ajout.Problems
            foreach ($p in $ajout.Problems) { $problems.Add("$title : $p") }
        }

        $rows.Add([pscustomobject]$row)
        Write-SPMLog -Level INFO -Operation 'Schema' -Message (
            "$title — $($row.Action), $($row.FieldsAdded) colonne(s) ajoutée(s)"
        )
    }

    $created = @($rows | Where-Object Action -eq 'créée').Count
    $simulated = @($rows | Where-Object Action -eq 'simulée').Count
    $failed = @($rows | Where-Object { "$($_.Action)" -like 'ÉCHEC*' }).Count

    $result = [pscustomobject]@{
        Ok = ($failed -eq 0)
        Libraries = $rows.ToArray()
        Created = $created
        Simulated = $simulated
        Skipped = @($rows | Where-Object Action -eq 'inchangée').Count
        FieldsAdded = ($rows | Measure-Object FieldsAdded -Sum).Sum
        Problems = $problems.ToArray()
    }

    # Une simulation qui rapporte « 0 créée, 0 échec » se lit comme une
    # exécution sans effet. Elle doit dire ce qu'elle AURAIT fait, sinon elle ne
    # sert à rien — c'est le même travers qu'un bilan tout vert sur un transfert
    # qui n'a rien transféré.
    $resume = if ($simulated) {
        "Schéma SIMULÉ : $simulated bibliothèque(s) seraient créées. Aucune écriture."
    }
    else {
        "Schéma : $created créée(s), $($result.Skipped) déjà présente(s), " +
        "$($result.FieldsAdded) colonne(s) ajoutée(s), $failed échec(s)"
    }

    Write-SPMLog -Level $(if ($result.Ok) { 'SUCCESS' } else { 'WARNING' }) -Operation 'Schema' -Message $resume

    return $result
}
