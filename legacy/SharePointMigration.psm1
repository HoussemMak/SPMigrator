# SharePoint Migration Module - Final Version
# Handles all migration tasks with performance improvements and clean display

# Configuration - Increased timeouts to handle large files
$script:MaxRetries = 3
$script:TimeoutSeconds = 600  # Increased to 10 minutes
$script:RetryDelay = 5

# Performance tracking
$script:PerformanceStats = @{
    StartTime = $null
    EndTime = $null
    TotalFiles = 0
    FilesProcessed = 0
    FilesSkipped = 0
    FilesFailed = 0
    TotalFolders = 0
    FoldersProcessed = 0
    TotalBytes = 0
    BytesProcessed = 0
}

# Function to safely decode SharePoint URL segments
function Safe-UrlDecode {
    param([string]$EncodedString)
    
    if ([string]::IsNullOrEmpty($EncodedString)) {
        return $EncodedString
    }
    
    try {
        $temp = $EncodedString -replace '\+', '___PLUS___'
        $decoded = [System.Web.HttpUtility]::UrlDecode($temp)
        $result = $decoded -replace '___PLUS___', '+'
        return $result
    }
    catch {
        return $EncodedString
    }
}

# Initialize performance tracking
function Initialize-PerformanceTracking {
    param([string]$LogPath)
    
    $script:PerformanceStats.StartTime = Get-Date
    $script:PerformanceStats.FilesProcessed = 0
    $script:PerformanceStats.FilesSkipped = 0
    $script:PerformanceStats.FilesFailed = 0
    $script:PerformanceStats.FoldersProcessed = 0
    $script:PerformanceStats.BytesProcessed = 0
    
    Write-Log -Message "Performance tracking initialized" -ForegroundColor Green -LogPath $LogPath
}

# Report performance statistics with accurate counts from log analysis
function Report-PerformanceStatistics {
    param([string]$LogPath)
    
    $script:PerformanceStats.EndTime = Get-Date
    $duration = $script:PerformanceStats.EndTime - $script:PerformanceStats.StartTime
    
    # Analyze log file to get accurate statistics
    try {
        $logContent = Get-Content $LogPath -ErrorAction SilentlyContinue
        $fileOperations = $logContent | Where-Object { $_ -like "*FILE_OPERATION*" }
        $folderOperations = $logContent | Where-Object { $_ -like "*FOLDER_OPERATION*" }
        
        $actualStats = @{
            FilesProcessed = 0
            FilesSkipped = 0
            FilesFailed = 0
            MetadataOperations = 0
            FoldersProcessed = 0
            FolderMetadataOperations = 0
        }
        
        foreach ($line in $fileOperations) {
            if ($line -like "*UPLOAD*" -and $line -like "*SUCCESS*") {
                $actualStats.FilesProcessed++
            }
            elseif ($line -like "*DUPLICATE_CHECK*" -and $line -like "*SKIPPED*") {
                $actualStats.FilesSkipped++
            }
            elseif ($line -like "*COPY_FAILED*" -or ($_ -like "*UPLOAD*" -and $_ -like "*FAILED*")) {
                $actualStats.FilesFailed++
            }
            elseif ($line -like "*METADATA_GET*" -and $line -like "*SUCCESS*") {
                $actualStats.MetadataOperations++
            }
        }
        
        foreach ($line in $folderOperations) {
            if ($line -like "*CREATE*" -and ($line -like "*SUCCESS*" -or $line -like "*SKIPPED*")) {
                $actualStats.FoldersProcessed++
            }
            elseif ($line -like "*METADATA_GET*" -and $line -like "*SUCCESS*") {
                $actualStats.FolderMetadataOperations++
            }
        }
        
        Write-Log -Message "=== MIGRATION PERFORMANCE REPORT ===" -ForegroundColor Cyan -LogPath $LogPath
        Write-Log -Message "Duration: $($duration.TotalMinutes.ToString('N2')) minutes" -ForegroundColor Yellow -LogPath $LogPath
        Write-Log -Message "Files Processed (Copied): $($actualStats.FilesProcessed)" -ForegroundColor Green -LogPath $LogPath
        Write-Log -Message "Files Skipped (Duplicates): $($actualStats.FilesSkipped)" -ForegroundColor Yellow -LogPath $LogPath
        Write-Log -Message "Files Failed: $($actualStats.FilesFailed)" -ForegroundColor Red -LogPath $LogPath
        Write-Log -Message "File Metadata Operations: $($actualStats.MetadataOperations)" -ForegroundColor Blue -LogPath $LogPath
        Write-Log -Message "Folders Processed: $($actualStats.FoldersProcessed)" -ForegroundColor Cyan -LogPath $LogPath
        Write-Log -Message "Folder Metadata Operations: $($actualStats.FolderMetadataOperations)" -ForegroundColor Blue -LogPath $LogPath
        Write-Log -Message "Note: These statistics are calculated from actual log analysis for accuracy" -ForegroundColor Gray -LogPath $LogPath
        
        $totalFiles = $actualStats.FilesProcessed + $actualStats.FilesSkipped + $actualStats.FilesFailed
        
        if ($totalFiles -gt 0) {
            $avgTime = $duration.TotalSeconds / $totalFiles
            Write-Log -Message "Average time per file: $($avgTime.ToString('N2')) seconds" -ForegroundColor White -LogPath $LogPath
            
            $successRate = ($actualStats.FilesProcessed / $totalFiles * 100).ToString('N1')
            $skipRate = ($actualStats.FilesSkipped / $totalFiles * 100).ToString('N1')
            
            Write-Log -Message "Copy Success Rate: $successRate%" -ForegroundColor Green -LogPath $LogPath
            Write-Log -Message "Skip Rate (Duplicates): $skipRate%" -ForegroundColor Yellow -LogPath $LogPath
        }
        
        if ($actualStats.FoldersProcessed -gt 0) {
            $avgTimePerFolder = $duration.TotalSeconds / $actualStats.FoldersProcessed
            Write-Log -Message "Average time per folder: $($avgTimePerFolder.ToString('N2')) seconds" -ForegroundColor White -LogPath $LogPath
        }
        
    }
    catch {
        # Fallback to original stats if log analysis fails
        Write-Log -Message "=== MIGRATION PERFORMANCE REPORT ===" -ForegroundColor Cyan -LogPath $LogPath
        Write-Log -Message "Duration: $($duration.TotalMinutes.ToString('N2')) minutes" -ForegroundColor Yellow -LogPath $LogPath
        Write-Log -Message "Note: Run log analysis for detailed statistics" -ForegroundColor Yellow -LogPath $LogPath
    }
}

