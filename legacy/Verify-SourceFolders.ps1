# Verify Source Folders Script
# Checks if all source folders in CSV exist before running replication

param(
    [Parameter(Mandatory = $false)]
    [string]$CsvPath = ".\FolderStructure-Sample.csv"
)

# Configuration
$ClientId = "00000000-0000-0000-0000-000000000000"

# Suppress warnings
$env:PNPPOWERSHELL_UPDATECHECK = "false"
$env:PNP_DISABLETELEMETRY = "true"
$global:WarningPreference = 'SilentlyContinue'
$global:ProgressPreference = 'SilentlyContinue'

# Add required assemblies
Add-Type -AssemblyName System.Web

Clear-Host
Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║          🔍 Source Folder Verification Tool 🔍              ║" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# Validate CSV
if (-not (Test-Path $CsvPath)) {
    Write-Host "❌ ERROR: CSV file not found: $CsvPath" -ForegroundColor Red
    exit 1
}

$tasks = Import-Csv -Path $CsvPath
if ($tasks.Count -eq 0) {
    Write-Host "❌ ERROR: No tasks found in CSV" -ForegroundColor Red
    exit 1
}

Write-Host "📋 Found $($tasks.Count) tasks to verify" -ForegroundColor Green
Write-Host ""

# URL parsing function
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

# Results tracking
$results = @()
$taskNum = 0

foreach ($task in $tasks) {
    $taskNum++
    
    Write-Host "─────────────────────────────────────────────────────────────" -ForegroundColor Gray
    Write-Host "Task $taskNum of $($tasks.Count)" -ForegroundColor Yellow
    Write-Host "Source: $($task.SourceFolder)" -ForegroundColor White
    Write-Host ""
    
    try {
        # Parse URL
        $sourceInfo = Parse-Path -Path $task.SourceFolder
        
        Write-Host "  📍 Parsed components:" -ForegroundColor Cyan
        Write-Host "     • Site: $($sourceInfo.SiteURL)" -ForegroundColor Gray
        Write-Host "     • Library: $($sourceInfo.LibraryName)" -ForegroundColor Gray
        Write-Host "     • Folder Path: $($sourceInfo.FolderPath)" -ForegroundColor Gray
        Write-Host ""
        
        # Connect to site
        Write-Host "  🔗 Connecting to site..." -ForegroundColor Cyan
        Connect-PnPOnline -Url $sourceInfo.SiteURL -Interactive -ClientId $ClientId -WarningAction SilentlyContinue
        
        $web = Get-PnPWeb
        $folderUrl = "/$($web.ServerRelativeUrl)/$($sourceInfo.LibraryName)/$($sourceInfo.FolderPath)".Replace("//", "/").TrimEnd('/')
        
        Write-Host "  📂 Checking folder: $folderUrl" -ForegroundColor Cyan
        
        # Try to get the folder
        $folder = Get-PnPFolder -Url $folderUrl -ErrorAction SilentlyContinue
        
        if ($folder) {
            Write-Host "  ✅ SUCCESS: Folder exists!" -ForegroundColor Green
            Write-Host "     • Name: $($folder.Name)" -ForegroundColor Gray
            Write-Host "     • Item Count: $($folder.ItemCount)" -ForegroundColor Gray
            
            # Try to get subfolders count
            $folderWithFolders = Get-PnPFolder -Url $folderUrl -Includes Folders -ErrorAction SilentlyContinue
            if ($folderWithFolders) {
                $subFolderCount = ($folderWithFolders.Folders | Where-Object { $_.Name -notin @("Forms", "Attachments", "_vti_cnf") }).Count
                Write-Host "     • Subfolders: $subFolderCount" -ForegroundColor Gray
            }
            
            $results += [PSCustomObject]@{
                TaskNumber = $taskNum
                SourceFolder = $task.SourceFolder
                Status = "✅ Exists"
                FolderName = $folder.Name
                ItemCount = $folder.ItemCount
                ServerRelativeUrl = $folderUrl
                Error = ""
            }
        }
        else {
            Write-Host "  ❌ FAILED: Folder not found!" -ForegroundColor Red
            Write-Host "     The folder does not exist at: $folderUrl" -ForegroundColor Yellow
            Write-Host ""
            Write-Host "  💡 Possible reasons:" -ForegroundColor Yellow
            Write-Host "     1. Folder doesn't exist at this location" -ForegroundColor Gray
            Write-Host "     2. Typo in the folder name" -ForegroundColor Gray
            Write-Host "     3. No read permissions on the folder" -ForegroundColor Gray
            Write-Host "     4. Library name is incorrect" -ForegroundColor Gray
            
            # Try to check if library exists
            Write-Host ""
            Write-Host "  🔍 Checking if library exists..." -ForegroundColor Cyan
            $library = Get-PnPList -Identity $sourceInfo.LibraryName -ErrorAction SilentlyContinue
            if ($library) {
                Write-Host "     ✅ Library '$($sourceInfo.LibraryName)' exists" -ForegroundColor Green
                Write-Host "     ❌ But the folder path doesn't exist in this library" -ForegroundColor Red
            }
            else {
                Write-Host "     ❌ Library '$($sourceInfo.LibraryName)' NOT found!" -ForegroundColor Red
                Write-Host "        Available libraries:" -ForegroundColor Yellow
                $libs = Get-PnPList | Where-Object { $_.BaseTemplate -eq 101 } | Select-Object -First 5 -ExpandProperty Title
                foreach ($lib in $libs) {
                    Write-Host "        • $lib" -ForegroundColor Gray
                }
            }
            
            $results += [PSCustomObject]@{
                TaskNumber = $taskNum
                SourceFolder = $task.SourceFolder
                Status = "❌ Not Found"
                FolderName = ""
                ItemCount = 0
                ServerRelativeUrl = $folderUrl
                Error = "Folder not found"
            }
        }
        
        Disconnect-PnPOnline -ErrorAction SilentlyContinue
        
    }
    catch {
        Write-Host "  ❌ ERROR: $($_.Exception.Message)" -ForegroundColor Red
        
        $results += [PSCustomObject]@{
            TaskNumber = $taskNum
            SourceFolder = $task.SourceFolder
            Status = "❌ Error"
            FolderName = ""
            ItemCount = 0
            ServerRelativeUrl = ""
            Error = $_.Exception.Message
        }
    }
    
    Write-Host ""
}

