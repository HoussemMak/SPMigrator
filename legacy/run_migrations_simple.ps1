# Simple PowerShell script to run SharePoint migrations with user-defined number of terminals
# Each CSV file will be processed in its own PowerShell window

# Set the working directory
$workingDir = "C:\wartung\SP-Site-MigratorV1 - New"
$csvDir = "Individual_CSVs"

# Get CSV files from the latest batch
$csvFiles = Get-ChildItem -Path $csvDir -Filter "Row_*_20250824_223427.csv" | Sort-Object Name

Write-Host "Found $($csvFiles.Count) CSV files available for processing..."
Write-Host "Working Directory: $workingDir"
Write-Host ""

# Ask user how many terminals to open
$maxTerminals = Read-Host "How many PowerShell terminals should run simultaneously? (Available: 1 to $($csvFiles.Count))"

# Validate input
if ($maxTerminals -notmatch '^\d+$' -or [int]$maxTerminals -lt 1 -or [int]$maxTerminals -gt $csvFiles.Count) {
    Write-Host "Invalid input. Please enter a number between 1 and $($csvFiles.Count)." -ForegroundColor Red
    exit
}

$maxTerminals = [int]$maxTerminals

# Select the specified number of files
$selectedFiles = $csvFiles | Select-Object -First $maxTerminals

Write-Host "`nProcessing $maxTerminals CSV files..."
Write-Host "Files to process:"
$selectedFiles | ForEach-Object { Write-Host "  - $($_.Name)" }
Write-Host ""

# Process each selected CSV file in a separate terminal
foreach ($csvFile in $selectedFiles) {
    $csvPath = $csvFile.FullName
    $csvName = $csvFile.Name
    
    Write-Host "Starting migration for: $csvName"
    
    # Build the command to run
    $command = "cd '$workingDir'; .\SharePointMigration.ps1 -MaxConcurrentJobs 1 -SkipExistingFolders -SkipIdenticalFolders -CsvPath '$csvPath'"
    
    # Start a new PowerShell process with the command
    Start-Process -FilePath "pwsh" -ArgumentList "-NoExit", "-Command", $command -WindowStyle Normal
    
    Write-Host "Opened new terminal for: $csvName"
    Write-Host "Command: $command"
    Write-Host "---"
    
    # Small delay to avoid overwhelming the system
    Start-Sleep -Seconds 3
}

Write-Host ""
Write-Host "Completed! Opened $maxTerminals separate PowerShell terminals."
Write-Host "Each terminal is running a SharePoint migration for one CSV file."
Write-Host ""
Write-Host "Note: Each terminal will remain open after completion so you can review the results."
Write-Host "You can close them manually when you're done reviewing the migration logs."
Write-Host ""
Write-Host "To process more files, run this script again with a different number." 