# Enhanced logging function with color coding
function Write-Log {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Message,
        [ConsoleColor]$ForegroundColor = "White",
        [string]$LogPath,
        [string]$LogType = "INFO"
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss.fff"
    
    # Add color indicators to log message based on operation type
    $colorIndicator = switch ($LogType) {
        "SKIP" { "🟡" }        # Yellow circle for skipped files
        "METADATA" { "🔵" }    # Blue circle for metadata operations
        "SUCCESS" { "🟢" }     # Green circle for successful operations
        "ERROR" { "🔴" }       # Red circle for errors
        "FOLDER" { "📁" }      # Folder icon for folder operations
        "FILE" { "📄" }        # File icon for file operations
        default { "ℹ️" }       # Info icon for general info
    }
    
    $logMessage = "[$timestamp] [$LogType] $colorIndicator $Message"
    
    # Only write to console if message is not empty and not a detailed log
    if (-not [string]::IsNullOrWhiteSpace($Message) -and $LogType -ne "DETAIL") {
        Write-Host $logMessage -ForegroundColor $ForegroundColor
    }
    
    # Always write to log file with color indicators using file locking
    if ($LogPath) {
        $maxRetries = 5
        $retryCount = 0
        $written = $false
        
        while (-not $written -and $retryCount -lt $maxRetries) {
            try {
                # Use mutex for thread-safe file writing
                $mutexName = "SharePointMigrationLog_" + [System.IO.Path]::GetFileNameWithoutExtension($LogPath)
                $mutex = New-Object System.Threading.Mutex($false, $mutexName)
                
                if ($mutex.WaitOne(1000)) {
                    # Wait up to 1 second
                    try {
                        Add-Content -Path $LogPath -Value $logMessage -ErrorAction Stop
                        $written = $true
                    }
                    finally {
                        $mutex.ReleaseMutex()
                    }
                }
                else {
                    $retryCount++
                    Start-Sleep -Milliseconds (50 * $retryCount)  # Exponential backoff
                }
            }
            catch {
                $retryCount++
                if ($retryCount -ge $maxRetries) {
                    # Fallback: try direct write without mutex
                    try {
                        Add-Content -Path $LogPath -Value $logMessage -ErrorAction SilentlyContinue
                    }
                    catch {
                        # Silent failure - don't break the migration for logging issues
                    }
                    $written = $true
                }
                else {
                    Start-Sleep -Milliseconds (50 * $retryCount)
                }
            }
            finally {
                if ($mutex) {
                    $mutex.Dispose()
                }
            }
        }
    }
}

# Enhanced file operation logging with color coding
function Write-FileLog {
    param(
        [string]$Operation,
        [string]$FileName,
        [string]$SourcePath,
        [string]$DestinationPath,
        [string]$Status,
        [string]$Details = "",
        [string]$LogPath
    )
    
    # Determine log type and color based on operation and status
    $logType = switch ($Operation) {
        "METADATA_GET" { "METADATA" }
        "METADATA_SET" { "METADATA" }
        "METADATA_VERIFY" { "METADATA" }
        "DUPLICATE_CHECK" { 
            if ($Status -eq "SKIPPED") { "SKIP" } else { "FILE" }
        }
        "UPLOAD" {
            if ($Status -eq "SUCCESS") { "SUCCESS" } else { "FILE" }
        }
        "COPY_FAILED" { "ERROR" }
        default { "FILE" }
    }
    
    $logEntry = "FILE_OPERATION: $Operation | FILE: $FileName | SOURCE: $SourcePath | DESTINATION: $DestinationPath | STATUS: $Status"
    if ($Details) {
        $logEntry += " | DETAILS: $Details"
    }
    
    Write-Log -Message $logEntry -LogPath $LogPath -LogType $logType
}

