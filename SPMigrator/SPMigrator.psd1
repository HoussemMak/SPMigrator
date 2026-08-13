@{
    RootModule = 'SPMigrator.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'f2b6a4d1-9c3e-4a7b-8d52-1e0c7a9b4f36'
    Author = 'SPMigrator contributors'
    CompanyName = 'Community'
    Copyright = '(c) 2026 SPMigrator contributors. MIT License.'

    Description = @'
Moteur de migration SharePoint Online piloté par plan déclaratif.

Utilise les travaux de copie serveur-à-serveur (Copy-PnPFile / Copy-PnPFolder) plutôt qu'un
cycle download/upload : historique de versions et authorship préservés.
Fournit une validation pré-vol, un état persistant avec reprise, un mode
incrémental, une résilience au throttling (HTTP 429 / Retry-After) et des
rapports exploitables (NDJSON + HTML).
'@

    PowerShellVersion = '7.4'
    CompatiblePSEditions = @('Core')

    RequiredModules = @(
        @{ ModuleName = 'PnP.PowerShell'; ModuleVersion = '2.12.0' }
    )

    FunctionsToExport = @(
        'Copy-SPMigrationPermission'
        'Copy-SPSiteSchema'
        'Copy-SPSiteStructure'
        'Get-SPMigrationReport'
        'Invoke-SPMigration'
        'New-SPMigrationPlan'
        'New-SPSiteInventory'
        'Test-SPMigrationPlan'
        'Test-SPMTenantCapability'
        # --- socle ---
        'Connect-SPMSite'
        'Disconnect-SPMAllSites'
        'Get-SPMConfiguration'
        'Get-SPMListItemByPath'
        'Get-SPMRetryAfterSeconds'
        'Get-SPMRetryDecision'
        'Get-SPMSiteConnection'
        'Get-SPMStatistics'
        'Invoke-SPMWithRetry'
        'Set-SPMConfiguration'
        'Test-SPMPathExists'
        'Test-SPMPrerequisite'
        'Write-SPMLog'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()

    PrivateData = @{
        PSData = @{
            Tags = @('SharePoint', 'Migration', 'PnP', 'Microsoft365', 'SharePointOnline', 'ShareGate', 'SPMT')
            LicenseUri = 'https://github.com/HoussemMak/SPMigrator/blob/main/LICENSE'
            ProjectUri = 'https://github.com/HoussemMak/SPMigrator'
            ReleaseNotes = @'
0.1.0
- Moteur de transfert serveur-à-serveur (Copy-PnPFolder / Copy-PnPFile)
- Résilience au throttling : HTTP 429/503/504, respect de Retry-After, backoff + jitter
- Pool de connexions réutilisables (-Connection) : plus de réauthentification par site
- Validation pré-vol : longueur d'URL, caractères interdits, tailles, fichiers extraits
- État persistant NDJSON : reprise après échec et mode incrémental
- Inventaire pré-migration et rapport HTML/JSON
'@
        }
    }
}