# Summary
Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║                    Verification Summary                      ║" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

$successCount = ($results | Where-Object { $_.Status -eq "✅ Exists" }).Count
$failedCount = ($results | Where-Object { $_.Status -ne "✅ Exists" }).Count

Write-Host "📊 Results:" -ForegroundColor Yellow
Write-Host "   • Total Tasks: $($results.Count)" -ForegroundColor White
Write-Host "   • Found: $successCount" -ForegroundColor Green
Write-Host "   • Not Found: $failedCount" -ForegroundColor Red
Write-Host ""

if ($failedCount -gt 0) {
    Write-Host "❌ Failed Tasks:" -ForegroundColor Red
    Write-Host ""
    
    $results | Where-Object { $_.Status -ne "✅ Exists" } | ForEach-Object {
        Write-Host "  Task $($_.TaskNumber):" -ForegroundColor Yellow
        Write-Host "    Source: $($_.SourceFolder)" -ForegroundColor Gray
        Write-Host "    Status: $($_.Status)" -ForegroundColor Red
        if ($_.Error) {
            Write-Host "    Error: $($_.Error)" -ForegroundColor Red
        }
        Write-Host ""
    }
    
    Write-Host "⚠️  WARNING: Some source folders were not found!" -ForegroundColor Yellow
    Write-Host "   Please fix these before running the replication." -ForegroundColor Yellow
}
else {
    Write-Host "✅ All source folders verified successfully!" -ForegroundColor Green
    Write-Host "   You can proceed with the replication." -ForegroundColor Green
}

Write-Host ""

# Export results
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$outputPath = ".\Logs\VerificationResults_$timestamp.csv"
if (-not (Test-Path ".\Logs")) { New-Item -ItemType Directory -Path ".\Logs" | Out-Null }

$results | Export-Csv -Path $outputPath -NoTypeInformation
Write-Host "📄 Results saved to: $outputPath" -ForegroundColor Cyan
Write-Host ""

# Return exit code based on results
if ($failedCount -gt 0) {
    exit 1
}
else {
    exit 0
}

