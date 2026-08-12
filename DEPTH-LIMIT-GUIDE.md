# Folder Depth Limit Feature - Usage Guide

## 🎯 What It Does

The `-MaxDepth` parameter controls how many levels deep the script will replicate folders.

## 📊 How Depth Works

```
Source Folder (starting point)
├── Folder A (Depth 1)
│   ├── Folder A1 (Depth 2)
│   │   └── Folder A1a (Depth 3)
│   └── Folder A2 (Depth 2)
├── Folder B (Depth 1)
│   └── Folder B1 (Depth 2)
└── Folder C (Depth 1)
```

## 🔧 Usage Examples

### Example 1: Unlimited Depth (Default)

Replicates **all folders** at any depth:

```powershell
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv"
# OR explicitly
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv" -MaxDepth 0
```

**Result:** All folders replicated (Depth 1, 2, 3, 4, ...)

### Example 2: Only Direct Subfolders (Depth 1)

Replicates **only immediate subfolders**, no deeper:

```powershell
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv" -MaxDepth 1
```

**Result from example above:**
```
✅ Folder A (created)
✅ Folder B (created)
✅ Folder C (created)
❌ Folder A1 (skipped - too deep)
❌ Folder A2 (skipped - too deep)
❌ Folder B1 (skipped - too deep)
❌ Folder A1a (skipped - too deep)
```

### Example 3: Two Levels Deep (Depth 2)

Replicates folders up to **2 levels deep**:

```powershell
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv" -MaxDepth 2
```

**Result from example above:**
```
✅ Folder A (created)
✅ Folder A1 (created)
✅ Folder A2 (created)
✅ Folder B (created)
✅ Folder B1 (created)
✅ Folder C (created)
❌ Folder A1a (skipped - too deep, depth 3)
```

### Example 4: Three Levels (Depth 3)

```powershell
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv" -MaxDepth 3
```

**Result:** Folders up to depth 3 created (all folders in our example)

## 📝 Complete Command Examples

### Basic with Depth Limit
```powershell
.\SharePoint-FolderStructureReplicator.ps1 `
    -CsvPath "FolderStructure-Sample.csv" `
    -MaxDepth 2
```

### With All Options
```powershell
.\SharePoint-FolderStructureReplicator.ps1 `
    -CsvPath "FolderStructure-Sample.csv" `
    -MaxConcurrentJobs 3 `
    -MaxDepth 2 `
    -PreserveMetadata `
    -DetailedLogs
```

## 🎬 Real-World Scenarios

### Scenario 1: Test Structure First

Create only the first level to test permissions:

```powershell
# First: Create only level 1 folders to test
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv" -MaxDepth 1

# If successful, create all levels
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv"
```

### Scenario 2: Avoid Deep Nested Structures

Some organizations have deeply nested folders that aren't needed:

```powershell
# Copy only the main structure (2 levels)
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv" -MaxDepth 2
```

### Scenario 3: Performance Optimization

Limit depth for faster replication of large folder trees:

```powershell
# Quick replication of top-level organization
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv" -MaxDepth 1
```

## 📊 What You'll See in Logs

### With MaxDepth Set

```
[2025-10-27 15:30:15] [INFO] ℹ️ Scanning source folder structure (max depth: 2)...
[2025-10-27 15:30:16] [FOLDER] 📁 Scanning folder (depth 0): /sites/Source/Docs/Project
[2025-10-27 15:30:16] [FOLDER] 📁 Found subfolder (depth 1): Folder A
[2025-10-27 15:30:16] [FOLDER] 📁 Scanning folder (depth 1): /sites/Source/Docs/Project/Folder A
[2025-10-27 15:30:17] [FOLDER] 📁 Found subfolder (depth 2): Folder A1
[2025-10-27 15:30:17] [WARNING] ⚠️ Depth limit reached at level 2, skipping deeper subfolders of: Folder A1
```

### Configuration Display

```
⚙️  Configuration:
   • Concurrent Jobs: 2
   • Preserve Metadata: False
   • Detailed Logs: True
   • Max Folder Depth: 2        ← Shows your depth setting
```

## 🧪 Testing Different Depths

### Quick Test Script

```powershell
# Test different depths to see what gets created
$depths = @(1, 2, 3)

foreach ($depth in $depths) {
    Write-Host "`n=== Testing MaxDepth $depth ===`n" -ForegroundColor Yellow
    
    .\SharePoint-FolderStructureReplicator.ps1 `
        -CsvPath "test.csv" `
        -MaxDepth $depth `
        -DetailedLogs
    
    Write-Host "`nPress Enter to continue to next depth..." -ForegroundColor Cyan
    Read-Host
}
```

## ⚠️ Important Notes

### Depth Counting

- **Depth 0** = Starting folder (specified in CSV)
- **Depth 1** = Direct children of starting folder
- **Depth 2** = Grandchildren
- **Depth 3** = Great-grandchildren
- And so on...

### Unlimited vs. Limited

| MaxDepth Value | Behavior |
|----------------|----------|
| `0` (default) | Unlimited - scans all levels |
| `1` | Only direct subfolders |
| `2` | Up to 2 levels deep |
| `3` | Up to 3 levels deep |
| `n` | Up to n levels deep |

### Performance Impact

- **Lower depth** = Faster scanning and creation
- **Higher depth** = More comprehensive but slower
- **Unlimited** = Scans entire tree (can be slow for large structures)

## 💡 Pro Tips

1. **Start shallow, go deeper:**
   ```powershell
   # First run: Test with depth 1
   .\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv" -MaxDepth 1
   
   # Second run: Expand to depth 2
   .\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv" -MaxDepth 2
   
   # Final run: All levels
   .\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv"
   ```

2. **Check depth before replicating:**
   ```powershell
   # Scan source to see how deep it goes
   .\Verify-SourceFolders.ps1 -CsvPath "tasks.csv"
   ```

3. **Use with verification:**
   ```powershell
   # Verify source first
   .\Verify-SourceFolders.ps1 -CsvPath "tasks.csv"
   
   # Then replicate with depth limit
   .\SharePoint-FolderStructureReplicator.ps1 -CsvPath "tasks.csv" -MaxDepth 2
   ```

## 📈 Examples by Use Case

### Organizational Structure Only
```powershell
# Just departments and teams (2 levels)
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "org-structure.csv" -MaxDepth 2
```

### Project Folders
```powershell
# Project → Year → Quarter (3 levels)
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "projects.csv" -MaxDepth 3
```

### Full Migration Prep
```powershell
# All folders for complete migration
.\SharePoint-FolderStructureReplicator.ps1 -CsvPath "full-migration.csv"
```

## 🔍 Verification

Check what was created at each depth:

```powershell
# After running with MaxDepth 2
Connect-PnPOnline -Url "https://contoso.sharepoint.com/sites/Dest" -Interactive
Get-PnPFolder -Url "/sites/Dest/Library" -Includes Folders

# Manually inspect the depth of created folders
```

---

**Remember:** `-MaxDepth 0` = Unlimited (default behavior)