# Enhanced folder operation logging with color coding
function Write-FolderLog {
    param(
        [string]$Operation,
        [string]$FolderName,
        [string]$FolderPath,
        [string]$Status,
        [string]$Details = "",
        [string]$LogPath
    )
    
    # Determine log type based on operation and status
    $logType = switch ($Operation) {
        "METADATA_GET" { "METADATA" }
        "METADATA_SET" { "METADATA" }
        "CREATE" {
            if ($Status -eq "SUCCESS") { "SUCCESS" } else { "FOLDER" }
        }
        "SKIPPED" { "SKIP" }
        default { "FOLDER" }
    }
    
    $logEntry = "FOLDER_OPERATION: $Operation | FOLDER: $FolderName | PATH: $FolderPath | STATUS: $Status"
    if ($Details) {
        $logEntry += " | DETAILS: $Details"
    }
    
    Write-Log -Message $logEntry -LogPath $LogPath -LogType $logType
}

# Site connection logging
function Write-SiteLog {
    param(
        [string]$Operation,
        [string]$SiteUrl,
        [string]$Status,
        [string]$Details = "",
        [string]$LogPath
    )
    
    $logEntry = "SITE_OPERATION: $Operation | SITE: $SiteUrl | STATUS: $Status"
    if ($Details) {
        $logEntry += " | DETAILS: $Details"
    }
    
    Write-Log -Message $logEntry -LogPath $LogPath -LogType "DETAIL"
}

# Configure PnP timeout and suppress warnings
function Set-PnPTimeout {
    param([int]$TimeoutSeconds = 600)
    
    try {
        $connection = Get-PnPConnection -ErrorAction SilentlyContinue
        if ($connection -and $connection.Context) {
            # Set timeout to 10 minutes for large files
            $connection.Context.RequestTimeout = $TimeoutSeconds * 1000
            $connection.Context.PendingRequest.Timeout = $TimeoutSeconds * 1000
        }
        
        # Also configure .NET HTTP client timeouts
        [System.Net.ServicePointManager]::MaxServicePointIdleTime = $TimeoutSeconds * 1000
        
    }
    catch {
        # Silently ignore timeout configuration errors
    }
}

# Connect to SharePoint with detailed logging
function Connect-SharePointSite {
    param(
        [string]$SiteUrl,
        [string]$ClientId,
        [string]$LogPath
    )
    
    try {
        # Suppress all warnings during connection
        $WarningPreference = 'SilentlyContinue'
        $ProgressPreference = 'SilentlyContinue'
        
        Write-SiteLog -Operation "CONNECT" -SiteUrl $SiteUrl -Status "ATTEMPTING" -LogPath $LogPath
        
        # Use PersistLogin to avoid repeated authentication prompts
        Connect-PnPOnline -Url $SiteUrl -Interactive -ClientId $ClientId -PersistLogin -WarningAction SilentlyContinue 2>$null
        Set-PnPTimeout -TimeoutSeconds $script:TimeoutSeconds
        
        Write-SiteLog -Operation "CONNECT" -SiteUrl $SiteUrl -Status "SUCCESS" -Details "Using persisted login token" -LogPath $LogPath
        Write-Log -Message "Connected to: $SiteUrl (using persisted token)" -ForegroundColor Green -LogPath $LogPath
        return $true
    }
    catch {
        Write-SiteLog -Operation "CONNECT" -SiteUrl $SiteUrl -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
        Write-Log -Message "Failed to connect to: $SiteUrl - $($_.Exception.Message)" -ForegroundColor Red -LogPath $LogPath
        return $false
    }
}

# Parse SharePoint folder path
function Parse-SharePointPath {
    param([string]$FolderPath)
    
    try {
        $uri = [System.Uri]$FolderPath
        $segments = $uri.AbsolutePath.Split('/') | Where-Object { $_ -ne '' }
        
        $sitesIndex = [array]::IndexOf($segments, 'sites')
        if ($sitesIndex -eq -1) { throw "Invalid SharePoint URL" }
        
        $siteName = $segments[$sitesIndex + 1]
        $siteUrl = "$($uri.Scheme)://$($uri.Host)/sites/$siteName"
        $libraryName = Safe-UrlDecode $segments[$sitesIndex + 2]
        
        $folderPath = ""
        if ($segments.Count -gt ($sitesIndex + 3)) {
            $folderSegments = $segments[($sitesIndex + 3)..($segments.Count - 1)]
            $folderPath = ($folderSegments | ForEach-Object { Safe-UrlDecode $_ }) -join '/'
        }
        
        return @{
            SiteURL = $siteUrl
            LibraryName = $libraryName
            FolderPath = $folderPath
        }
    }
    catch {
        throw "Error parsing SharePoint path: $($_.Exception.Message)"
    }
}

