# PowerShell script to run SharePoint migrations in separate terminals
# Each CSV file will be processed in its own PowerShell window

# Set the working directory
$workingDir = "C:\wartung\SP-Site-MigratorV1 - New"
$csvDir = "Individual_CSVs"

# Get all CSV files from the Individual_CSVs directory
$csvFiles = Get-ChildItem -Path $csvDir -Filter "*.csv" | Sort-Object Name

Write-Host "Found $($csvFiles.Count) CSV files to process..."
Write-Host "Working Directory: $workingDir"
Write-Host ""

# Process each CSV file in a separate terminal
foreach ($csvFile in $csvFiles) {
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
    Start-Sleep -Seconds 2
}

Write-Host ""
Write-Host "Completed! Opened $($csvFiles.Count) separate PowerShell terminals."
Write-Host "Each terminal is running a SharePoint migration for one CSV file."
Write-Host ""
Write-Host "Note: Each terminal will remain open after completion so you can review the results."
Write-Host "You can close them manually when you're done reviewing the migration logs." 