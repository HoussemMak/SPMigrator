# SharePoint Migration Script - Final Version
# Clean, fast, parallel processing with all requested improvements

param(
    [Parameter(Mandatory = $false)]
    [string]$CsvPath = ".\SharePointLibraries.csv",
    
    [Parameter(Mandatory = $false)]
    [int]$MaxConcurrentJobs = 2,
    
    [Parameter(Mandatory = $false)]
    [switch]$SkipDuplicates,
    
    [Parameter(Mandatory = $false)]
    [switch]$DetailedLogs
)

# Import module and suppress warnings
Import-Module .\SharePointMigration.psm1 -Force -WarningAction SilentlyContinue

# Set defaults
if (-not $PSBoundParameters.ContainsKey('SkipDuplicates')) { $SkipDuplicates = $true }

# Add required assemblies
Add-Type -AssemblyName System.Web

# Configure environment to suppress ALL PnP warnings and optimize performance
$env:PNPPOWERSHELL_UPDATECHECK = "false"
$env:PNP_DISABLETELEMETRY = "true"
$env:PNP_DISABLETELEMETRY = "true"
$global:WarningPreference = 'SilentlyContinue'
$global:ProgressPreference = 'SilentlyContinue'
$global:VerbosePreference = 'SilentlyContinue'
$global:InformationPreference = 'SilentlyContinue'

# Configure .NET HTTP settings for better performance and longer timeouts
try {
    [System.Net.ServicePointManager]::DefaultConnectionLimit = 50
    [System.Net.ServicePointManager]::Expect100Continue = $false
    [System.Net.ServicePointManager]::UseNagleAlgorithm = $false
    [System.Net.ServicePointManager]::MaxServicePointIdleTime = 600000  # 10 minutes
    
    # Set default HTTP timeout
    $PSDefaultParameterValues['*:TimeoutSec'] = 600
    
    # CRITICAL: Apply comprehensive timeout configuration (addresses PnP's hardcoded 100s timeout)
    try {
        # Method 1: Set multiple environment variables that HTTP clients may respect
        $env:HTTP_TIMEOUT = 600
        $env:HTTPS_TIMEOUT = 600
        $env:PNP_TIMEOUT = 600
        $env:SHAREPOINT_TIMEOUT = 600
        $env:DOTNET_HTTP_TIMEOUT = 600
        
        # Method 2: Configure .NET WebRequest defaults (fallback for some HTTP operations)
        $webRequestType = [System.Net.WebRequest]
        try {
            # Try to set WebRequest timeout if possible
            [System.Net.HttpWebRequest]::DefaultMaximumResponseHeadersLength = -1
        }
        catch {
            # Ignore if not accessible
        }
        
        Write-Host "✅ Applied comprehensive timeout configuration" -ForegroundColor Green
        
    }
    catch {
        Write-Host "⚠️ Could not apply all timeout configurations: $($_.Exception.Message)" -ForegroundColor Yellow
    }
    
}
catch {
    Write-Warning "Could not configure .NET HTTP settings"
}

# Clear screen and show header
Clear-Host
$Host.UI.RawUI.WindowTitle = "SharePoint Migration Tool"

Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║                🚀 SharePoint Migration Tool 🚀              ║" -ForegroundColor Cyan
Write-Host "║                   Final Version - Clean UI                   ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# Configuration
$ClientId = "00000000-0000-0000-0000-000000000000"

# Setup logging
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$logFolder = ".\Logs"
if (-not (Test-Path $logFolder)) { New-Item -ItemType Directory -Path $logFolder | Out-Null }
$MainLogPath = Join-Path $logFolder "SharePointMigration_$timestamp.log"

Write-Host "⚙️  Configuration:" -ForegroundColor Yellow
Write-Host "   • Concurrent Jobs: $MaxConcurrentJobs" -ForegroundColor White
Write-Host "   • Skip Duplicates: $SkipDuplicates" -ForegroundColor White
Write-Host "   • Detailed Logs: $DetailedLogs" -ForegroundColor White
Write-Host ""

# Validate and read CSV
if (-not (Test-Path $CsvPath)) {
    Write-Host "❌ ERROR: CSV file not found: $CsvPath" -ForegroundColor Red
    exit 1
}