# Get folder contents with detailed logging
function Get-FolderContents {
    param(
        [string]$FolderUrl,
        [string]$LogPath,
        [string]$RelativePath = ""
    )
    
    $folders = @()
    $files = @()
    
    try {
        Write-FolderLog -Operation "ENUMERATE" -FolderName (Split-Path $FolderUrl -Leaf) -FolderPath $FolderUrl -Status "ATTEMPTING" -LogPath $LogPath
        
        $folder = Get-PnPFolder -Url $FolderUrl -Includes Files, Folders -ErrorAction Stop
        
        Write-FolderLog -Operation "ENUMERATE" -FolderName (Split-Path $FolderUrl -Leaf) -FolderPath $FolderUrl -Status "SUCCESS" -Details "Found $($folder.Files.Count) files, $($folder.Folders.Count) subfolders" -LogPath $LogPath
        
        # Process files in current folder
        foreach ($file in $folder.Files) {
            $fileSizeMB = [Math]::Round($file.Length / 1MB, 2)
            Write-FileLog -Operation "DISCOVERED" -FileName $file.Name -SourcePath $file.ServerRelativeUrl -DestinationPath "PENDING" -Status "FOUND" -Details "Size: $fileSizeMB MB, Modified: $($file.TimeLastModified)" -LogPath $LogPath
            
            $files += @{
                Name = $file.Name
                ServerRelativeUrl = $file.ServerRelativeUrl
                RelativeFolder = $RelativePath
                Size = $file.Length
                Modified = $file.TimeLastModified
            }
        }
        
        # Process subfolders recursively
        foreach ($subFolder in $folder.Folders) {
            if ($subFolder.Name -notin @("Forms", "Attachments", "_vti_cnf")) {
                $subRelativePath = if ($RelativePath) { "$RelativePath/$($subFolder.Name)" } else { $subFolder.Name }
                
                Write-FolderLog -Operation "DISCOVERED" -FolderName $subFolder.Name -FolderPath $subFolder.ServerRelativeUrl -Status "FOUND" -Details "Relative path: $subRelativePath" -LogPath $LogPath
                
                $folders += @{
                    Path = $subRelativePath
                    ServerRelativeUrl = $subFolder.ServerRelativeUrl
                }
                
                # Recursively get subfolder contents
                try {
                    $subResults = Get-FolderContents -FolderUrl $subFolder.ServerRelativeUrl -LogPath $LogPath -RelativePath $subRelativePath
                    $folders += $subResults.Folders
                    $files += $subResults.Files
                }
                catch {
                    Write-FolderLog -Operation "ENUMERATE" -FolderName $subFolder.Name -FolderPath $subFolder.ServerRelativeUrl -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
                    Write-Log -Message "Warning: Cannot access subfolder $($subFolder.Name)" -ForegroundColor Yellow -LogPath $LogPath
                }
            }
            else {
                Write-FolderLog -Operation "SKIPPED" -FolderName $subFolder.Name -FolderPath $subFolder.ServerRelativeUrl -Status "SYSTEM_FOLDER" -Details "Skipped system folder" -LogPath $LogPath
            }
        }
        
    }
    catch {
        Write-FolderLog -Operation "ENUMERATE" -FolderName (Split-Path $FolderUrl -Leaf) -FolderPath $FolderUrl -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
        Write-Log -Message "Error accessing folder $FolderUrl : $($_.Exception.Message)" -ForegroundColor Red -LogPath $LogPath
        throw
    }
    
    return @{
        Folders = $folders
        Files = $files
    }
}

# Get comprehensive file metadata
# Get comprehensive file metadata
#
# CORRECTION v2.1 : la version precedente parcourait une liste de champs DEVINEE
# en dur ("Description","Category","Status","Priority","Tags",...). Toute colonne
# personnalisee absente de cette liste etait silencieusement perdue.
# On lit desormais le schema reel de la bibliotheque.
function Get-FileMetadata {
    param(
        [string]$FileUrl,
        [string]$LogPath,
        [string]$ListTitle
    )

    try {
        $item = Get-PnPFile -Url $FileUrl -AsListItem -ErrorAction Stop
        $metadata = @{}

        # Champs a ne jamais recopier : calcules, internes, ou reconstruits par
        # la destination. Created/Modified/Author/Editor sont volontairement
        # ABSENTS de cette liste : ils constituent l'authorship a preserver.
        $excluded = @(
            'ID', 'GUID', 'UniqueId', 'FileRef', 'FileDirRef', 'FileLeafRef',
            'FSObjType', 'ServerUrl', 'EncodedAbsUrl', 'BaseName', 'FileSizeDisplay',
            'File_x0020_Size', 'File_x0020_Type', 'HTML_x0020_File_x0020_Type',
            'ContentTypeId', 'ContentType', 'owshiddenversion', 'WorkflowVersion',
            '_UIVersion', '_UIVersionString', '_Level', '_IsCurrentVersion',
            'ItemChildCount', 'FolderChildCount', 'ScopeId', 'ProgId',
            'SortBehavior', 'MetaInfo', 'CheckedOutUserId', 'CheckedOutTitle',
            'IsCheckedoutToLocal', 'Last_x0020_Modified', 'Created_x0020_Date',
            'SyncClientId', 'ParentUniqueId', 'StreamHash', 'AccessPolicy',
            '_ShortcutUrl', '_ShortcutSiteId', '_ShortcutWebId', '_ShortcutUniqueId',
            'PrincipalCount', 'NoExecute', 'OriginatorId', 'ComplianceAssetId',
            'AppAuthor', 'AppEditor', 'SMTotalSize', 'SMLastModifiedDate',
            'SMTotalFileStreamSize', 'SMTotalFileCount', 'A2ODMountCount'
        )

        # Champs en lecture seule cote schema (calcules) : detectes dynamiquement
        $readOnly = @{}
        if ($ListTitle) {
            try {
                foreach ($f in (Get-PnPField -List $ListTitle -ErrorAction Stop)) {
                    if ($f.ReadOnlyField -or $f.Hidden) { $readOnly[$f.InternalName] = $true }
                }
            }
            catch {
                Write-Log -Message "Schema de '$ListTitle' illisible, filtrage par liste d'exclusion uniquement" -ForegroundColor Yellow -LogPath $LogPath
            }
        }

        foreach ($key in $item.FieldValues.Keys) {
            if ($key -in $excluded) { continue }
            if ($readOnly.ContainsKey($key) -and $key -notin @('Created', 'Modified', 'Author', 'Editor')) { continue }

            $value = $item.FieldValues[$key]
            if ($null -eq $value) { continue }

            $typeName = $value.GetType().Name
            switch ($typeName) {
                'FieldLookupValue' { $metadata[$key] = $value.LookupValue }
                'FieldUserValue' { $metadata[$key] = $value.Email }
                'FieldUrlValue' { $metadata[$key] = $value.Url }
                'TaxonomyFieldValue' { $metadata[$key] = "-1;#$($value.Label)|$($value.TermGuid)" }
                default {
                    if ($value -is [System.Array]) { $metadata[$key] = $value -join '; ' }
                    else { $metadata[$key] = $value }
                }
            }
        }

        Write-FileLog -Operation "METADATA_GET" -FileName (Split-Path $FileUrl -Leaf) -SourcePath $FileUrl -DestinationPath "N/A" -Status "SUCCESS" -Details "Retrieved $($metadata.Count) metadata fields (schema reel)" -LogPath $LogPath

        return $metadata
    }
    catch {
        Write-FileLog -Operation "METADATA_GET" -FileName (Split-Path $FileUrl -Leaf) -SourcePath $FileUrl -DestinationPath "N/A" -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
        return @{}
    }
}

