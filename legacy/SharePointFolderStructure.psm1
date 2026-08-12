# SharePoint Folder Structure Module
# Provides reusable functions for folder structure scanning and replication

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

# Parse SharePoint folder path into components
function Parse-SharePointPath {
    param([string]$FolderPath)
    
    try {
        $uri = [System.Uri]$FolderPath
        $segments = $uri.AbsolutePath.Split('/') | Where-Object { $_ -ne '' }
        
        $sitesIndex = [array]::IndexOf($segments, 'sites')
        if ($sitesIndex -eq -1) { throw "Invalid SharePoint URL - 'sites' not found in path" }
        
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

# Get folder metadata
function Get-SharePointFolderMetadata {
    param(
        [string]$FolderUrl,
        [string]$LogPath = ""
    )
    
    try {
        $folder = Get-PnPFolder -Url $FolderUrl -AsListItem -ErrorAction SilentlyContinue
        $metadata = @{}
        
        if ($folder) {
            # Standard folder metadata fields
            $fields = @("Title", "Description", "Author", "Editor", "Created", "Modified")
            
            foreach ($field in $fields) {
                if ($folder.FieldValues.ContainsKey($field) -and $folder.FieldValues[$field] -ne $null) {
                    $value = $folder.FieldValues[$field]
                    
                    # Handle different field types
                    if ($value -and $value.GetType().Name -eq "FieldLookupValue") {
                        $metadata[$field] = $value.LookupValue
                    }
                    elseif ($value -and $value.GetType().Name -eq "FieldUserValue") {
                        $metadata[$field] = $value.Email
                    }
                    elseif ($value -is [DateTime]) {
                        $metadata[$field] = $value.ToString("yyyy-MM-dd HH:mm:ss")
                    }
                    else {
                        $metadata[$field] = $value
                    }
                }
            }
        }
        
        return $metadata
    }
    catch {
        if ($LogPath) {
            $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            Add-Content -Path $LogPath -Value "[$timestamp] Warning: Could not get folder metadata for $FolderUrl : $($_.Exception.Message)" -ErrorAction SilentlyContinue
        }
        return @{}
    }
}

# Recursively scan folder structure
function Get-SharePointFolderStructure {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FolderUrl,
        
        [string]$RelativePath = "",
        
        [string]$LogPath = "",
        
        [switch]$IncludeMetadata,
        
        [string[]]$ExcludeFolders = @("Forms", "Attachments", "_vti_cnf")
    )
    
    $folders = @()
    
    try {
        if ($LogPath) {
            $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            Add-Content -Path $LogPath -Value "[$timestamp] Scanning folder: $FolderUrl" -ErrorAction SilentlyContinue
        }
        
        # Get folder with subfolders
        $folder = Get-PnPFolder -Url $FolderUrl -Includes Folders -ErrorAction Stop
        
        # Process each subfolder
        foreach ($subFolder in $folder.Folders) {
            # Skip system and excluded folders
            if ($subFolder.Name -in $ExcludeFolders) {
                continue
            }
            
            $subRelativePath = if ($RelativePath) { 
                "$RelativePath/$($subFolder.Name)" 
            }
            else { 
                $subFolder.Name 
            }
            
            # Create folder info object
            $folderInfo = @{
                Name = $subFolder.Name
                Path = $subRelativePath
                ServerRelativeUrl = $subFolder.ServerRelativeUrl
                ItemCount = $subFolder.ItemCount
            }
            
            # Add metadata if requested
            if ($IncludeMetadata) {
                $metadata = Get-SharePointFolderMetadata -FolderUrl $subFolder.ServerRelativeUrl -LogPath $LogPath
                $folderInfo.Metadata = $metadata
            }
            
            $folders += $folderInfo
            
            # Recursively get subfolders
            try {
                $subResults = Get-SharePointFolderStructure `
                    -FolderUrl $subFolder.ServerRelativeUrl `
                    -RelativePath $subRelativePath `
                    -LogPath $LogPath `
                    -IncludeMetadata:$IncludeMetadata `
                    -ExcludeFolders $ExcludeFolders
                
                $folders += $subResults
            }
            catch {
                if ($LogPath) {
                    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                    Add-Content -Path $LogPath -Value "[$timestamp] Warning: Cannot access subfolder $($subFolder.Name): $($_.Exception.Message)" -ErrorAction SilentlyContinue
                }
            }
        }
        
    }
    catch {
        if ($LogPath) {
            $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            Add-Content -Path $LogPath -Value "[$timestamp] Error scanning folder $FolderUrl : $($_.Exception.Message)" -ErrorAction SilentlyContinue
        }
        throw
    }
    
    return $folders
}

# Create folder with optional metadata
function New-SharePointFolder {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SiteRelativePath,
        
        [hashtable]$Metadata = @{},
        
        [string]$LibraryName,
        
        [string]$LogPath = "",
        
        [switch]$SkipIfExists
    )
    
    try {
        # Check if folder already exists
        if ($SkipIfExists) {
            $existingFolder = Get-PnPFolder -Url $SiteRelativePath -ErrorAction SilentlyContinue
            if ($existingFolder) {
                if ($LogPath) {
                    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                    Add-Content -Path $LogPath -Value "[$timestamp] Folder already exists: $SiteRelativePath" -ErrorAction SilentlyContinue
                }
                return @{ Created = $false; Exists = $true; Path = $SiteRelativePath }
            }
        }
        
        # Create folder
        $createdFolder = Resolve-PnPFolder -SiteRelativePath $SiteRelativePath -ErrorAction Stop
        
        if ($LogPath) {
            $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            Add-Content -Path $LogPath -Value "[$timestamp] Created folder: $SiteRelativePath" -ErrorAction SilentlyContinue
        }
        
        # Apply metadata if provided
        if ($Metadata -and $Metadata.Count -gt 0 -and $LibraryName) {
            try {
                $folderItem = Get-PnPFolder -Url $SiteRelativePath -AsListItem -ErrorAction Stop
                
                # Filter out system fields that can't be set
                $settableMetadata = @{}
                $systemFields = @("Created", "Modified", "Author", "Editor", "FileLeafRef", "FileDirRef", "FileRef", "ID", "ContentType")
                
                foreach ($key in $Metadata.Keys) {
                    if ($key -notin $systemFields) {
                        $settableMetadata[$key] = $Metadata[$key]
                    }
                }
                
                if ($settableMetadata.Count -gt 0) {
                    Set-PnPListItem -List (Get-PnPList -Identity $LibraryName) -Identity $folderItem.Id -Values $settableMetadata -ErrorAction Stop
                    
                    if ($LogPath) {
                        $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                        Add-Content -Path $LogPath -Value "[$timestamp] Applied $($settableMetadata.Count) metadata fields to folder: $SiteRelativePath" -ErrorAction SilentlyContinue
                    }
                }
            }
            catch {
                if ($LogPath) {
                    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                    Add-Content -Path $LogPath -Value "[$timestamp] Warning: Could not apply metadata to folder $SiteRelativePath : $($_.Exception.Message)" -ErrorAction SilentlyContinue
                }
            }
        }
        
        return @{ Created = $true; Exists = $false; Path = $SiteRelativePath }
    }
    catch {
        if ($LogPath) {
            $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            Add-Content -Path $LogPath -Value "[$timestamp] Error creating folder $SiteRelativePath : $($_.Exception.Message)" -ErrorAction SilentlyContinue
        }
        throw
    }
}

# Replicate folder structure from source to destination
function Copy-SharePointFolderStructure {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourceFolderUrl,
        
        [Parameter(Mandatory = $true)]
        [string]$DestinationFolderUrl,
        
        [Parameter(Mandatory = $true)]
        [string]$SourceSiteUrl,
        
        [Parameter(Mandatory = $true)]
        [string]$DestinationSiteUrl,
        
        [Parameter(Mandatory = $true)]
        [string]$ClientId,
        
        [switch]$PreserveMetadata,
        
        [string]$LogPath = ""
    )
    
    try {
        # Parse source and destination paths
        $sourceInfo = Parse-SharePointPath -FolderPath $SourceFolderUrl
        $destInfo = Parse-SharePointPath -FolderPath $DestinationFolderUrl
        
        # Connect to source and scan structure
        Write-Host "Connecting to source site..." -ForegroundColor Cyan
        Connect-PnPOnline -Url $sourceInfo.SiteURL -Interactive -ClientId $ClientId -WarningAction SilentlyContinue
        
        $web = Get-PnPWeb
        $sourceFolderServerUrl = "/$($web.ServerRelativeUrl)/$($sourceInfo.LibraryName)/$($sourceInfo.FolderPath)".Replace("//", "/").TrimEnd('/')
        
        Write-Host "Scanning source folder structure..." -ForegroundColor Cyan
        $folders = Get-SharePointFolderStructure `
            -FolderUrl $sourceFolderServerUrl `
            -LogPath $LogPath `
            -IncludeMetadata:$PreserveMetadata
        
        Write-Host "Found $($folders.Count) folders" -ForegroundColor Green
        
        # Connect to destination
        Write-Host "Connecting to destination site..." -ForegroundColor Cyan
        Connect-PnPOnline -Url $destInfo.SiteURL -Interactive -ClientId $ClientId -WarningAction SilentlyContinue
        
        # Ensure destination library exists
        $destLib = Get-PnPList -Identity $destInfo.LibraryName -ErrorAction SilentlyContinue
        if (-not $destLib) {
            Write-Host "Creating destination library: $($destInfo.LibraryName)" -ForegroundColor Yellow
            New-PnPList -Title $destInfo.LibraryName -Template DocumentLibrary | Out-Null
        }
        
        # Create base folder if needed
        if ($destInfo.FolderPath) {
            $basePath = "$($destInfo.LibraryName)/$($destInfo.FolderPath)".Replace("//", "/")
            Resolve-PnPFolder -SiteRelativePath $basePath -ErrorAction Stop | Out-Null
        }
        
        # Create folders
        Write-Host "Creating folders in destination..." -ForegroundColor Cyan
        $created = 0
        $skipped = 0
        
        foreach ($folder in $folders) {
            $destPath = if ($destInfo.FolderPath) {
                "$($destInfo.LibraryName)/$($destInfo.FolderPath)/$($folder.Path)"
            }
            else {
                "$($destInfo.LibraryName)/$($folder.Path)"
            }
            $destPath = $destPath.Replace("//", "/")
            
            $metadata = if ($PreserveMetadata -and $folder.Metadata) { $folder.Metadata } else { @{} }
            
            $result = New-SharePointFolder `
                -SiteRelativePath $destPath `
                -Metadata $metadata `
                -LibraryName $destInfo.LibraryName `
                -LogPath $LogPath `
                -SkipIfExists
            
            if ($result.Created) { $created++ } else { $skipped++ }
            
            Write-Progress -Activity "Creating Folders" -Status "Processing $($folder.Name)" -PercentComplete (($created + $skipped) / $folders.Count * 100)
        }
        
        Write-Progress -Activity "Creating Folders" -Completed
        
        Write-Host "✅ Folder structure replicated successfully!" -ForegroundColor Green
        Write-Host "   • Created: $created folders" -ForegroundColor Green
        Write-Host "   • Skipped: $skipped folders (already exist)" -ForegroundColor Yellow
        
        return @{
            Success = $true
            TotalFolders = $folders.Count
            Created = $created
            Skipped = $skipped
        }
    }
    catch {
        Write-Host "❌ Error: $($_.Exception.Message)" -ForegroundColor Red
        return @{
            Success = $false
            Error = $_.Exception.Message
        }
    }
}

# Export folder structure to CSV
function Export-SharePointFolderStructure {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FolderUrl,
        
        [Parameter(Mandatory = $true)]
        [string]$SiteUrl,
        
        [Parameter(Mandatory = $true)]
        [string]$ClientId,
        
        [Parameter(Mandatory = $true)]
        [string]$OutputCsvPath,
        
        [switch]$IncludeMetadata
    )
    
    try {
        # Parse path
        $info = Parse-SharePointPath -FolderPath $FolderUrl
        
        # Connect and scan
        Write-Host "Connecting to site..." -ForegroundColor Cyan
        Connect-PnPOnline -Url $info.SiteURL -Interactive -ClientId $ClientId -WarningAction SilentlyContinue
        
        $web = Get-PnPWeb
        $folderServerUrl = "/$($web.ServerRelativeUrl)/$($info.LibraryName)/$($info.FolderPath)".Replace("//", "/").TrimEnd('/')
        
        Write-Host "Scanning folder structure..." -ForegroundColor Cyan
        $folders = Get-SharePointFolderStructure `
            -FolderUrl $folderServerUrl `
            -IncludeMetadata:$IncludeMetadata
        
        # Export to CSV
        $exportData = $folders | ForEach-Object {
            [PSCustomObject]@{
                Name = $_.Name
                RelativePath = $_.Path
                ServerRelativeUrl = $_.ServerRelativeUrl
                ItemCount = $_.ItemCount
                Metadata = if ($_.Metadata) { ($_.Metadata.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join "; " } else { "" }
            }
        }
        
        $exportData | Export-Csv -Path $OutputCsvPath -NoTypeInformation
        
        Write-Host "✅ Exported $($folders.Count) folders to $OutputCsvPath" -ForegroundColor Green
        
        return $true
    }
    catch {
        Write-Host "❌ Error: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}

# Export module members
Export-ModuleMember -Function `
    Safe-UrlDecode, `
    Parse-SharePointPath, `
    Get-SharePointFolderMetadata, `
    Get-SharePointFolderStructure, `
    New-SharePointFolder, `
    Copy-SharePointFolderStructure, `
    Export-SharePointFolderStructure