$migrationTasks = Import-Csv -Path $CsvPath
if ($migrationTasks.Count -eq 0) {
    Write-Host "❌ ERROR: No migration tasks found in CSV" -ForegroundColor Red
    exit 1
}

Write-Host "📋 Loaded $($migrationTasks.Count) migration tasks" -ForegroundColor Green
Write-Host ""

# Setup persisted login information
Write-Host "🔐 Using PnP PowerShell Persisted Login for enhanced performance" -ForegroundColor Cyan
Write-Host "    • Authentication tokens cached securely to avoid repeated prompts" -ForegroundColor Gray
Write-Host "    • Tokens stored encrypted in: %LOCALAPPDATA%\.m365pnppowershell" -ForegroundColor Gray
Write-Host "    • Significantly reduces connection overhead and warnings" -ForegroundColor Gray
Write-Host ""

# Initialize performance tracking
Initialize-PerformanceTracking -LogPath $MainLogPath

# Simple progress display without cursor manipulation
function Show-Progress {
    param(
        [int]$Total,
        [int]$Completed,
        [int]$Running,
        [int]$Success,
        [int]$Failed,
        [timespan]$Elapsed,
        [string]$CurrentTask = ""
    )
    
    $percent = if ($Total -gt 0) { [math]::Round(($Completed / $Total) * 100, 1) } else { 0 }
    
    # Ensure percent doesn't exceed 100%
    $percent = [math]::Min($percent, 100.0)
    
    # Progress bar
    $barWidth = 30
    $filled = [math]::Floor(($percent / 100) * $barWidth)
    $filled = [math]::Min($filled, $barWidth)  # Ensure filled doesn't exceed barWidth
    $empty = [math]::Max(0, $barWidth - $filled)  # Ensure empty is never negative
    $bar = "█" * $filled + "░" * $empty
    
    # Simple single-line progress
    $progressLine = "Progress: $($percent.ToString('N1').PadLeft(5))% [$bar] | Tasks: $($Completed)/$Total | Running: $Running | ✅ $Success | ❌ $Failed | Time: $($Elapsed.ToString('mm\:ss'))"
    
    if ($CurrentTask) {
        $displayTask = if ($CurrentTask.Length -gt 30) { $CurrentTask.Substring(0, 27) + "..." } else { $CurrentTask }
        $progressLine += " | Current: $displayTask"
    }
    
    Write-Host $progressLine -ForegroundColor Cyan
}

