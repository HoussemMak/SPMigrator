#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Rétention, enregistrements et modération figuraient dans la liste des champs
    qu'on ne copie jamais ET dans celle que le vérificateur ignore : la perte
    n'apparaissait donc dans aucun rapport. Un document sous étiquette
    « Conserver 7 ans » arrivait à destination sans étiquette, donc supprimable,
    et rien ne le disait.

    Ces tests portent surtout sur ce que le code REFUSE de faire passer sous
    silence.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false
    $script:Module = Get-Module SPMigrator

    function New-FakeItem {
        param([hashtable]$Fields = @{}, [int]$Id = 42)
        [pscustomobject]@{ Id = $Id; FieldValues = $Fields }
    }
}

Describe 'Get-SPMComplianceState — lire sans conclure' {

    It 'relève étiquette, enregistrement et modération' {
        $etat = & $script:Module { param($i) Get-SPMComplianceState -Item $i } (New-FakeItem -Fields @{
                '_ComplianceTag' = 'Conserver 7 ans'; '_IsRecord' = $true; '_ModerationStatus' = 2
            })

        $etat.Label | Should -Be 'Conserver 7 ans'
        $etat.IsRecord | Should -BeTrue
        $etat.ModerationStatus | Should -Be 2
        $etat.HasAny | Should -BeTrue
    }

    It 'ne voit rien à réappliquer sur une bibliothèque sans rétention' {
        $etat = & $script:Module { param($i) Get-SPMComplianceState -Item $i } (New-FakeItem -Fields @{ Title = 'x' })

        $etat.HasAny | Should -BeFalse
        $etat.Label | Should -BeNullOrEmpty
    }

    It 'traite « approuvé » comme rien à faire, pas comme un état à réécrire' {
        # 0 est l'état par défaut d'une bibliothèque sans modération : le
        # réappliquer écrirait pour ne rien changer.
        $etat = & $script:Module { param($i) Get-SPMComplianceState -Item $i } (New-FakeItem -Fields @{ '_ModerationStatus' = 0 })

        $etat.ModerationStatus | Should -BeNullOrEmpty
        $etat.HasAny | Should -BeFalse
    }
}

Describe 'Set-SPMItemCompliance — réappliquer, et nommer ce qui ne l''est pas' {

    BeforeEach {
        # -Connection de Set-PnPListItem est un paramètre DYNAMIQUE : Pester ne
        # le reproduit pas, et une simulation directe échouerait sur la liaison
        # au lieu de mesurer le code testé. On intercepte donc l'appel au niveau
        # d'Invoke-SPMWithRetry, comme pour Get-PnPList -Includes.
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { } `
            -ParameterFilter { $Operation -eq 'Set-PnPListItem/label' }
        Mock -ModuleName SPMigrator Set-SPMValueSet { @() }
    }

    It 'réapplique l''étiquette de rétention à destination' {
        $r = & $script:Module { param($s, $t)
            Set-SPMItemCompliance -SourceItem $s -TargetItem $t -LibraryTitle 'Documents' -Connection 'DST'
        } (New-FakeItem -Fields @{ '_ComplianceTag' = 'Conserver 7 ans' }) (New-FakeItem -Id 7)

        # Le nom de l'étiquette est repris dans le bilan : c'est lui qui prouve
        # que c'est bien celle de la source qui a été posée.
        $r.Label | Should -Be 'réappliquée (Conserver 7 ans)'
        Should -Invoke Invoke-SPMWithRetry -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $Operation -eq 'Set-PnPListItem/label' }
    }

    It 'NOMME le statut d''enregistrement au lieu de le taire' {
        # Déclarer un enregistrement est une opération de gestion documentaire,
        # pas une écriture de champ : aucune copie ne le restaure.
        $r = & $script:Module { param($s, $t)
            Set-SPMItemCompliance -SourceItem $s -TargetItem $t -LibraryTitle 'Documents' -Connection 'DST'
        } (New-FakeItem -Fields @{ '_IsRecord' = $true }) (New-FakeItem)

        $r.Record | Should -Be 'NON restauré'
        ($r.Problems -join ' ') | Should -BeLike '*redéclarer*'
    }

    It 'signale une étiquette refusée plutôt que de la compter appliquée' {
        Mock -ModuleName SPMigrator Invoke-SPMWithRetry { throw 'Label not found in the tenant.' } `
            -ParameterFilter { $Operation -eq 'Set-PnPListItem/label' }

        $r = & $script:Module { param($s, $t)
            Set-SPMItemCompliance -SourceItem $s -TargetItem $t -LibraryTitle 'Documents' -Connection 'DST'
        } (New-FakeItem -Fields @{ '_ComplianceTag' = 'Absente' }) (New-FakeItem)

        $r.Label | Should -Be 'NON réappliquée'
        $r.Problems.Count | Should -BeGreaterThan 0
    }

    It 'n''écrit rien quand la source ne porte aucun état de conformité' {
        $r = & $script:Module { param($s, $t)
            Set-SPMItemCompliance -SourceItem $s -TargetItem $t -LibraryTitle 'Documents' -Connection 'DST'
        } (New-FakeItem -Fields @{ Title = 'x' }) (New-FakeItem)

        $r.Label | Should -Be 'sans objet'
        Should -Invoke Invoke-SPMWithRetry -ModuleName SPMigrator -Times 0 -Exactly `
            -ParameterFilter { $Operation -eq 'Set-PnPListItem/label' }
        Should -Invoke Set-SPMValueSet -ModuleName SPMigrator -Times 0 -Exactly
    }

    It 'réapplique l''état de modération d''un document en attente' {
        & $script:Module { param($s, $t)
            Set-SPMItemCompliance -SourceItem $s -TargetItem $t -LibraryTitle 'Documents' -Connection 'DST'
        } (New-FakeItem -Fields @{ '_ModerationStatus' = 2; '_ModerationComments' = 'à revoir' }) (New-FakeItem) | Out-Null

        Should -Invoke Set-SPMValueSet -ModuleName SPMigrator -Times 1 -Exactly `
            -ParameterFilter { $Values['_ModerationStatus'] -eq 2 -and $Values['_ModerationComments'] -eq 'à revoir' }
    }
}

