<#
    Moteur de transfert.

    Remplace le cycle « download vers disque temporaire puis upload » par les
    travaux de copie serveur-à-serveur de SharePoint Online, exposés par
    Copy-PnPFile / Copy-PnPFolder.

    Ce que ces cmdlets apportent, et que l'ancien moteur ne pouvait pas offrir :
      * la copie s'exécute côté service : le contenu ne transite pas par le poste
      * l'historique des versions est conservé (d'où le switch -IgnoreVersionHistory
        qui sert à l'ignorer volontairement, preuve qu'il est préservé par défaut)
      * les dates et auteurs d'origine sont conservés par le service
      * -NoWait rend le travail asynchrone : on lance puis on suit

    Précision d'API : il s'agit de l'API de travaux de copie/déplacement
    serveur-side (CreateCopyJobs), celle qui sous-tend « Déplacer vers » /
    « Copier vers » dans l'interface. Elle est distincte de l'API de migration
    à conteneurs Azure utilisée par SPMT, qui n'est pas exposée par les cmdlets
    PnP. Pour un usage PowerShell, CreateCopyJobs est le meilleur mécanisme
    disponible et il est très largement supérieur au download/upload.
#>

function Get-SPMTransferSignature {
    <#
    .SYNOPSIS
        Calcule la signature d'une source pour le mode incrémental.

    .DESCRIPTION
        « Le fichier existe à destination » ne prouve pas qu'il est à jour.
        La signature combine taille et date de modification : si l'une change,
        l'unité est re-migrée.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [long]$SizeBytes = -1,
        [datetime]$LastModified = [datetime]::MinValue,
        [int]$ItemCount = -1
    )

    $parts = @(
        if ($SizeBytes -ge 0) { "s=$SizeBytes" } else { 's=?' }
        if ($LastModified -gt [datetime]::MinValue) { "m=$($LastModified.ToUniversalTime().ToString('yyyyMMddHHmmss'))" } else { 'm=?' }
        if ($ItemCount -ge 0) { "n=$ItemCount" } else { 'n=?' }
    )
    $parts -join '|'
}

function Invoke-SPMCopyJob {
    <#
    .SYNOPSIS
        Lance un travail de copie serveur-à-serveur pour un dossier ou un fichier.

    .PARAMETER SourceUrl
        URL serveur-relative de la source SharePoint (ignorée si -LocalPath est fourni).

    .PARAMETER LocalPath
        Chemin local (partage de fichiers) à téléverser. Uniquement pour les dossiers.

    .PARAMETER TargetUrl
        URL serveur-relative du dossier de destination.

    .PARAMETER PreserveVersions
        Conserve l'historique des versions (défaut : $true).

    .PARAMETER NoWait
        Retourne dès la soumission du travail au lieu d'attendre sa fin.

    .OUTPUTS
        Objet décrivant l'issue : Success, JobId, Duration, Error.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject])]
    param(
        [string]$SourceUrl,
        [string]$LocalPath,
        [Parameter(Mandatory)][string]$TargetUrl,
        [ValidateSet('Folder', 'File')][string]$Kind = 'Folder',
        [bool]$PreserveVersions = $true,
        [switch]$Overwrite,
        [switch]$Recurse,
        [switch]$AllowSchemaMismatch,
        [switch]$NoWait,
        $Connection
    )

    if (-not $SourceUrl -and -not $LocalPath) {
        throw 'Invoke-SPMCopyJob : fournissez -SourceUrl ou -LocalPath.'
    }
    if ($LocalPath -and $Kind -eq 'File') {
        throw 'Invoke-SPMCopyJob : -LocalPath ne s''applique qu''aux dossiers (Copy-PnPFolder).'
    }

    $describe = if ($LocalPath) { "$LocalPath -> $TargetUrl" } else { "$SourceUrl -> $TargetUrl" }

    if (-not $PSCmdlet.ShouldProcess($describe, "Copier ($Kind)")) {
        return [pscustomobject]@{
            Success = $true
            Simulated = $true
            JobId = $null
            Duration = [timespan]::Zero
            Source = $SourceUrl ? $SourceUrl : $LocalPath
            Target = $TargetUrl
            Error = $null
        }
    }

    $splat = @{
        TargetUrl = $TargetUrl
        ErrorAction = 'Stop'
    }
    if ($LocalPath) { $splat.LocalPath = $LocalPath } else { $splat.SourceUrl = $SourceUrl }
    if ($Overwrite) { $splat.Overwrite = $true }
    if ($AllowSchemaMismatch) { $splat.AllowSchemaMismatch = $true }
    if ($NoWait) { $splat.NoWait = $true }
    if ($Connection) { $splat.Connection = $Connection }

    # Le switch est inversé : on le pose seulement pour NE PAS garder les versions.
    if (-not $PreserveVersions) { $splat.IgnoreVersionHistory = $true }

    if ($Kind -eq 'Folder' -and $Recurse) { $splat.Recurse = $true }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $result = Invoke-SPMWithRetry -Operation "Copy-Pnp$Kind" -ScriptBlock {
            if ($Kind -eq 'Folder') { Copy-PnPFolder @splat } else { Copy-PnPFile @splat }
        }
        $sw.Stop()

        $jobId = $null
        if ($result) {
            $idProp = $result.PSObject.Properties['JobId']
            if ($idProp) { $jobId = [string]$idProp.Value }
            elseif ($result -is [string]) { $jobId = $result }
        }

        Write-SPMLog -Level SUCCESS -Operation 'Transfer' -Message "Copie soumise : $describe" -Data @{
            kind = $Kind
            durationMs = $sw.ElapsedMilliseconds
            jobId = $jobId
            preserveVersions = $PreserveVersions
            async = [bool]$NoWait
        }

        return [pscustomobject]@{
            Success = $true
            Simulated = $false
            JobId = $jobId
            Duration = $sw.Elapsed
            Source = $SourceUrl ? $SourceUrl : $LocalPath
            Target = $TargetUrl
            Error = $null
        }
    }
    catch {
        $sw.Stop()
        Write-SPMLog -Level ERROR -Operation 'Transfer' -Message "Échec de la copie : $describe - $($_.Exception.Message)" -Data @{
            kind = $Kind
            durationMs = $sw.ElapsedMilliseconds
        }

        return [pscustomobject]@{
            Success = $false
            Simulated = $false
            JobId = $null
            Duration = $sw.Elapsed
            Source = $SourceUrl ? $SourceUrl : $LocalPath
            Target = $TargetUrl
            Error = $_.Exception.Message
        }
    }
}