# Get folder metadata
function Get-FolderMetadata {
    param(
        [string]$FolderUrl,
        [string]$LogPath
    )
    
    try {
        $folder = Get-PnPFolder -Url $FolderUrl -AsListItem -ErrorAction SilentlyContinue
        $metadata = @{}
        
        if ($folder) {
            # Standard folder metadata
            $fields = @("Title", "Author", "Editor", "Created", "Modified", "Description")
            
            foreach ($field in $fields) {
                if ($folder.FieldValues.ContainsKey($field) -and $folder.FieldValues[$field] -ne $null) {
                    $value = $folder.FieldValues[$field]
                    
                    if ($value -and $value.GetType().Name -eq "FieldLookupValue") {
                        $metadata[$field] = $value.LookupValue
                    }
                    elseif ($value -and $value.GetType().Name -eq "FieldUserValue") {
                        $metadata[$field] = $value.Email
                    }
                    else {
                        $metadata[$field] = $value
                    }
                }
            }
            
            Write-FolderLog -Operation "METADATA_GET" -FolderName (Split-Path $FolderUrl -Leaf) -FolderPath $FolderUrl -Status "SUCCESS" -Details "Retrieved $($metadata.Count) metadata fields" -LogPath $LogPath
        }
        
        return $metadata
    }
    catch {
        Write-FolderLog -Operation "METADATA_GET" -FolderName (Split-Path $FolderUrl -Leaf) -FolderPath $FolderUrl -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
        return @{}
    }
}

# Set file metadata after upload
# Set file metadata after upload
#
# CORRECTION v2.1 : Created / Modified / Author / Editor ne sont PLUS filtres.
# La version precedente les retirait explicitement, si bien que tous les fichiers
# migres portaient la date du jour et l'identite du compte de migration.
# SharePoint autorise leur ecriture via le modele objet client ; on les applique
# donc en second passage (apres les colonnes metier) car ils doivent etre poses
# en dernier pour ne pas etre ecrases par la mise a jour de l'element.
function Set-FileMetadata {
    param(
        [string]$FileUrl,
        [hashtable]$Metadata,
        [string]$LogPath,
        [string]$ListTitle
    )

    try {
        if ($Metadata.Count -eq 0) {
            Write-FileLog -Operation "METADATA_SET" -FileName (Split-Path $FileUrl -Leaf) -SourcePath "N/A" -DestinationPath $FileUrl -Status "SKIPPED" -Details "No metadata to set" -LogPath $LogPath
            return $true
        }

        $item = Get-PnPFile -Url $FileUrl -AsListItem -ErrorAction Stop
        if (-not $ListTitle) {
            $ListTitle = Split-Path (Split-Path $FileUrl -Parent) -Leaf
        }

        $authorshipFields = @('Created', 'Modified', 'Author', 'Editor')

        $businessValues = @{}
        $authorshipValues = @{}

        foreach ($key in $Metadata.Keys) {
            if ($key -in $authorshipFields) { $authorshipValues[$key] = $Metadata[$key] }
            else { $businessValues[$key] = $Metadata[$key] }
        }

        if ($businessValues.Count -gt 0) {
            Set-PnPListItem -List $ListTitle -Identity $item.Id -Values $businessValues -ErrorAction Stop | Out-Null
            Write-FileLog -Operation "METADATA_SET" -FileName (Split-Path $FileUrl -Leaf) -SourcePath "N/A" -DestinationPath $FileUrl -Status "SUCCESS" -Details "Set $($businessValues.Count) business fields: $($businessValues.Keys -join ', ')" -LogPath $LogPath
        }

        if ($authorshipValues.Count -gt 0) {
            try {
                Set-PnPListItem -List $ListTitle -Identity $item.Id -Values $authorshipValues -ErrorAction Stop | Out-Null
                Write-FileLog -Operation "METADATA_AUTHORSHIP" -FileName (Split-Path $FileUrl -Leaf) -SourcePath "N/A" -DestinationPath $FileUrl -Status "SUCCESS" -Details "Preserved: $($authorshipValues.Keys -join ', ')" -LogPath $LogPath
            }
            catch {
                # L'ecriture de Created/Modified/Author/Editor exige des droits
                # suffisants ; on echoue en avertissement, pas en erreur bloquante.
                Write-FileLog -Operation "METADATA_AUTHORSHIP" -FileName (Split-Path $FileUrl -Leaf) -SourcePath "N/A" -DestinationPath $FileUrl -Status "FAILED" -Details "Authorship non preservee (droits insuffisants ?) : $($_.Exception.Message)" -LogPath $LogPath
            }
        }

        return $true
    }
    catch {
        Write-FileLog -Operation "METADATA_SET" -FileName (Split-Path $FileUrl -Leaf) -SourcePath "N/A" -DestinationPath $FileUrl -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
        return $false
    }
}