Describe 'Pré-vol — une étiquette perdue ne part pas en silence' {

    BeforeEach {
        Mock -ModuleName SPMigrator Get-SPMPlanConnection { 'CX' }
        Mock -ModuleName SPMigrator Get-SPMListTitleForPath { 'Documents' }
        Mock -ModuleName SPMigrator Test-SPMTenantCapability {
            [pscustomobject]@{ Ok = $true; ServerCopy = 'non testé'; CanCreateList = $true
                CanApplySiteTemplate = $true; RecommendedTransfer = 'inconnu'
                RecommendedSchemaMethod = 'x'; Checks = @(); Failures = 0
            }
        }
        Mock -ModuleName SPMigrator Get-SPMFolderInventory {
            @([pscustomobject]@{ Name = 'f.docx'; ServerRelativeUrl = '/sites/A/Documents/f.docx'
                    IsFolder = $false; SizeBytes = 10; Depth = 1; IsCheckedOut = $false
                })
        }
        Mock -ModuleName SPMigrator Get-SPMComplianceInventory {
            [pscustomobject]@{ Inspected = 12; Labeled = 3; Records = 1; Pending = 0
                Labels = @('Conserver 7 ans'); Samples = @([pscustomobject]@{ Path = '/sites/A/Documents/f.docx' })
                RecordSamples = @()
            }
        }

        function New-Plan {
            param([hashtable]$Validation = @{})
            New-SPMigrationPlan -InputObject @{
                name = 'conformite'
                source = @{ type = 'sharepoint'; url = 'https://c.sharepoint.com/sites/A/Documents' }
                destination = @{ url = 'https://c.sharepoint.com/sites/B/Archives' }
                auth = @{ mode = 'interactive'; clientId = 'id' }
                validation = $Validation
            }
        }
    }

    It 'BLOQUE tant que la perte possible n''a pas été acceptée' {
        $r = Test-SPMigrationPlan -Plan (New-Plan) -Online

        $r.Ok | Should -BeFalse
        $constat = $r.Findings | Where-Object Rule -eq 'compliance.labels'
        $constat.Severity | Should -Be 'Error'
        $constat.Message | Should -BeLike "*N'EST PAS restaurable*"
        $r.Statistics.Labeled | Should -Be 3
        $r.Statistics.Records | Should -Be 1
    }

    It 'laisse passer en avertissement quand la perte est explicitement acceptée' {
        $r = Test-SPMigrationPlan -Plan (New-Plan -Validation @{ acceptLabelLoss = $true }) -Online

        ($r.Findings | Where-Object Rule -eq 'compliance.labels').Severity | Should -Be 'Warning'
        $r.Ok | Should -BeTrue
    }

    It 'ne dit rien quand il n''y a ni étiquette ni enregistrement' {
        Mock -ModuleName SPMigrator Get-SPMComplianceInventory {
            [pscustomobject]@{ Inspected = 12; Labeled = 0; Records = 0; Pending = 0
                Labels = @(); Samples = @(); RecordSamples = @()
            }
        }

        $r = Test-SPMigrationPlan -Plan (New-Plan) -Online

        @($r.Findings | Where-Object Rule -like 'compliance.*').Count | Should -Be 0
    }

    It 'avertit sur des documents en attente d''approbation' {
        Mock -ModuleName SPMigrator Get-SPMComplianceInventory {
            [pscustomobject]@{ Inspected = 12; Labeled = 0; Records = 0; Pending = 4
                Labels = @(); Samples = @(); RecordSamples = @()
            }
        }

        $r = Test-SPMigrationPlan -Plan (New-Plan) -Online

        $constat = $r.Findings | Where-Object Rule -eq 'compliance.moderation'
        $constat.Severity | Should -Be 'Warning'
        $constat.Message | Should -BeLike '*visibles de tous*'
    }
}