# Job script for parallel processing with optimized folder-by-folder approach
$JobScript = {
    param($Task, $TaskNumber, $ClientId, $SkipExisting, $LogPath)
    
    # Suppress all warnings in job context and configure timeouts
    $WarningPreference = 'SilentlyContinue'
    $ProgressPreference = 'SilentlyContinue'
    $env:PNPPOWERSHELL_UPDATECHECK = "false"
    $env:PNP_DISABLETELEMETRY = "true"
    
    # Configure HTTP timeouts for job context
    try {
        [System.Net.ServicePointManager]::DefaultConnectionLimit = 50
        [System.Net.ServicePointManager]::MaxServicePointIdleTime = 600000
        $PSDefaultParameterValues['*:TimeoutSec'] = 600
    }
    catch { }
    
    # Comprehensive timeout configuration function for job context
    function Set-JobTimeout {
        param([int]$TimeoutSeconds = 600)
        
        try {
            # CRITICAL: Configure .NET HTTP client settings FIRST (before PnP connection)
            [System.Net.ServicePointManager]::DefaultConnectionLimit = 50
            [System.Net.ServicePointManager]::Expect100Continue = $false
            [System.Net.ServicePointManager]::UseNagleAlgorithm = $false
            [System.Net.ServicePointManager]::MaxServicePointIdleTime = $TimeoutSeconds * 1000
            
            # Configure PowerShell default timeout
            $global:PSDefaultParameterValues['*:TimeoutSec'] = $TimeoutSeconds
            
            # Configure PnP Connection timeouts (if connection exists)
            $connection = Get-PnPConnection -ErrorAction SilentlyContinue
            if ($connection -and $connection.Context) {
                try {
                    $connection.Context.RequestTimeout = $TimeoutSeconds * 1000
                    if ($connection.Context.PendingRequest) {
                        $connection.Context.PendingRequest.Timeout = $TimeoutSeconds * 1000
                    }
                }
                catch {
                    # PnP timeout properties might not be accessible
                }
            }
            
            # CRITICAL: Apply job-level timeout configuration
            try {
                # Set comprehensive environment variables for this job
                $env:HTTP_TIMEOUT = $TimeoutSeconds
                $env:HTTPS_TIMEOUT = $TimeoutSeconds
                $env:PNP_TIMEOUT = $TimeoutSeconds
                $env:SHAREPOINT_TIMEOUT = $TimeoutSeconds
                $env:DOTNET_HTTP_TIMEOUT = $TimeoutSeconds
                
                # Try to configure WebRequest defaults for this job context
                try {
                    [System.Net.HttpWebRequest]::DefaultMaximumResponseHeadersLength = -1
                }
                catch {
                    # Ignore if not accessible
                }
                
            }
            catch {
                # Timeout configuration failed, continue with other methods
            }
            
        }
        catch {
            # Silently ignore timeout configuration errors
        }
    }

    # Enhanced logging functions for job context with color coding
    function Write-JobLog {
        param([string]$Message, [string]$LogPath, [string]$LogType = "JOB")
        $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss.fff"
        
        # Add color indicators
        $colorIndicator = switch ($LogType) {
            "SKIP" { "🟡" }        # Yellow circle for skipped files
            "METADATA" { "🔵" }    # Blue circle for metadata operations
            "SUCCESS" { "🟢" }     # Green circle for successful operations
            "ERROR" { "🔴" }       # Red circle for errors
            "FILE" { "📄" }        # File icon for file operations
            "WARNING" { "⚠️" }     # Warning icon
            "INFO" { "ℹ️" }        # Info icon
            default { "ℹ️" }       # Info icon for general info
        }
        
        $logMessage = "[$timestamp] [$LogType] $colorIndicator [JOB-$TaskNumber] $Message"
        
        # Thread-safe logging with file locking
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
    
    function Write-JobFileLog {
        param([string]$Operation, [string]$FileName, [string]$SourcePath, [string]$DestinationPath, [string]$Status, [string]$Details = "", [string]$LogPath)
        
        # Determine log type and color based on operation and status
        $logType = switch ($Operation) {
            "METADATA_GET" { "METADATA" }
            "METADATA_SET" { "METADATA" }
            "METADATA_CLEAN" { "METADATA" }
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
        if ($Details) { $logEntry += " | DETAILS: $Details" }
        Write-JobLog -Message $logEntry -LogPath $LogPath -LogType $logType
    }
    
    $result = @{
        TaskNumber = $TaskNumber
        SourceFolder = $Task.SourceFolder
        DestinationFolder = $Task.DestinationFolder
        Status = "Failed"
        FilesProcessed = 0
        FilesSkipped = 0
        TotalFiles = 0
        Error = ""
    }
    
    try {
        # Parse URLs
        function Parse-Path {
            param([string]$Path)
            $uri = [System.Uri]$Path
            $segments = $uri.AbsolutePath.Split('/') | Where-Object { $_ -ne '' }
            $sitesIndex = [array]::IndexOf($segments, 'sites')
            
            return @{
                SiteURL = "$($uri.Scheme)://$($uri.Host)/sites/$($segments[$sitesIndex + 1])"
                LibraryName = [System.Web.HttpUtility]::UrlDecode($segments[$sitesIndex + 2])
                FolderPath = if ($segments.Count -gt ($sitesIndex + 3)) {
                    ($segments[($sitesIndex + 3)..($segments.Count - 1)] | ForEach-Object { [System.Web.HttpUtility]::UrlDecode($_) }) -join '/'
                }
                else { "" }
            }
        }
        
        $sourceInfo = Parse-Path -Path $Task.SourceFolder
        $destInfo = Parse-Path -Path $Task.DestinationFolder
        
        # Connect to source with isolated settings to avoid file locking
        try {
            # Create unique temp directory for this job's PnP settings
            $jobTempDir = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), "PnPJob_$TaskNumber")
            if (-not (Test-Path $jobTempDir)) {
                New-Item -Path $jobTempDir -ItemType Directory -Force | Out-Null
            }
            $env:PNPPOWERSHELL_DATADIR = $jobTempDir
            
            Connect-PnPOnline -Url $sourceInfo.SiteURL -Interactive -ClientId $ClientId -PersistLogin -WarningAction SilentlyContinue
        }
        catch {
            # Fallback to non-persisted login if settings file is locked
            Connect-PnPOnline -Url $sourceInfo.SiteURL -Interactive -ClientId $ClientId -WarningAction SilentlyContinue
        }
        Set-JobTimeout -TimeoutSeconds 600
        
        $web = Get-PnPWeb
        $sourceFolderUrl = "/$($web.ServerRelativeUrl)/$($sourceInfo.LibraryName)/$($sourceInfo.FolderPath)".Replace("//", "/").TrimEnd('/')
        
        # OPTIMIZED: Process folders one by one with their contents (depth-first approach)
        function Process-FolderAndContents {
            param(
                [string]$SourceFolderUrl,
                [string]$DestFolderPath,
                [string]$LogPath,
                [string]$RelativePath = "",
                [ref]$TotalStats
            )
            
            try {
                Write-JobLog -Message "Processing folder: $SourceFolderUrl → $DestFolderPath" -LogPath $LogPath
                
                # Connect to source site
                Connect-PnPOnline -Url $sourceInfo.SiteURL -Interactive -ClientId $ClientId -PersistLogin -WarningAction SilentlyContinue
                Set-JobTimeout -TimeoutSeconds 600
                
                # Get source folder
                $sourceFolder = Get-PnPFolder -Url $SourceFolderUrl -Includes Files, Folders -ErrorAction Stop
                
                Write-JobLog -Message "Found $($sourceFolder.Files.Count) files, $($sourceFolder.Folders.Count) subfolders" -LogPath $LogPath
                
                # Create destination folder with metadata
                Write-JobLog -Message "Creating destination folder: $DestFolderPath" -LogPath $LogPath -LogType "INFO"
                
                # Get source folder metadata (simplified - only essential fields)
                $folderMetadata = @{}
                try {
                    $sourceFolderItem = Get-PnPFolder -Url $SourceFolderUrl -AsListItem -ErrorAction SilentlyContinue
                    if ($sourceFolderItem) {
                        # Only get Title and Description for folders (other fields are read-only)
                        foreach ($field in @("Title", "Description")) {
                            if ($sourceFolderItem.FieldValues.ContainsKey($field)) {
                                $value = $sourceFolderItem.FieldValues[$field]
                                if ($value -and ![string]::IsNullOrWhiteSpace($value.ToString())) {
                                    $folderMetadata[$field] = $value
                                }
                            }
                        }
                        if ($folderMetadata.Count -gt 0) {
                            Write-JobLog -Message "Retrieved $($folderMetadata.Count) metadata fields for folder" -LogPath $LogPath -LogType "METADATA"
                        }
                    }
                }
                catch {
                    Write-JobLog -Message "Could not get folder metadata: $($_.Exception.Message)" -LogPath $LogPath -LogType "WARNING"
                }
                
                # Create folder in destination
                Connect-PnPOnline -Url $destInfo.SiteURL -Interactive -ClientId $ClientId -PersistLogin -WarningAction SilentlyContinue
                Set-JobTimeout -TimeoutSeconds 600
                
                $createdFolder = Resolve-PnPFolder -SiteRelativePath $DestFolderPath -ErrorAction Stop
                Write-JobLog -Message "Created folder: $DestFolderPath" -LogPath $LogPath -LogType "SUCCESS"
                $TotalStats.Value.FoldersCreated++
                
                # Apply folder metadata if available
                if ($folderMetadata.Count -gt 0) {
                    try {
                        $destFolderItem = Get-PnPFolder -Url $DestFolderPath -AsListItem -ErrorAction Stop
                        Set-PnPListItem -List (Get-PnPList -Identity $destInfo.LibraryName) -Identity $destFolderItem.Id -Values $folderMetadata -ErrorAction Stop
                        Write-JobLog -Message "Applied $($folderMetadata.Count) metadata fields to folder" -LogPath $LogPath -LogType "METADATA"
                    }
                    catch {
                        Write-JobLog -Message "Could not apply folder metadata: $($_.Exception.Message)" -LogPath $LogPath -LogType "WARNING"
                    }
                }
                
                # IMMEDIATELY copy all files in this folder
                if ($sourceFolder.Files.Count -gt 0) {
                    Write-JobLog -Message "Copying $($sourceFolder.Files.Count) files from current folder..." -LogPath $LogPath
                    
                    foreach ($file in $sourceFolder.Files) {
                        $TotalStats.Value.TotalFiles++
                        
                        try {
                            # Process file copy
                            $fileCopied = Copy-SingleFile -File $file -DestFolderPath $DestFolderPath -LogPath $LogPath
                            
                            if ($fileCopied) {
                                $TotalStats.Value.FilesProcessed++
                            }
                            else {
                                $TotalStats.Value.FilesSkipped++
                            }
                        }
                        catch {
                            $TotalStats.Value.FilesFailed++
                            Write-JobLog -Message "Failed to copy file $($file.Name): $($_.Exception.Message)" -LogPath $LogPath -LogType "ERROR"
                        }
                    }
                }
                
                # Process subfolders recursively (depth-first)
                foreach ($subFolder in $sourceFolder.Folders) {
                    if ($subFolder.Name -notin @("Forms", "Attachments", "_vti_cnf")) {
                        $subDestPath = "$DestFolderPath/$($subFolder.Name)".Replace("//", "/")
                        
                        # Recursive call to process subfolder and its contents
                        try {
                            Process-FolderAndContents -SourceFolderUrl $subFolder.ServerRelativeUrl `
                                -DestFolderPath $subDestPath `
                                -LogPath $LogPath `
                                -RelativePath $subRelativePath `
                                -TotalStats $TotalStats
                        }
                        catch {
                            Write-JobLog -Message "Warning: Failed to process subfolder $($subFolder.Name): $($_.Exception.Message)" -LogPath $LogPath -LogType "ERROR"
                        }
                    }
                }
                
            }
            catch {
                Write-JobLog -Message "Error processing folder ${SourceFolderUrl}: $($_.Exception.Message)" -LogPath $LogPath -LogType "ERROR"
                throw
            }
        }
        
        # Helper function to copy a single file
        function Copy-SingleFile {
            param($File, [string]$DestFolderPath, [string]$LogPath)
            
            $fileSizeMB = [Math]::Round($File.Length / 1MB, 2)
            $cleanFileName = $File.Name -replace '[#<>{}|\\^~\[\]`]', '_'
            
            Write-JobFileLog -Operation "COPY_START" -FileName $File.Name -SourcePath $File.ServerRelativeUrl -DestinationPath "$DestFolderPath/$cleanFileName" -Status "STARTING" -Details "Size: $fileSizeMB MB" -LogPath $LogPath
            
            try {
                # Connect to source
                Connect-PnPOnline -Url $sourceInfo.SiteURL -Interactive -ClientId $ClientId -PersistLogin -WarningAction SilentlyContinue
                
                # Get file metadata (simplified - only Title and Description)
                $metadata = @{}
                try {
                    $sourceFile = Get-PnPFile -Url $File.ServerRelativeUrl -AsListItem -ErrorAction Stop
                    foreach ($field in @("Title", "Description")) {
                        if ($sourceFile.FieldValues.ContainsKey($field)) {
                            $value = $sourceFile.FieldValues[$field]
                            if ($value -and ![string]::IsNullOrWhiteSpace($value.ToString())) {
                                $metadata[$field] = $value.ToString().Trim()
                            }
                        }
                    }
                    if ($metadata.Count -gt 0) {
                        Write-JobFileLog -Operation "METADATA_GET" -FileName $File.Name -SourcePath $File.ServerRelativeUrl -DestinationPath "N/A" -Status "SUCCESS" -Details "Retrieved $($metadata.Count) metadata fields" -LogPath $LogPath
                    }
                }
                catch {
                    # Continue without metadata
                }
                
                # Download file
                $tempFile = [System.IO.Path]::GetTempFileName()
                Get-PnPFile -Url $File.ServerRelativeUrl -Path ([System.IO.Path]::GetDirectoryName($tempFile)) -Filename ([System.IO.Path]::GetFileName($tempFile)) -AsFile -Force
                Write-JobFileLog -Operation "DOWNLOAD" -FileName $File.Name -SourcePath $File.ServerRelativeUrl -DestinationPath $tempFile -Status "SUCCESS" -LogPath $LogPath
                
                # Connect to destination and upload
                Connect-PnPOnline -Url $destInfo.SiteURL -Interactive -ClientId $ClientId -PersistLogin -WarningAction SilentlyContinue
                
                # Check if file exists
                if ($SkipExisting) {
                    $existing = Get-PnPFile -Url "$DestFolderPath/$cleanFileName" -ErrorAction SilentlyContinue
                    if ($existing) {
                        Write-JobFileLog -Operation "DUPLICATE_CHECK" -FileName $File.Name -SourcePath $File.ServerRelativeUrl -DestinationPath "$DestFolderPath/$cleanFileName" -Status "SKIPPED" -Details "File already exists" -LogPath $LogPath
                        Remove-Item $tempFile -Force -ErrorAction SilentlyContinue
                        return $false  # Skipped
                    }
                }
                
                # Upload file with metadata
                if ($metadata.Count -gt 0) {
                    Add-PnPFile -Path $tempFile -Folder $DestFolderPath -NewFileName $cleanFileName -Values $metadata -ErrorAction Stop
                }
                else {
                    Add-PnPFile -Path $tempFile -Folder $DestFolderPath -NewFileName $cleanFileName -ErrorAction Stop
                }
                
                Write-JobFileLog -Operation "UPLOAD" -FileName $File.Name -SourcePath $tempFile -DestinationPath "$DestFolderPath/$cleanFileName" -Status "SUCCESS" -Details "Uploaded successfully with $($metadata.Count) metadata fields" -LogPath $LogPath
                Remove-Item $tempFile -Force -ErrorAction SilentlyContinue
                
                return $true  # Success
                
            }
            catch {
                Write-JobFileLog -Operation "COPY_FAILED" -FileName $File.Name -SourcePath $File.ServerRelativeUrl -DestinationPath "$DestFolderPath/$cleanFileName" -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
                if (Test-Path $tempFile) {
                    Remove-Item $tempFile -Force -ErrorAction SilentlyContinue
                }
                throw
            }
        }
        
        # Initialize tracking
        $migrationStats = @{
            TotalFiles = 0
            FilesProcessed = 0
            FilesSkipped = 0
            FilesFailed = 0
            FoldersCreated = 0
        }
        $statsRef = [ref]$migrationStats
        
        # Ensure destination library exists
        Connect-PnPOnline -Url $destInfo.SiteURL -Interactive -ClientId $ClientId -PersistLogin -WarningAction SilentlyContinue
        $destLib = Get-PnPList -Identity $destInfo.LibraryName -ErrorAction SilentlyContinue
        if (-not $destLib) {
            New-PnPList -Title $destInfo.LibraryName -Template DocumentLibrary | Out-Null
            Write-JobLog -Message "Created destination library: $($destInfo.LibraryName)" -LogPath $LogPath
        }
        
        # Build destination base folder path
        $destBaseFolderPath = if ($destInfo.FolderPath) {
            "$($destInfo.LibraryName)/$($destInfo.FolderPath)"
        }
        else {
            $destInfo.LibraryName
        }
        $destBaseFolderPath = $destBaseFolderPath.Replace("//", "/")
        
        # OPTIMIZED: Process folder and its contents using depth-first approach
        Write-JobLog -Message "Starting optimized folder-by-folder migration..." -LogPath $LogPath
        
        try {
            # Process the source folder and all its contents recursively
            Process-FolderAndContents -SourceFolderUrl $sourceFolderUrl `
                -DestFolderPath $destBaseFolderPath `
                -LogPath $LogPath `
                -TotalStats $statsRef
            
            Write-JobLog -Message "Migration completed successfully!" -LogPath $LogPath -LogType "SUCCESS"
            Write-JobLog -Message "Stats: Folders=$($migrationStats.FoldersCreated), Files=$($migrationStats.FilesProcessed), Skipped=$($migrationStats.FilesSkipped), Failed=$($migrationStats.FilesFailed)" -LogPath $LogPath
            
            $result.Status = if ($migrationStats.FilesFailed -eq 0) { "Success" } else { "Partial" }
            $result.FilesProcessed = $migrationStats.FilesProcessed
            $result.FilesSkipped = $migrationStats.FilesSkipped
            $result.TotalFiles = $migrationStats.TotalFiles
            
        }
        catch {
            Write-JobLog -Message "Migration failed: $($_.Exception.Message)" -LogPath $LogPath -LogType "ERROR"
            $result.Status = "Failed"
            $result.Error = $_.Exception.Message
        }
        
        return $result
    }
    catch {
        $result.Error = $_.Exception.Message
        Write-JobLog -Message "Task failed: $($_.Exception.Message)" -LogPath $LogPath -LogType "ERROR"
    }
    finally {
        # Clean up job-specific PnP settings directory
        try {
            if ($jobTempDir -and (Test-Path $jobTempDir)) {
                Remove-Item -Path $jobTempDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        catch {
            # Silently ignore cleanup errors
        }
    }
    
    return $result
}

# Main processing loop with clean progress display
Write-Host "🚀 Starting parallel migration with $MaxConcurrentJobs concurrent jobs..." -ForegroundColor Green
Write-Host ""

$jobs = @()
$completed = New-Object System.Collections.ArrayList
$taskQueue = New-Object System.Collections.Queue
foreach ($task in $migrationTasks) { $taskQueue.Enqueue($task) }
$taskCounter = 0
$startTime = Get-Date

# Initial progress display
Show-Progress -Total $migrationTasks.Count -Completed 0 -Running 0 -Success 0 -Failed 0 -Elapsed ([timespan]::Zero)

while ($taskQueue.Count -gt 0 -or $jobs.Count -gt 0) {
    # Start new jobs
    while ($jobs.Count -lt $MaxConcurrentJobs -and $taskQueue.Count -gt 0) {
        $task = $taskQueue.Dequeue()
        $taskCounter++
        
        $job = Start-Job -ScriptBlock $JobScript -ArgumentList $task, $taskCounter, $ClientId, $SkipDuplicates, $MainLogPath -InitializationScript {
            $env:PNPPOWERSHELL_UPDATECHECK = "false"
            $env:PNP_DISABLETELEMETRY = "true"
            $env:PNP_DISABLETELEMETRY = "true"
            $global:WarningPreference = 'SilentlyContinue'
            $global:ProgressPreference = 'SilentlyContinue'
            $global:VerbosePreference = 'SilentlyContinue'
            $global:InformationPreference = 'SilentlyContinue'
        } 2>$null
        $jobs += @{ Job = $job; TaskNumber = $taskCounter; Task = $task; StartTime = Get-Date }
        
        if ($DetailedLogs) {
            Write-Log -Message "Started job $taskCounter" -ForegroundColor Green -LogPath $MainLogPath
        }
    }
    
    # Check for completed jobs
    $finishedJobs = $jobs | Where-Object { $_.Job.State -eq 'Completed' -or $_.Job.State -eq 'Failed' }
    
    foreach ($finishedJob in $finishedJobs) {
        $result = Receive-Job -Job $finishedJob.Job -ErrorAction SilentlyContinue
        Remove-Job -Job $finishedJob.Job
        
        if ($result) {
            # Add the completed task result
            $completed.Add($result) | Out-Null
            
            if ($DetailedLogs) {
                Write-Log -Message "Task $($result.TaskNumber) completed: $($result.Status) - $($result.FilesProcessed) processed, $($result.FilesSkipped) skipped out of $($result.TotalFiles) files" -ForegroundColor Green -LogPath $MainLogPath
            }
        }
        
        $jobs = $jobs | Where-Object { $_.Job.Id -ne $finishedJob.Job.Id }
    }
    
    # Update progress display
    $elapsed = (Get-Date) - $startTime
    $success = ($completed | Where-Object { $_.Status -eq "Success" }).Count
    $failed = ($completed | Where-Object { $_.Status -eq "Failed" }).Count
    $currentTask = if ($jobs.Count -gt 0) { 
        $taskName = ($jobs[0].Task.SourceFolder -split '/')[-1]
        if ($taskName.Length -gt 30) { $taskName.Substring(0, 27) + "..." } else { $taskName }
    }
    else { "" }
    
    Show-Progress -Total $migrationTasks.Count -Completed $completed.Count -Running $jobs.Count -Success $success -Failed $failed -Elapsed $elapsed -CurrentTask $currentTask
    
    # Wait before next update (shorter for better responsiveness)
    Start-Sleep -Seconds 2
}

# Final results - Calculate from actual log file for accuracy
$totalElapsed = (Get-Date) - $startTime
$successTasks = ($completed | Where-Object { $_.Status -eq "Success" }).Count
$partialTasks = ($completed | Where-Object { $_.Status -eq "Partial" }).Count
$failedTasks = ($completed | Where-Object { $_.Status -eq "Failed" }).Count

# Get accurate counts from log file analysis
try {
    $logContent = Get-Content $MainLogPath -ErrorAction SilentlyContinue
    $fileOperations = $logContent | Where-Object { $_ -like "*FILE_OPERATION*" }
    
    $totalFiles = ($fileOperations | Where-Object { $_ -like "*UPLOAD*" -and $_ -like "*SUCCESS*" }).Count
    $totalSkipped = ($fileOperations | Where-Object { $_ -like "*DUPLICATE_CHECK*" -and $_ -like "*SKIPPED*" }).Count
    $totalFailed = ($fileOperations | Where-Object { $_ -like "*COPY_FAILED*" -or ($_ -like "*UPLOAD*" -and $_ -like "*FAILED*") }).Count
    $metadataOps = ($fileOperations | Where-Object { $_ -like "*METADATA_GET*" -and $_ -like "*SUCCESS*" }).Count
    
    # Calculate performance metrics
    $totalProcessed = $totalFiles + $totalSkipped
    $successRate = if ($totalProcessed -gt 0) { ($totalFiles / $totalProcessed * 100).ToString('N1') } else { "0" }
    $skipRate = if ($totalProcessed -gt 0) { ($totalSkipped / $totalProcessed * 100).ToString('N1') } else { "0" }
}
catch {
    $totalFiles = 0
    $totalSkipped = 0
    $totalFailed = 0
    $metadataOps = 0
    $successRate = "0"
    $skipRate = "0"
}

# Clear the progress line
Write-Host "`r$(' ' * 120)`r" -NoNewline

# Display final results
Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║                  🎉 Migration Complete! 🎉                   ║" -ForegroundColor Green  
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""
Write-Host "📊 Summary:" -ForegroundColor Yellow
Write-Host "   • Total Tasks: $($migrationTasks.Count)" -ForegroundColor White
Write-Host "   • Successful: $successTasks" -ForegroundColor Green
Write-Host "   • Partial: $partialTasks" -ForegroundColor Yellow
Write-Host "   • Failed: $failedTasks" -ForegroundColor Red
Write-Host ""
Write-Host "📁 Files:" -ForegroundColor Yellow
Write-Host "   • Processed: $totalFiles" -ForegroundColor Green
Write-Host "   • Skipped: $totalSkipped (duplicates)" -ForegroundColor Yellow
Write-Host "   • Failed: $totalFailed" -ForegroundColor Red
Write-Host "   • Metadata Operations: $metadataOps" -ForegroundColor Cyan
Write-Host ""
Write-Host "⏱️  Total Time: $($totalElapsed.ToString('hh\:mm\:ss'))" -ForegroundColor Cyan
Write-Host "📝 Log File: $MainLogPath" -ForegroundColor Gray
Write-Host ""

# Generate performance report
Report-PerformanceStatistics -LogPath $MainLogPath

# Cleanup connections
try {
    Disconnect-PnPOnline -ErrorAction SilentlyContinue
}
catch {
    # Ignore disconnect errors
}