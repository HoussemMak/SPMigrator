# PowerShell script to create individual CSV files from SharePointLibraries.csv
# Each file will contain the header row and one data row

# Read the CSV file
$csvPath = "SharePointLibraries.csv"
$csvContent = Get-Content $csvPath -Encoding UTF8

# Get the header row (first line)
$header = $csvContent[0]

# Create output directory if it doesn't exist
$outputDir = "Individual_CSVs"
if (!(Test-Path $outputDir)) {
    New-Item -ItemType Directory -Path $outputDir | Out-Null
    Write-Host "Created output directory: $outputDir"
}

# Process each data row (skip the header)
for ($i = 1; $i -lt $csvContent.Count; $i++) {
    $dataRow = $csvContent[$i]
    
    # Create filename based on the row number
    $filename = "Row_$($i)_$(Get-Date -Format 'yyyyMMdd_HHmmss').csv"
    $filePath = Join-Path $outputDir $filename
    
    # Create the content with header and data row
    $fileContent = @($header, $dataRow)
    
    # Write to file
    $fileContent | Out-File -FilePath $filePath -Encoding UTF8
    
    Write-Host "Created: $filename"
}

Write-Host "`nCompleted! Created $($csvContent.Count - 1) individual CSV files in the '$outputDir' directory."
Write-Host "Each file contains the header row and one data row from the original SharePointLibraries.csv file." 