# Copy single file with metadata preservation and detailed logging
function Copy-SharePointFile {
    param(
        [string]$SourceSiteUrl,
        [string]$DestSiteUrl,
        [string]$SourceFileUrl,
        [string]$DestFolderUrl,
        [string]$FileName,
        [string]$ClientId,
        [string]$LogPath,
        [bool]$SkipExisting = $true
    )
    
    $fileStartTime = Get-Date
    
    try {
        Write-FileLog -Operation "COPY_START" -FileName $FileName -SourcePath $SourceFileUrl -DestinationPath "$DestFolderUrl/$FileName" -Status "STARTING" -LogPath $LogPath
        
        # Connect to source and get metadata first
        if (-not (Connect-SharePointSite -SiteUrl $SourceSiteUrl -ClientId $ClientId -LogPath $LogPath)) {
            throw "Cannot connect to source site"
        }
        
        # Get source file metadata
        $sourceListTitle = ($SourceFileUrl -split '/')[3]
        $sourceMetadata = Get-FileMetadata -FileUrl $SourceFileUrl -LogPath $LogPath -ListTitle $sourceListTitle
        
        Write-FileLog -Operation "DOWNLOAD" -FileName $FileName -SourcePath $SourceFileUrl -DestinationPath "TEMP" -Status "ATTEMPTING" -LogPath $LogPath
        
        $tempFile = [System.IO.Path]::GetTempFileName()
        $tempPath = [System.IO.Path]::GetDirectoryName($tempFile)
        $tempName = [System.IO.Path]::GetFileName($tempFile)
        
        Get-PnPFile -Url $SourceFileUrl -Path $tempPath -Filename $tempName -AsFile -Force
        
        $fileSize = (Get-Item $tempFile).Length
        $fileSizeMB = [Math]::Round($fileSize / 1MB, 2)
        Write-FileLog -Operation "DOWNLOAD" -FileName $FileName -SourcePath $SourceFileUrl -DestinationPath $tempFile -Status "SUCCESS" -Details "Downloaded $fileSizeMB MB" -LogPath $LogPath
        
        # Connect to destination and upload
        if (-not (Connect-SharePointSite -SiteUrl $DestSiteUrl -ClientId $ClientId -LogPath $LogPath)) {
            throw "Cannot connect to destination site"
        }
        
        # Check if file already exists
        if ($SkipExisting) {
            Write-FileLog -Operation "DUPLICATE_CHECK" -FileName $FileName -SourcePath $SourceFileUrl -DestinationPath "$DestFolderUrl/$FileName" -Status "CHECKING" -LogPath $LogPath
            
            $existingFile = Get-PnPFile -Url "$DestFolderUrl/$FileName" -ErrorAction SilentlyContinue
            if ($existingFile) {
                Remove-Item $tempFile -Force -ErrorAction SilentlyContinue
                $script:PerformanceStats.FilesSkipped++
                Write-FileLog -Operation "DUPLICATE_CHECK" -FileName $FileName -SourcePath $SourceFileUrl -DestinationPath "$DestFolderUrl/$FileName" -Status "SKIPPED" -Details "File already exists at destination" -LogPath $LogPath
                return $true
            }
            else {
                Write-FileLog -Operation "DUPLICATE_CHECK" -FileName $FileName -SourcePath $SourceFileUrl -DestinationPath "$DestFolderUrl/$FileName" -Status "NOT_EXISTS" -Details "File does not exist, proceeding with upload" -LogPath $LogPath
            }
        }
        
        # Upload file with metadata
        Write-FileLog -Operation "UPLOAD" -FileName $FileName -SourcePath $tempFile -DestinationPath "$DestFolderUrl/$FileName" -Status "ATTEMPTING" -Details "Uploading $fileSizeMB MB with metadata" -LogPath $LogPath
        
        # Upload : on separe les colonnes metier de l'authorship.
        # Created/Modified/Author/Editor ne peuvent pas etre poses a la creation :
        # ils sont appliques juste apres, par Set-FileMetadata.
        $authorshipFields = @('Created', 'Modified', 'Author', 'Editor')
        $businessValues = @{}
        foreach ($k in $sourceMetadata.Keys) {
            if ($k -notin $authorshipFields) { $businessValues[$k] = $sourceMetadata[$k] }
        }

        $uploadedFile = Add-PnPFile -Path $tempFile -Folder $DestFolderUrl -NewFileName $FileName -Values $businessValues -ErrorAction Stop

        # Restaurer dates et auteurs d'origine sur l'element cree
        $preserved = @{}
        foreach ($k in $authorshipFields) {
            if ($sourceMetadata.ContainsKey($k)) { $preserved[$k] = $sourceMetadata[$k] }
        }
        if ($preserved.Count -gt 0) {
            Set-FileMetadata -FileUrl "$DestFolderUrl/$FileName" -Metadata $preserved -LogPath $LogPath | Out-Null
        }
        Remove-Item $tempFile -Force -ErrorAction SilentlyContinue
        
        $copyDuration = ((Get-Date) - $fileStartTime).TotalSeconds
        $script:PerformanceStats.FilesProcessed++
        $script:PerformanceStats.BytesProcessed += $fileSize
        
        Write-FileLog -Operation "UPLOAD" -FileName $FileName -SourcePath $tempFile -DestinationPath "$DestFolderUrl/$FileName" -Status "SUCCESS" -Details "Uploaded $fileSizeMB MB with $($sourceMetadata.Count) metadata fields in $($copyDuration.ToString('N2')) seconds" -LogPath $LogPath
        
        # Verify metadata was set correctly
        if ($sourceMetadata.Count -gt 0) {
            # Connect back to destination to verify metadata
            Connect-SharePointSite -SiteUrl $DestSiteUrl -ClientId $ClientId -LogPath $LogPath | Out-Null
            $destFileUrl = "$DestFolderUrl/$FileName"
            
            try {
                $destFile = Get-PnPFile -Url $destFileUrl -AsListItem -ErrorAction Stop
                $verifiedFields = @()
                
                foreach ($key in $sourceMetadata.Keys) {
                    if ($destFile.FieldValues.ContainsKey($key) -and $destFile.FieldValues[$key] -eq $sourceMetadata[$key]) {
                        $verifiedFields += $key
                    }
                }
                
                Write-FileLog -Operation "METADATA_VERIFY" -FileName $FileName -SourcePath $SourceFileUrl -DestinationPath $destFileUrl -Status "VERIFIED" -Details "Verified $($verifiedFields.Count)/$($sourceMetadata.Count) metadata fields: $($verifiedFields -join ', ')" -LogPath $LogPath
            }
            catch {
                Write-FileLog -Operation "METADATA_VERIFY" -FileName $FileName -SourcePath $SourceFileUrl -DestinationPath $destFileUrl -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
            }
        }
        
        return $true
        
    }
    catch {
        $copyDuration = ((Get-Date) - $fileStartTime).TotalSeconds
        Write-FileLog -Operation "COPY_FAILED" -FileName $FileName -SourcePath $SourceFileUrl -DestinationPath "$DestFolderUrl/$FileName" -Status "FAILED" -Details "Error after $($copyDuration.ToString('N2')) seconds: $($_.Exception.Message)" -LogPath $LogPath
        Write-Log -Message "Error copying $FileName : $($_.Exception.Message)" -ForegroundColor Red -LogPath $LogPath
        $script:PerformanceStats.FilesFailed++
        
        # Cleanup
        if (Test-Path $tempFile) {
            Remove-Item $tempFile -Force -ErrorAction SilentlyContinue
        }
        
        return $false
    }
}

