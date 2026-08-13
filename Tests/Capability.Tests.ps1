#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Le pré-vol savait dire ce que la SOURCE contient, jamais ce que la
    DESTINATION autorise : il ne disait pas si la copie serveur fonctionne sur
    ce tenant, ni si le compte peut y créer une bibliothèque. Toute une session
    a été perdue à confondre un bug d'appel client avec un refus du service.

    Ces tests éprouvent le raisonnement de la sonde sans toucher un tenant :
    quelles conclusions elle tire, et surtout lesquelles elle REFUSE de tirer.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator

    function New-FakePermissions {
        param([bool]$ManageLists = $true, [bool]$ManageWeb = $false)
        $o = [pscustomobject]@{ ML = $ManageLists; MW = $ManageWeb }
        $o | Add-Member -MemberType ScriptMethod -Name Has -Value {
            param($kind)
            if ("$kind" -eq 'ManageLists') { return $this.ML }
            if ("$kind" -eq 'ManageWeb') { return $this.MW }
            return $false
        }
        $o
    }
}

Describe 'Test-SPMTenantCapability — mesurer plutôt que deviner' {

    BeforeEach {
        Mock -ModuleName SPMigrator Get-SPMServerRelativePath { '/sites/A/Documents' }
        Mock -ModuleName SPMigrator Get-SPMListTitleForPath { 'Documents' }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            [pscustomobject]@{ EffectiveBasePermissions = (New-FakePermissions -ManageLists $true -ManageWeb $false) }
        } -ParameterFilter { $Operation -eq 'web/capability' }
    }

    It 'ne conclut RIEN sur la copie serveur sans sonde' {
        # « Non testé » n'est ni « autorisé » ni « refusé ». Le pré-vol n'écrit
        # pas par défaut : il doit le dire, pas supposer.
        $c = & $script:Module {
            Test-SPMTenantCapability -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Archives' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -Confirm:$false
        }

        $c.ServerCopy | Should -Be 'non testé'
        $c.RecommendedTransfer | Should -BeLike '*sonde non exécutée*'
    }

    It 'lit les droits effectifs et en déduit la méthode de schéma' {
        $c = & $script:Module {
            Test-SPMTenantCapability -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Archives' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -Confirm:$false
        }

        $c.CanCreateList | Should -BeTrue
        $c.CanApplySiteTemplate | Should -BeFalse
        # ManageWeb absent : le moteur de provisionnement échouerait. La
        # création directe, elle, ne demande que des droits de site.
        $c.RecommendedSchemaMethod | Should -BeLike 'Copy-SPSiteSchema*'
    }

    It 'laisse le droit à « inconnu » quand les permissions ne se lisent pas' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry {
            throw 'The property or field has not been initialized.'
        } -ParameterFilter { $Operation -eq 'web/capability' }

        $c = & $script:Module {
            Test-SPMTenantCapability -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Archives' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -Confirm:$false
        }

        # Inconnu n'est pas refusé : conclure « le compte ne peut pas créer »
        # sur une lecture ratée ferait renoncer à une migration possible.
        $c.CanCreateList | Should -BeNullOrEmpty
        $c.RecommendedSchemaMethod | Should -BeLike '*droits non mesurés*'
    }

    It 'refuse de sonder quand la bibliothèque de destination est absente' {
        # Créer un dossier sous un chemin qui n'appartient à aucune liste donne
        # « Accès refusé », qu'on lirait comme un bridage de l'API de copie.
        Mock -ModuleName SPMigrator Get-SPMListTitleForPath { $null }
        Mock -ModuleName SPMigrator Get-SPMFolderInventory { @() }

        $c = & $script:Module {
            Test-SPMTenantCapability -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Absente' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -ProbeCopy -Confirm:$false
        }

        $c.ServerCopy | Should -Be 'non testé'
        $c.Ok | Should -BeFalse
        Should -Invoke Get-SPMFolderInventory -ModuleName SPMigrator -Times 0 -Exactly
        ($c.Checks | Where-Object Check -like '*Copie serveur*').Detail | Should -BeLike '*ne prouverait rien*'
    }

    It 'conclut « refusée » sur un 403, et seulement sur un refus' -ForEach @(
        @{ message = 'Access denied. (403)'; attendu = 'non' }
        @{ message = 'The remote server returned an error: (500) Internal Server Error.'; attendu = 'non testé' }
    ) {
        $script:msg = $message
        Mock -ModuleName SPMigrator Get-SPMFolderInventory {
            @([pscustomobject]@{ Name = 'f.docx'; ServerRelativeUrl = '/sites/A/Documents/f.docx'
                    IsFolder = $false; SizeBytes = 10; Depth = 0; IsCheckedOut = $false
                })
        }
        Mock -ModuleName SPMigrator Get-SPMSiteRelativePath { 'Archives/_sonde' }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { 'dossier' } `
            -ParameterFilter { $Operation -like 'Resolve-PnPFolder*' }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { throw $script:msg } `
            -ParameterFilter { $Operation -like 'Copy-PnPFile*' }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { } `
            -ParameterFilter { $Operation -like 'Remove-PnPFolder*' }

        $c = & $script:Module {
            Test-SPMTenantCapability -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Archives' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -ProbeCopy -Confirm:$false
        }

        # Un échec qui n'est pas un refus ne prouve rien sur l'API : le dire
        # « refusée » condamnerait à tort la préservation des versions.
        $c.ServerCopy | Should -Be $attendu
    }

    It 'supprime le dossier sonde même après une copie réussie' {
        Mock -ModuleName SPMigrator Get-SPMFolderInventory {
            @([pscustomobject]@{ Name = 'f.docx'; ServerRelativeUrl = '/sites/A/Documents/f.docx'
                    IsFolder = $false; SizeBytes = 10; Depth = 0; IsCheckedOut = $false
                })
        }
        Mock -ModuleName SPMigrator Get-SPMSiteRelativePath { 'Archives/_sonde' }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { 'ok' } `
            -ParameterFilter { $Operation -like 'Resolve-PnPFolder*' -or $Operation -like 'Copy-PnPFile*' }
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { 'supprime' } `
            -ParameterFilter { $Operation -like 'Remove-PnPFolder*' }

        $c = & $script:Module {
            Test-SPMTenantCapability -SourceUrl 'https://c.sharepoint.com/sites/A/Documents' `
                -TargetUrl 'https://c.sharepoint.com/sites/B/Archives' `
                -SourceConnection 'SRC' -DestinationConnection 'DST' -ProbeCopy -Confirm:$false
        }

        $c.ServerCopy | Should -Be 'oui'
        $c.RecommendedTransfer | Should -BeLike '*historique préservé*'
        Should -Invoke Invoke-SPMWithRetry -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $Operation -like 'Remove-PnPFolder*' }
    }
}

Describe 'Pré-vol — la capacité mesurée décide du verdict' {

    BeforeEach {
        Mock -ModuleName SPMigrator Get-SPMPlanConnection { 'CX' }
        Mock -ModuleName SPMigrator Get-SPMFolderInventory {
            @([pscustomobject]@{ Name = 'f.docx'; ServerRelativeUrl = '/sites/A/Documents/f.docx'
                    IsFolder = $false; SizeBytes = 10; Depth = 1; IsCheckedOut = $false
                })
        }

        $script:Plan = New-SPMigrationPlan -InputObject @{
            name = 'capacite'
            source = @{ type = 'sharepoint'; url = 'https://c.sharepoint.com/sites/A/Documents' }
            destination = @{ url = 'https://c.sharepoint.com/sites/B/Archives' }
            auth = @{ mode = 'interactive'; clientId = 'id' }
        }
    }

    It 'BLOQUE quand la copie est refusée et qu''aucun repli n''est autorisé' {
        Mock -ModuleName SPMigrator Test-SPMTenantCapability {
            [pscustomobject]@{ Ok = $false; ServerCopy = 'non'; CanCreateList = $true
                CanApplySiteTemplate = $false; RecommendedTransfer = 'repli local obligatoire'
                RecommendedSchemaMethod = 'Copy-SPSiteSchema'; Checks = @(); Failures = 1
            }
        }

        $r = Test-SPMigrationPlan -Plan $script:Plan -Online

        $r.Ok | Should -BeFalse
        ($r.Findings | Where-Object Rule -eq 'tenant.serverCopy').Severity | Should -Be 'Error'
    }

    It 'AVERTIT seulement quand le repli local est accepté' {
        Mock -ModuleName SPMigrator Test-SPMTenantCapability {
            [pscustomobject]@{ Ok = $false; ServerCopy = 'non'; CanCreateList = $true
                CanApplySiteTemplate = $false; RecommendedTransfer = 'repli local obligatoire'
                RecommendedSchemaMethod = 'Copy-SPSiteSchema'; Checks = @(); Failures = 1
            }
        }
        $plan = New-SPMigrationPlan -InputObject @{
            name = 'capacite'
            source = @{ type = 'sharepoint'; url = 'https://c.sharepoint.com/sites/A/Documents' }
            destination = @{ url = 'https://c.sharepoint.com/sites/B/Archives' }
            auth = @{ mode = 'interactive'; clientId = 'id' }
            options = @{ allowLocalFallback = $true }
        }

        $r = Test-SPMigrationPlan -Plan $plan -Online

        $constat = $r.Findings | Where-Object Rule -eq 'tenant.serverCopy'
        $constat.Severity | Should -Be 'Warning'
        $constat.Message | Should -BeLike '*HISTORIQUE DES VERSIONS*'
    }

    It 'n''invente pas de verdict quand la sonde n''a pas tourné' {
        Mock -ModuleName SPMigrator Test-SPMTenantCapability {
            [pscustomobject]@{ Ok = $true; ServerCopy = 'non testé'; CanCreateList = $true
                CanApplySiteTemplate = $true; RecommendedTransfer = 'inconnu'
                RecommendedSchemaMethod = 'Copy-SPSiteStructure'; Checks = @(); Failures = 0
            }
        }

        $r = Test-SPMigrationPlan -Plan $script:Plan -Online

        $r.Ok | Should -BeTrue
        ($r.Findings | Where-Object Rule -eq 'tenant.serverCopy').Severity | Should -Be 'Info'
        $r.Capability.ServerCopy | Should -Be 'non testé'
    }

    It 'signale l''absence du droit de créer une bibliothèque' {
        Mock -ModuleName SPMigrator Test-SPMTenantCapability {
            [pscustomobject]@{ Ok = $true; ServerCopy = 'oui'; CanCreateList = $false
                CanApplySiteTemplate = $false; RecommendedTransfer = 'copie serveur'
                RecommendedSchemaMethod = 'inconnu'; Checks = @(); Failures = 0
            }
        }

        $r = Test-SPMigrationPlan -Plan $script:Plan -Online

        ($r.Findings | Where-Object Rule -eq 'tenant.manageLists').Severity | Should -Be 'Warning'
    }
}
