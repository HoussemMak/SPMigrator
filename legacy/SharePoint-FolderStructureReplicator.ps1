# SharePoint Folder Structure Replicator
# Recursively creates folder structure from source to destination without copying files
# Inspired by SharePointMigration.ps1 - Focused on structure replication only

param(
    [Parameter(Mandatory = $false)]
    [string]$CsvPath = ".\SharePointLibraries.csv",
    
    [Parameter(Mandatory = $false)]
    [int]$MaxConcurrentJobs = 2,
    
    [Parameter(Mandatory = $false)]
    [switch]$PreserveMetadata,
    
    [Parameter(Mandatory = $false)]
    [switch]$DetailedLogs,
    
    [Parameter(Mandatory = $false)]
    [int]$MaxDepth = 0  # 0 = unlimited, 1 = only direct subfolders, 2 = 2 levels, etc.
)

# Import module if available (for shared functions)
if (Test-Path ".\SharePointMigration.psm1") {
    Import-Module .\SharePointMigration.psm1 -Force -WarningAction SilentlyContinue
}

# Add required assemblies
Add-Type -AssemblyName System.Web

# Configure environment to suppress ALL PnP warnings
$env:PNPPOWERSHELL_UPDATECHECK = "false"
$env:PNP_DISABLETELEMETRY = "true"
$env:PNP_DISABLETELEMETRY = "true"
$global:WarningPreference = 'SilentlyContinue'
$global:ProgressPreference = 'SilentlyContinue'
$global:VerbosePreference = 'SilentlyContinue'
$global:InformationPreference = 'SilentlyContinue'

# Clear screen and show header
Clear-Host
$Host.UI.RawUI.WindowTitle = "SharePoint Folder Structure Replicator"

Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║          📁 SharePoint Folder Structure Replicator 📁       ║" -ForegroundColor Cyan
Write-Host "║              Recursive Folder Creation Tool                  ║" -ForegroundColor Green
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# Configuration
$ClientId = "00000000-0000-0000-0000-000000000000"

# Setup logging
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$logFolder = ".\Logs"
if (-not (Test-Path $logFolder)) { New-Item -ItemType Directory -Path $logFolder | Out-Null }
$MainLogPath = Join-Path $logFolder "FolderReplicator_$timestamp.log"
$ResultsCsvPath = Join-Path $logFolder "ReplicationResults_$timestamp.csv"

Write-Host "⚙️  Configuration:" -ForegroundColor Yellow
Write-Host "   • Concurrent Jobs: $MaxConcurrentJobs" -ForegroundColor White
Write-Host "   • Preserve Metadata: $PreserveMetadata" -ForegroundColor White
Write-Host "   • Detailed Logs: $DetailedLogs" -ForegroundColor White
Write-Host "   • Max Folder Depth: $(if ($MaxDepth -eq 0) { 'Unlimited' } else { $MaxDepth })" -ForegroundColor White
Write-Host ""

# Validate and read CSV
if (-not (Test-Path $CsvPath)) {
    Write-Host "❌ ERROR: CSV file not found: $CsvPath" -ForegroundColor Red
    exit 1
}

$replicationTasks = Import-Csv -Path $CsvPath
if ($replicationTasks.Count -eq 0) {
    Write-Host "❌ ERROR: No replication tasks found in CSV" -ForegroundColor Red
    exit 1
}

Write-Host "📋 Loaded $($replicationTasks.Count) replication tasks" -ForegroundColor Green
Write-Host ""

# Simple progress display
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
    $percent = [math]::Min($percent, 100.0)
    
    # Progress bar
    $barWidth = 30
    $filled = [math]::Floor(($percent / 100) * $barWidth)
    $filled = [math]::Min($filled, $barWidth)
    $empty = [math]::Max(0, $barWidth - $filled)
    $bar = "█" * $filled + "░" * $empty
    
    $progressLine = "Progress: $($percent.ToString('N1').PadLeft(5))% [$bar] | Tasks: $($Completed)/$Total | Running: $Running | ✅ $Success | ❌ $Failed | Time: $($Elapsed.ToString('mm\:ss'))"
    
    if ($CurrentTask) {
        $displayTask = if ($CurrentTask.Length -gt 30) { $CurrentTask.Substring(0, 27) + "..." } else { $CurrentTask }
        $progressLine += " | Current: $displayTask"
    }
    
    Write-Host "`r$progressLine" -ForegroundColor Cyan -NoNewline
}

