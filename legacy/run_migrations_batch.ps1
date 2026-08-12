# PowerShell script to run SharePoint migrations in separate terminals
# Processes CSV files in batches to avoid overwhelming the system

# Set the working directory
$workingDir = "C:\wartung\SP-Site-MigratorV1 - New"
$csvDir = "Individual_CSVs"

# Get all CSV files from the Individual_CSVs directory (only the latest ones)
$csvFiles = Get-ChildItem -Path $csvDir -Filter "Row_*_20250824_223427.csv" | Sort-Object Name

Write-Host "Found $($csvFiles.Count) CSV files to process..."
Write-Host "Working Directory: $workingDir"
Write-Host ""

# Ask user how many terminals to open simultaneously
$maxSimultaneous = Read-Host "How many PowerShell terminals should run simultaneously? (Recommended: 3-5)"

# Process CSV files in batches
$batchSize = [int]$maxSimultaneous
$totalFiles = $csvFiles.Count
$currentIndex = 0

while ($currentIndex -lt $totalFiles) {
    $batch = $csvFiles | Select-Object -Skip $currentIndex -First $batchSize
    
    Write-Host "`nStarting batch of $($batch.Count) files (Files $($currentIndex + 1) to $([Math]::Min($currentIndex + $batchSize, $totalFiles)))..."
    
    foreach ($csvFile in $batch) {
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
        
        # Small delay between opening terminals
        Start-Sleep -Seconds 1
    }
    
    $currentIndex += $batchSize
    
    if ($currentIndex -lt $totalFiles) {
        Write-Host "`nWaiting for user input before starting next batch..."
        Write-Host "Press Enter to continue with next batch, or type 'stop' to exit..."
        $userInput = Read-Host
        if ($userInput -eq "stop") {
            break
        }
    }
}

Write-Host ""
Write-Host "Completed! Processed $($csvFiles.Count) CSV files."
Write-Host "Each terminal will remain open after completion so you can review the results."
Write-Host "You can close them manually when you're done reviewing the migration logs." 