function Get-SPMFolderInventory {
    <#
    .SYNOPSIS
        Énumère récursivement un dossier SharePoint pour l'inventaire et le pré-vol.

    .DESCRIPTION
        Utilise Get-PnPFolderItem, qui pagine côté serveur, plutôt que
        Get-PnPListItem suivi d'un filtrage client.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$FolderUrl,
        $Connection,
        [int]$MaxDepth = 0,
        [int]$CurrentDepth = 0
    )

    # -FolderSiteRelativeUrl attend un chemin relatif AU SITE (« Documents/2026 »),
    # pas au serveur (« /sites/X/Documents/2026 »). Passer la seconde forme ne
    # leve aucune erreur : la cmdlet retourne simplement zero element, ce qui
    # se lit comme « dossier vide » et fait echouer la migration en silence.
    $siteRelative = $FolderUrl
    if ($siteRelative.StartsWith('/')) {
        $webSplat = @{ ErrorAction = 'Stop' }
        if ($Connection) { $webSplat.Connection = $Connection }
        $webRoot = (Invoke-SPMWithRetry -Operation 'Get-PnPWeb/inventory' -ScriptBlock {
                Get-PnPWeb @webSplat
            }).ServerRelativeUrl.TrimEnd('/')

        if ($webRoot -and $siteRelative.StartsWith($webRoot, [StringComparison]::OrdinalIgnoreCase)) {
            $siteRelative = $siteRelative.Substring($webRoot.Length)
        }
        $siteRelative = $siteRelative.TrimStart('/')
    }

    $splat = @{ FolderSiteRelativeUrl = $siteRelative; ErrorAction = 'Stop' }
    if ($Connection) { $splat.Connection = $Connection }

    $items = Invoke-SPMWithRetry -Operation 'Get-PnPFolderItem' -PassThruErrors -ScriptBlock {
        Get-PnPFolderItem @splat
    }

    if (-not $items) { return }

    foreach ($item in $items) {
        $isFolder = $item.PSObject.Properties['Folders'] -or
        ($item.PSObject.Properties['TypedObject'] -and "$($item.TypedObject)" -match 'Folder')

        $name = $item.Name
        $size = 0
        $modified = [datetime]::MinValue

        $lengthProp = $item.PSObject.Properties['Length']
        if ($lengthProp -and $null -ne $lengthProp.Value) { $size = [long]$lengthProp.Value }

        $modProp = $item.PSObject.Properties['TimeLastModified']
        if ($modProp -and $null -ne $modProp.Value) { $modified = [datetime]$modProp.Value }

        [pscustomobject]@{
            Name = $name
            ServerRelativeUrl = $item.ServerRelativeUrl
            IsFolder = [bool]$isFolder
            SizeBytes = $size
            LastModified = $modified
            Depth = $CurrentDepth
        }

        if ($isFolder -and ($MaxDepth -le 0 -or $CurrentDepth -lt $MaxDepth)) {
            Get-SPMFolderInventory -FolderUrl $item.ServerRelativeUrl -Connection $Connection `
                -MaxDepth $MaxDepth -CurrentDepth ($CurrentDepth + 1)
        }
    }
}