# Job script for parallel folder structure replication
$JobScript = {
    param($Task, $TaskNumber, $ClientId, $PreserveMetadata, $LogPath, $MaxDepth)
    
    # Suppress all warnings in job context
    $WarningPreference = 'SilentlyContinue'
    $ProgressPreference = 'SilentlyContinue'
    $env:PNPPOWERSHELL_UPDATECHECK = "false"
    $env:PNP_DISABLETELEMETRY = "true"
    
    # Enhanced logging function for job context
    function Write-JobLog {
        param([string]$Message, [string]$LogPath, [string]$LogType = "INFO")
        $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss.fff"
        
        $colorIndicator = switch ($LogType) {
            "SUCCESS" { "🟢" }
            "ERROR" { "🔴" }
            "WARNING" { "⚠️" }
            "FOLDER" { "📁" }
            "METADATA" { "🔵" }
            default { "ℹ️" }
        }
        
        $logMessage = "[$timestamp] [JOB-$TaskNumber] [$LogType] $colorIndicator $Message"
        
        # Thread-safe logging with retries
        $maxRetries = 5
        $retryCount = 0
        
        while ($retryCount -lt $maxRetries) {
            try {
                Add-Content -Path $LogPath -Value $logMessage -ErrorAction Stop
                break
            }
            catch {
                $retryCount++
                if ($retryCount -ge $maxRetries) { break }
                Start-Sleep -Milliseconds (100 * $retryCount)
            }
        }
    }
    
    function Write-JobFolderLog {
        param([string]$Operation, [string]$FolderPath, [string]$Status, [string]$Details = "", [string]$LogPath)
        
        $logType = switch ($Operation) {
            "CREATE" { if ($Status -eq "SUCCESS") { "SUCCESS" } else { "FOLDER" } }
            "EXISTS" { "WARNING" }
            "METADATA" { "METADATA" }
            default { "FOLDER" }
        }
        
        $logEntry = "FOLDER: $Operation | PATH: $FolderPath | STATUS: $Status"
        if ($Details) { $logEntry += " | DETAILS: $Details" }
        Write-JobLog -Message $logEntry -LogPath $LogPath -LogType $logType
    }
    
    # URL safe decode function
    function Safe-UrlDecode {
        param([string]$EncodedString)
        if ([string]::IsNullOrEmpty($EncodedString)) { return $EncodedString }
        try {
            $temp = $EncodedString -replace '\+', '___PLUS___'
            $decoded = [System.Web.HttpUtility]::UrlDecode($temp)
            return $decoded -replace '___PLUS___', '+'
        }
        catch {
            return $EncodedString
        }
    }
    
    # Parse SharePoint path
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
    
    # Get folder metadata
    function Get-FolderMetadata {
        param([string]$FolderUrl, [string]$LogPath)
        
        try {
            $folder = Get-PnPFolder -Url $FolderUrl -AsListItem -ErrorAction SilentlyContinue
            $metadata = @{}
            
            if ($folder) {
                $fields = @("Title", "Description")
                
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
                
                Write-JobFolderLog -Operation "METADATA" -FolderPath $FolderUrl -Status "SUCCESS" -Details "Retrieved $($metadata.Count) metadata fields" -LogPath $LogPath
            }
            
            return $metadata
        }
        catch {
            Write-JobFolderLog -Operation "METADATA" -FolderPath $FolderUrl -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
            return @{}
        }
    }
    
    # Recursively scan folder structure with depth limit
    function Get-FolderStructure {
        param(
            [string]$FolderUrl,
            [string]$LogPath,
            [string]$RelativePath = "",
            [int]$CurrentDepth = 0,
            [int]$MaxDepth = 0
        )
        
        $folders = @()
        
        try {
            Write-JobLog -Message "Scanning folder (depth $CurrentDepth): $FolderUrl" -LogPath $LogPath -LogType "FOLDER"
            
            $folder = Get-PnPFolder -Url $FolderUrl -Includes Folders -ErrorAction Stop
            
            foreach ($subFolder in $folder.Folders) {
                if ($subFolder.Name -notin @("Forms", "Attachments", "_vti_cnf")) {
                    $subRelativePath = if ($RelativePath) { "$RelativePath/$($subFolder.Name)" } else { $subFolder.Name }
                    
                    $folders += @{
                        Path = $subRelativePath
                        ServerRelativeUrl = $subFolder.ServerRelativeUrl
                        Name = $subFolder.Name
                        Depth = $CurrentDepth + 1
                    }
                    
                    Write-JobLog -Message "Found subfolder (depth $($CurrentDepth + 1)): $subRelativePath" -LogPath $LogPath -LogType "FOLDER"
                    
                    # Check depth limit before recursing
                    $shouldRecurse = ($MaxDepth -eq 0) -or (($CurrentDepth + 1) -lt $MaxDepth)
                    
                    if ($shouldRecurse) {
                        # Recursively get subfolders
                        try {
                            $subResults = Get-FolderStructure -FolderUrl $subFolder.ServerRelativeUrl -LogPath $LogPath -RelativePath $subRelativePath -CurrentDepth ($CurrentDepth + 1) -MaxDepth $MaxDepth
                            $folders += $subResults
                        }
                        catch {
                            Write-JobLog -Message "Warning: Cannot access subfolder $($subFolder.Name): $($_.Exception.Message)" -LogPath $LogPath -LogType "WARNING"
                        }
                    }
                    else {
                        Write-JobLog -Message "Depth limit reached at level $($CurrentDepth + 1), skipping deeper subfolders of: $subRelativePath" -LogPath $LogPath -LogType "WARNING"
                    }
                }
            }
            
        }
        catch {
            Write-JobLog -Message "Error scanning folder $FolderUrl : $($_.Exception.Message)" -LogPath $LogPath -LogType "ERROR"
        }
        
        return $folders
    }
    
    # Create folder with metadata
    function Create-DestinationFolder {
        param(
            [string]$FolderPath,
            [hashtable]$Metadata,
            [string]$LibraryName,
            [string]$LogPath
        )
        
        try {
            Write-JobFolderLog -Operation "CREATE" -FolderPath $FolderPath -Status "ATTEMPTING" -LogPath $LogPath
            
            # Check if folder already exists
            $existingFolder = Get-PnPFolder -Url $FolderPath -ErrorAction SilentlyContinue
            if ($existingFolder) {
                Write-JobFolderLog -Operation "EXISTS" -FolderPath $FolderPath -Status "SKIPPED" -Details "Folder already exists" -LogPath $LogPath
                return $true
            }
            
            # Create folder
            $createdFolder = Resolve-PnPFolder -SiteRelativePath $FolderPath -ErrorAction Stop
            Write-JobFolderLog -Operation "CREATE" -FolderPath $FolderPath -Status "SUCCESS" -LogPath $LogPath
            
            # Apply metadata if available
            if ($Metadata -and $Metadata.Count -gt 0) {
                try {
                    $folderItem = Get-PnPFolder -Url $FolderPath -AsListItem -ErrorAction Stop
                    
                    # Filter settable metadata
                    $settableMetadata = @{}
                    $systemFields = @("Created", "Modified", "Author", "Editor", "FileLeafRef", "FileDirRef", "FileRef")
                    
                    foreach ($key in $Metadata.Keys) {
                        if ($key -notin $systemFields) {
                            $settableMetadata[$key] = $Metadata[$key]
                        }
                    }
                    
                    if ($settableMetadata.Count -gt 0) {
                        Set-PnPListItem -List (Get-PnPList -Identity $LibraryName) -Identity $folderItem.Id -Values $settableMetadata -ErrorAction Stop
                        Write-JobFolderLog -Operation "METADATA" -FolderPath $FolderPath -Status "SUCCESS" -Details "Applied $($settableMetadata.Count) metadata fields" -LogPath $LogPath
                    }
                }
                catch {
                    Write-JobFolderLog -Operation "METADATA" -FolderPath $FolderPath -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
                }
            }
            
            return $true
            
        }
        catch {
            Write-JobFolderLog -Operation "CREATE" -FolderPath $FolderPath -Status "FAILED" -Details $_.Exception.Message -LogPath $LogPath
            return $false
        }
    }
    
    $result = @{
        TaskNumber = $TaskNumber
        SourceFolder = $Task.SourceFolder
        DestinationFolder = $Task.DestinationFolder
        Status = "Failed"
        FoldersCreated = 0
        FoldersSkipped = 0
        TotalFolders = 0
        Error = ""
    }
    
    try {
        Write-JobLog -Message "Starting folder structure replication..." -LogPath $LogPath
        Write-JobLog -Message "Source: $($Task.SourceFolder)" -LogPath $LogPath
        Write-JobLog -Message "Destination: $($Task.DestinationFolder)" -LogPath $LogPath
        
        # Parse URLs
        $sourceInfo = Parse-Path -Path $Task.SourceFolder
        $destInfo = Parse-Path -Path $Task.DestinationFolder
        
        Write-JobLog -Message "Parsed source: Site=$($sourceInfo.SiteURL), Library=$($sourceInfo.LibraryName), Path=$($sourceInfo.FolderPath)" -LogPath $LogPath
        Write-JobLog -Message "Parsed destination: Site=$($destInfo.SiteURL), Library=$($destInfo.LibraryName), Path=$($destInfo.FolderPath)" -LogPath $LogPath
        
        # Connect to source site
        Write-JobLog -Message "Connecting to source site..." -LogPath $LogPath
        Connect-PnPOnline -Url $sourceInfo.SiteURL -Interactive -ClientId $ClientId -WarningAction SilentlyContinue
        
        $web = Get-PnPWeb
        $sourceFolderUrl = "/$($web.ServerRelativeUrl)/$($sourceInfo.LibraryName)/$($sourceInfo.FolderPath)".Replace("//", "/").TrimEnd('/')
        
        Write-JobLog -Message "Source folder URL: $sourceFolderUrl" -LogPath $LogPath
        
        # Verify source folder exists before scanning
        Write-JobLog -Message "Verifying source folder exists..." -LogPath $LogPath
        $sourceFolder = Get-PnPFolder -Url $sourceFolderUrl -ErrorAction SilentlyContinue
        
        if (-not $sourceFolder) {
            Write-JobLog -Message "ERROR: Source folder not found at: $sourceFolderUrl" -LogPath $LogPath -LogType "ERROR"
            Write-JobLog -Message "Possible reasons: 1) Folder doesn't exist, 2) No access permissions, 3) URL format incorrect" -LogPath $LogPath -LogType "ERROR"
            throw "Source folder not found: $sourceFolderUrl. Please verify the folder exists and you have access."
        }
        
        Write-JobLog -Message "Source folder verified successfully" -LogPath $LogPath -LogType "SUCCESS"
        
        # Get folder structure from source
        if ($MaxDepth -gt 0) {
            Write-JobLog -Message "Scanning source folder structure (max depth: $MaxDepth)..." -LogPath $LogPath
        }
        else {
            Write-JobLog -Message "Scanning source folder structure (unlimited depth)..." -LogPath $LogPath
        }
        $folders = Get-FolderStructure -FolderUrl $sourceFolderUrl -LogPath $LogPath -CurrentDepth 0 -MaxDepth $MaxDepth
        
        $result.TotalFolders = $folders.Count
        Write-JobLog -Message "Found $($folders.Count) folders in source" -LogPath $LogPath -LogType "SUCCESS"
        
        # Connect to destination site
        Write-JobLog -Message "Connecting to destination site..." -LogPath $LogPath
        Connect-PnPOnline -Url $destInfo.SiteURL -Interactive -ClientId $ClientId -WarningAction SilentlyContinue
        
        # Ensure destination library exists
        $destLib = Get-PnPList -Identity $destInfo.LibraryName -ErrorAction SilentlyContinue
        if (-not $destLib) {
            Write-JobLog -Message "Creating destination library: $($destInfo.LibraryName)" -LogPath $LogPath -LogType "WARNING"
            New-PnPList -Title $destInfo.LibraryName -Template DocumentLibrary | Out-Null
            Write-JobLog -Message "Created destination library: $($destInfo.LibraryName)" -LogPath $LogPath -LogType "SUCCESS"
        }
        
        # Create base destination folder if specified
        if ($destInfo.FolderPath) {
            $baseFolderPath = "$($destInfo.LibraryName)/$($destInfo.FolderPath)".Replace("//", "/")
            Write-JobLog -Message "Creating base destination folder: $baseFolderPath" -LogPath $LogPath
            Resolve-PnPFolder -SiteRelativePath $baseFolderPath -ErrorAction Stop | Out-Null
            Write-JobLog -Message "Base folder ready: $baseFolderPath" -LogPath $LogPath -LogType "SUCCESS"
        }
        
        # Create folders in destination
        Write-JobLog -Message "Creating $($folders.Count) folders in destination..." -LogPath $LogPath
        
        $foldersCreated = 0
        $foldersSkipped = 0
        
        foreach ($folder in $folders) {
            # Build destination folder path
            $destFolderPath = if ($destInfo.FolderPath) {
                "$($destInfo.LibraryName)/$($destInfo.FolderPath)/$($folder.Path)"
            }
            else {
                "$($destInfo.LibraryName)/$($folder.Path)"
            }
            $destFolderPath = $destFolderPath.Replace("//", "/")
            
            # Get source folder metadata if requested
            $folderMetadata = @{}
            if ($PreserveMetadata) {
                Connect-PnPOnline -Url $sourceInfo.SiteURL -Interactive -ClientId $ClientId -WarningAction SilentlyContinue
                $folderMetadata = Get-FolderMetadata -FolderUrl $folder.ServerRelativeUrl -LogPath $LogPath
                Connect-PnPOnline -Url $destInfo.SiteURL -Interactive -ClientId $ClientId -WarningAction SilentlyContinue
            }
            
            # Check if folder already exists before creating
            $existingFolder = Get-PnPFolder -Url $destFolderPath -ErrorAction SilentlyContinue
            if ($existingFolder) {
                $foldersSkipped++
                Write-JobFolderLog -Operation "EXISTS" -FolderPath $destFolderPath -Status "SKIPPED" -Details "Folder already exists" -LogPath $LogPath
            }
            else {
                # Create folder
                $created = Create-DestinationFolder -FolderPath $destFolderPath -Metadata $folderMetadata -LibraryName $destInfo.LibraryName -LogPath $LogPath
                if ($created) {
                    $foldersCreated++
                }
            }
        }
        
        $result.FoldersCreated = $foldersCreated
        $result.FoldersSkipped = $foldersSkipped
        $result.Status = "Success"
        
        Write-JobLog -Message "Replication completed successfully!" -LogPath $LogPath -LogType "SUCCESS"
        Write-JobLog -Message "Summary: Total=$($folders.Count), Created=$foldersCreated, Skipped=$foldersSkipped" -LogPath $LogPath -LogType "SUCCESS"
        
    }
    catch {
        $result.Error = $_.Exception.Message
        Write-JobLog -Message "Task failed: $($_.Exception.Message)" -LogPath $LogPath -LogType "ERROR"
    }
    
    return $result
}