# Main migration function
function Start-SharePointMigration {
    param(
        [string]$SourceFolder,
        [string]$DestinationFolder,
        [string]$ClientId,
        [string]$LogPath,
        [bool]$SkipExisting = $true
    )
    
    try {
        Write-Log -Message "Starting migration from $SourceFolder to $DestinationFolder" -ForegroundColor Cyan -LogPath $LogPath
        
        # Parse URLs
        $sourceInfo = Parse-SharePointPath -FolderPath $SourceFolder
        $destInfo = Parse-SharePointPath -FolderPath $DestinationFolder
        
        # Connect to source and get contents
        if (-not (Connect-SharePointSite -SiteUrl $sourceInfo.SiteURL -ClientId $ClientId -LogPath $LogPath)) {
            throw "Cannot connect to source site"
        }
        
        $web = Get-PnPWeb
        $sourceFolderUrl = "/$($web.ServerRelativeUrl)/$($sourceInfo.LibraryName)/$($sourceInfo.FolderPath)".Replace("//", "/").TrimEnd('/')
        
        $contents = Get-FolderContents -FolderUrl $sourceFolderUrl -LogPath $LogPath
        $script:PerformanceStats.TotalFiles = $contents.Files.Count
        
        Write-Log -Message "Found $($contents.Folders.Count) folders and $($contents.Files.Count) files" -ForegroundColor Green -LogPath $LogPath
        
        # Connect to destination and ensure library exists
        if (-not (Connect-SharePointSite -SiteUrl $destInfo.SiteURL -ClientId $ClientId -LogPath $LogPath)) {
            throw "Cannot connect to destination site"
        }
        
        $destLib = Get-PnPList -Identity $destInfo.LibraryName -ErrorAction SilentlyContinue
        if (-not $destLib) {
            Write-Log -Message "Creating destination library: $($destInfo.LibraryName)" -ForegroundColor Yellow -LogPath $LogPath
            New-PnPList -Title $destInfo.LibraryName -Template DocumentLibrary -OnQuickLaunch | Out-Null
        }
        
        # Create folder structure with metadata preservation
        Write-Log -Message "Creating $($contents.Folders.Count) folders in destination with metadata..." -ForegroundColor Cyan -LogPath $LogPath
        foreach ($folder in $contents.Folders) {
            $destFolderPath = if ($destInfo.FolderPath) {
                "$($destInfo.LibraryName)/$($destInfo.FolderPath)/$($folder.Path)"
            }
            else {
                "$($destInfo.LibraryName)/$($folder.Path)"
            }
            $destFolderPath = $destFolderPath.Replace("//", "/")
            
            try {
                Write-FolderLog -Operation "CREATE" -FolderName (Split-Path $folder.Path -Leaf) -FolderPath $destFolderPath -Status "ATTEMPTING" -LogPath $LogPath
                
                # Get source folder metadata first
                Connect-SharePointSite -SiteUrl $sourceInfo.SiteURL -ClientId $ClientId -LogPath $LogPath | Out-Null
                $sourceFolderMetadata = Get-FolderMetadata -FolderUrl $folder.ServerRelativeUrl -LogPath $LogPath
                
                # Create folder in destination
                Connect-SharePointSite -SiteUrl $destInfo.SiteURL -ClientId $ClientId -LogPath $LogPath | Out-Null
                $createdFolder = Resolve-PnPFolder -SiteRelativePath $destFolderPath
                
                Write-FolderLog -Operation "CREATE" -FolderName (Split-Path $folder.Path -Leaf) -FolderPath $destFolderPath -Status "SUCCESS" -Details "Folder created with $($sourceFolderMetadata.Count) metadata fields" -LogPath $LogPath
                
                # Set folder metadata if available
                if ($sourceFolderMetadata.Count -gt 0) {
                    try {
                        $folderItem = Get-PnPFolder -Url $destFolderPath -AsListItem -ErrorAction Stop
                        
                        # Filter settable metadata
                        $settableMetadata = @{}
                        # CORRECTION v2.1 : Created/Modified/Author/Editor ne sont plus exclus.
                        # Seules les references de chemin, reconstruites par la destination, le restent.
                        $systemFields = @("FileLeafRef", "FileDirRef", "FileRef", "ID", "GUID", "UniqueId")
                        
                        foreach ($key in $sourceFolderMetadata.Keys) {
                            if ($key -notin $systemFields) {
                                $settableMetadata[$key] = $sourceFolderMetadata[$key]
                            }
                        }
                        
                        if ($settableMetadata.Count -gt 0) {
                            Set-PnPListItem -List (Get-PnPList -Identity $destInfo.LibraryName) -Identity $folderItem.Id -Values $settableMetadata -ErrorAction Stop
                            Write-FolderLog -Operation "METADATA_SET" -FolderName (Split-Path $folder.Path -Leaf) -FolderPath $destFolderPath -Status "SUCCESS" -Details "Set $($settableMetadata.Count) metadata fields: $($settableMetadata.Keys -join ', ')" -LogPath $LogPath
                        }
                        else {
                            Write-FolderLog -Operation "METADATA_SET" -FolderName (Split-Path $folder.Path -Leaf) -FolderPath $destFolderPath -Status "SKIPPED" -Details "No settable metadata fields" -LogPath $LogPath
                        }
                    }
                    catch {
                        Write-FolderLog -Operation "METADATA_SET" -FolderName (Split-Path $folder.Path -Leaf) -FolderPath $destFolderPath -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
                    }
                }
                
            }
            catch {
                Write-FolderLog -Operation "CREATE" -FolderName (Split-Path $folder.Path -Leaf) -FolderPath $destFolderPath -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
                Write-Log -Message "Warning: Could not create folder $destFolderPath" -ForegroundColor Yellow -LogPath $LogPath
            }
        }
        
        # Copy files
        $successCount = 0
        $fileNumber = 0
        
        foreach ($file in $contents.Files) {
            $fileNumber++
            
            # Build destination folder path
            $destFolder = if ($destInfo.FolderPath) {
                if ($file.RelativeFolder) {
                    "$($destInfo.LibraryName)/$($destInfo.FolderPath)/$($file.RelativeFolder)"
                }
                else {
                    "$($destInfo.LibraryName)/$($destInfo.FolderPath)"
                }
            }
            else {
                if ($file.RelativeFolder) {
                    "$($destInfo.LibraryName)/$($file.RelativeFolder)"
                }
                else {
                    $destInfo.LibraryName
                }
            }
            $destFolder = $destFolder.Replace("//", "/")
            
            # Copy file
            $success = Copy-SharePointFile `
                -SourceSiteUrl $sourceInfo.SiteURL `
                -DestSiteUrl $destInfo.SiteURL `
                -SourceFileUrl $file.ServerRelativeUrl `
                -DestFolderUrl $destFolder `
                -FileName $file.Name `
                -ClientId $ClientId `
                -LogPath $LogPath `
                -SkipExisting $SkipExisting
            
            if ($success) {
                $successCount++
            }
            
            # Update progress
            $percent = [math]::Round(($fileNumber / $contents.Files.Count) * 100, 1)
            Write-Progress -Activity "Copying Files" -Status "Processing $($file.Name)" -PercentComplete $percent
        }
        
        Write-Log -Message "Migration completed: $successCount/$($contents.Files.Count) files copied" -ForegroundColor Green -LogPath $LogPath
        return $true
        
    }
    catch {
        Write-Log -Message "Migration failed: $($_.Exception.Message)" -ForegroundColor Red -LogPath $LogPath
        return $false
    }
}

# Export functions
Export-ModuleMember -Function Start-SharePointMigration, Initialize-PerformanceTracking, Report-PerformanceStatistics, Write-Log, Write-FileLog, Write-FolderLog, Write-SiteLog, Safe-UrlDecode, Parse-SharePointPath, Connect-SharePointSite, Get-FileMetadata, Get-FolderMetadata, Set-FileMetadata, Copy-SharePointFile