function Copy-SPMigrationPermission {
    <#
    .SYNOPSIS
        Reporte les permissions uniques de la source vers la destination.

    .DESCRIPTION
        Les travaux de copie serveur-à-serveur ne transportent pas les
        attributions de rôles : un élément dont l'héritage était rompu à la
        source hérite du parent à destination. Cette commande relit les
        permissions explicites côté source et les rejoue côté destination.

        Deux garde-fous :
          * les identités sont traduites par la table de correspondance
            (`-IdentityMapPath`) ; sans table, on suppose une migration
            intra-tenant où les principaux sont identiques ;
          * toute identité non résolue est **rapportée**, jamais ignorée en
            silence — une permission perdue sans bruit est le pire résultat
            possible pour une migration.

    .PARAMETER SourceListUrl
        URL serveur-relative de la bibliothèque source.

    .PARAMETER TargetListUrl
        URL serveur-relative de la bibliothèque de destination.

    .PARAMETER IdentityMapPath
        CSV à deux colonnes SourceLogin,TargetLogin.

    .PARAMETER ClientId
        ClientId de l'application Entra ID.

    .EXAMPLE
        Copy-SPMigrationPermission `
            -SourceSiteUrl https://contoso.sharepoint.com/sites/A `
            -TargetSiteUrl https://contoso.sharepoint.com/sites/B `
            -SourceList 'Documents' -TargetList 'Documents' `
            -IdentityMapPath ./mappings/users.csv -WhatIf

    .OUTPUTS
        Objet { Processed, Applied, Skipped, Unmapped, Failures }.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$SourceSiteUrl,
        [Parameter(Mandatory)][string]$TargetSiteUrl,
        [Parameter(Mandatory)][string]$SourceList,
        [Parameter(Mandatory)][string]$TargetList,

        [string]$IdentityMapPath,
        [string]$ClientId = $env:SPM_CLIENT_ID,
        [string]$Tenant = $env:SPM_TENANT,
        [string]$Thumbprint = $env:SPM_CERT_THUMBPRINT,

        # Rompt l'héritage à destination avant d'appliquer les rôles.
        [switch]$BreakInheritance,

        # Refuse d'appliquer une permission dont l'identité n'est pas mappée.
        [switch]$StrictIdentityMapping
    )

    if ($IdentityMapPath) {
        Import-SPMIdentityMap -Path $IdentityMapPath | Out-Null
    }
    else {
        Clear-SPMIdentityMap
        Write-SPMLog -Level WARNING -Operation 'Permissions' -Message (
            'Aucune table de correspondance : les identités source sont réutilisées telles quelles. ' +
            'À ne faire que pour une migration au sein du même tenant.'
        )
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

    Write-SPMLog -Level INFO -Operation 'Permissions' -Message "Lecture des permissions de '$SourceList' sur $SourceSiteUrl"

    # Seuls les éléments dont l'héritage est rompu portent des permissions propres.
    $items = Invoke-SPMWithRetry -Operation 'Get-PnPListItem/perms' -ScriptBlock {
        Get-PnPListItem -List $SourceList -PageSize 500 -Fields 'FileLeafRef', 'FileRef', 'HasUniqueRoleAssignments' `
            -Connection $srcConn -ErrorAction Stop
    }

    $unique = @($items | Where-Object {
            $prop = $_.FieldValues['HasUniqueRoleAssignments']
            $prop -eq $true
        })

    Write-SPMLog -Level INFO -Operation 'Permissions' -Message (
        "$($unique.Count) élément(s) avec permissions uniques sur $(@($items).Count) au total"
    )

    $processed = 0
    $applied = 0
    $skipped = 0
    $failures = [System.Collections.Generic.List[object]]::new()

    foreach ($item in $unique) {
        $processed++
        $leaf = $item.FieldValues['FileLeafRef']

        $perms = Invoke-SPMWithRetry -Operation 'Get-PnPListItemPermission' -PassThruErrors -ScriptBlock {
            Get-PnPListItemPermission -List $SourceList -Identity $item.Id -Connection $srcConn -ErrorAction Stop
        }
        if (-not $perms) { $skipped++; continue }

        # Retrouver l'élément homologue à destination par son nom de feuille
        $targetItem = Get-SPMListItemByPath -List $TargetList -LeafName $leaf -Connection $dstConn
        if (-not $targetItem) {
            $failures.Add([pscustomobject]@{ Item = $leaf; Error = 'Élément absent à destination' })
            continue
        }

        foreach ($entry in @($perms)) {
            $principal = $entry.PSObject.Properties['PrincipalName']
            $roles = $entry.PSObject.Properties['Permissions']
            if (-not $principal -or -not $roles) { continue }

            $target = Resolve-SPMIdentity -LoginName ([string]$principal.Value) -RequireMapping:$StrictIdentityMapping
            if (-not $target) {
                $skipped++
                Write-SPMLog -Level WARNING -Operation 'Permissions' -Message (
                    "Identité non résolue, permission non appliquée sur '$leaf' : $($principal.Value)"
                )
                continue
            }

            foreach ($role in @($roles.Value)) {
                $roleName = "$role"
                if (-not $roleName) { continue }

                $describe = "$leaf : $target -> $roleName"
                if (-not $PSCmdlet.ShouldProcess($describe, 'Appliquer la permission')) { continue }

                try {
                    $splat = @{
                        List        = $TargetList
                        Identity    = $targetItem.Id
                        User        = $target
                        AddRole     = $roleName
                        Connection  = $dstConn
                        ErrorAction = 'Stop'
                    }
                    if ($BreakInheritance) { $splat.InheritPermissions = $false }

                    Invoke-SPMWithRetry -Operation 'Set-PnPListItemPermission' -ScriptBlock {
                        Set-PnPListItemPermission @splat
                    } | Out-Null

                    $applied++
                }
                catch {
                    $failures.Add([pscustomobject]@{ Item = $leaf; Principal = $target; Role = $roleName; Error = $_.Exception.Message })
                }
            }
        }
    }

    $unmapped = Get-SPMUnmappedIdentity

    Write-SPMLog -Level $(if ($failures.Count -or $unmapped.Count) { 'WARNING' } else { 'SUCCESS' }) `
        -Operation 'Permissions' -Message (
        "Permissions : $applied appliquée(s), $skipped ignorée(s), $($failures.Count) échec(s), " +
        "$($unmapped.Count) identité(s) non mappée(s)"
    ) -Data @{
        processed = $processed
        applied   = $applied
        skipped   = $skipped
        failures  = $failures.Count
        unmapped  = $unmapped.Count
    }

    if ($unmapped.Count -gt 0) {
        Write-SPMLog -Level WARNING -Operation 'Permissions' -Message (
            "Identités sans correspondance : $($unmapped -join ', ')"
        )
    }

    [pscustomobject]@{
        Processed = $processed
        Applied   = $applied
        Skipped   = $skipped
        Unmapped  = $unmapped
        Failures  = $failures.ToArray()
    }
}