# Main processing loop
Write-Host "🚀 Starting parallel folder replication with $MaxConcurrentJobs concurrent jobs..." -ForegroundColor Green
Write-Host ""

$jobs = @()
$completed = [System.Collections.ArrayList]::new()
$taskQueue = New-Object System.Collections.Queue
foreach ($task in $replicationTasks) { $taskQueue.Enqueue($task) }
$taskCounter = 0
$startTime = Get-Date

# Initial progress display
Show-Progress -Total $replicationTasks.Count -Completed 0 -Running 0 -Success 0 -Failed 0 -Elapsed ([timespan]::Zero)

while ($taskQueue.Count -gt 0 -or $jobs.Count -gt 0) {
    # Start new jobs
    while ($jobs.Count -lt $MaxConcurrentJobs -and $taskQueue.Count -gt 0) {
        $task = $taskQueue.Dequeue()
        $taskCounter++
        
        $job = Start-Job -ScriptBlock $JobScript -ArgumentList $task, $taskCounter, $ClientId, $PreserveMetadata, $MainLogPath, $MaxDepth -InitializationScript {
            $env:PNPPOWERSHELL_UPDATECHECK = "false"
            $env:PNP_DISABLETELEMETRY = "true"
            $env:PNP_DISABLETELEMETRY = "true"
            $global:WarningPreference = 'SilentlyContinue'
            $global:ProgressPreference = 'SilentlyContinue'
        } 2>$null
        
        $jobs += @{ Job = $job; TaskNumber = $taskCounter; Task = $task; StartTime = Get-Date }
        
        if ($DetailedLogs) {
            $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            Add-Content -Path $MainLogPath -Value "[$timestamp] Started job $taskCounter" -ErrorAction SilentlyContinue
        }
    }
    
    # Check for completed jobs
    $finishedJobs = $jobs | Where-Object { $_.Job.State -eq 'Completed' -or $_.Job.State -eq 'Failed' }
    
    foreach ($finishedJob in $finishedJobs) {
        $result = Receive-Job -Job $finishedJob.Job -ErrorAction SilentlyContinue
        Remove-Job -Job $finishedJob.Job
        
        if ($result) {
            $completed.Add($result) | Out-Null
            
            if ($DetailedLogs) {
                $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                Add-Content -Path $MainLogPath -Value "[$timestamp] Task $($result.TaskNumber) completed: $($result.Status) - Created=$($result.FoldersCreated), Skipped=$($result.FoldersSkipped), Total=$($result.TotalFolders)" -ErrorAction SilentlyContinue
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
    
    Show-Progress -Total $replicationTasks.Count -Completed $completed.Count -Running $jobs.Count -Success $success -Failed $failed -Elapsed $elapsed -CurrentTask $currentTask
    
    Start-Sleep -Seconds 2
}

# Clear progress line
Write-Host ""
Write-Host ""

# Final results
$totalElapsed = (Get-Date) - $startTime
$successTasks = ($completed | Where-Object { $_.Status -eq "Success" }).Count
$failedTasks = ($completed | Where-Object { $_.Status -eq "Failed" }).Count
$totalFoldersCreated = ($completed | Measure-Object -Property FoldersCreated -Sum).Sum
$totalFoldersSkipped = ($completed | Measure-Object -Property FoldersSkipped -Sum).Sum
$totalFolders = ($completed | Measure-Object -Property TotalFolders -Sum).Sum

# Display final results
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║              🎉 Folder Replication Complete! 🎉              ║" -ForegroundColor Green  
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""
Write-Host "📊 Summary:" -ForegroundColor Yellow
Write-Host "   • Total Tasks: $($replicationTasks.Count)" -ForegroundColor White
Write-Host "   • Successful: $successTasks" -ForegroundColor Green
Write-Host "   • Failed: $failedTasks" -ForegroundColor Red
Write-Host ""
Write-Host "📁 Folders:" -ForegroundColor Yellow
Write-Host "   • Total Found: $totalFolders" -ForegroundColor White
Write-Host "   • Created: $totalFoldersCreated" -ForegroundColor Green
Write-Host "   • Skipped (already exist): $totalFoldersSkipped" -ForegroundColor Yellow
Write-Host ""
Write-Host "⏱️  Total Time: $($totalElapsed.ToString('hh\:mm\:ss'))" -ForegroundColor Cyan
Write-Host "📝 Log File: $MainLogPath" -ForegroundColor Gray
Write-Host ""

# Export results
$completed | Export-Csv -Path $ResultsCsvPath -NoTypeInformation
Write-Host "📋 Results saved to: $ResultsCsvPath" -ForegroundColor Yellow
Write-Host ""

# Show failed tasks if any
if ($failedTasks -gt 0) {
    Write-Host "❌ Failed Tasks:" -ForegroundColor Red
    $completed | Where-Object { $_.Status -eq "Failed" } | ForEach-Object {
        $sourceName = ($_.SourceFolder -split '/')[-1]
        Write-Host "   • $sourceName - Error: $($_.Error)" -ForegroundColor Red
    }
    Write-Host ""
    Write-Host "💡 Tip: Check the log file for detailed error information" -ForegroundColor Yellow
}

# Performance metrics
if ($totalFolders -gt 0) {
    $avgTimePerFolder = $totalElapsed.TotalSeconds / $totalFolders
    $foldersPerMinute = 60 / $avgTimePerFolder
    
    Write-Host ""
    Write-Host "📊 Performance Metrics:" -ForegroundColor Yellow
    Write-Host "   • Average time per folder: $($avgTimePerFolder.ToString('N2')) seconds" -ForegroundColor White
    Write-Host "   • Folders per minute: $($foldersPerMinute.ToString('N1'))" -ForegroundColor White
    if ($totalFoldersCreated -gt 0) {
        $creationRate = ($totalFoldersCreated / $totalFolders * 100).ToString('N1')
        Write-Host "   • Creation rate: $creationRate%" -ForegroundColor Green
    }
}

Write-Host ""
Write-Host "✅ Folder structure replication completed successfully!" -ForegroundColor Green
Write-Host ""

# Cleanup connections
try {
    Disconnect-PnPOnline -ErrorAction SilentlyContinue
}
catch {
    # Ignore disconnect errors
}

