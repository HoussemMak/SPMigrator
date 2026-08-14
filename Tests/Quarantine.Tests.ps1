#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Le pré-vol était binaire : chaque anomalie produisait une erreur, et le
    moteur annulait dès la première. Sur des dizaines de milliers de fichiers il
    y aura toujours un « ~$brouillon.docx » ou un fichier vide. La seule
    échappatoire était -SkipPreflight, qui désactive TOUS les contrôles — y
    compris la longueur d'URL, celui qui coûte le plus cher quand il manque.

    La quarantaine écarte l'élément fautif, le liste, le compte, et laisse
    partir le reste. Ces tests portent sur ce qu'elle refuse d'écarter.
#>

BeforeAll {
    $modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'SPMigrator\SPMigrator.psd1'
    Import-Module $modulePath -Force
    Set-SPMConfiguration -ConsoleOutput $false

    function New-PlanQ {
        param([string]$OnError = 'stop')
        New-SPMigrationPlan -InputObject @{
            name = 'quarantaine'
            source = @{ type = 'sharepoint'; url = 'https://c.sharepoint.com/sites/A/Documents' }
            destination = @{ url = 'https://c.sharepoint.com/sites/B/Cible' }
            auth = @{ mode = 'interactive'; clientId = 'id' }
            validation = @{ onError = $OnError }
        }
    }
}

Describe 'validation.onError — une option qui vaut quelque chose' {

    It 'refuse une valeur qui n''est ni stop ni exclude' {
        # Une option acceptée en silence puis ignorée est exactement le travers
        # que ce dépôt corrige depuis vingt commits.
        { New-PlanQ -OnError 'peut-etre' } | Should -Throw '*stop*exclude*'
    }

    It 'vaut « stop » par défaut : la protection ne se choisit pas, elle se lève' {
        $p = New-SPMigrationPlan -InputObject @{
            name = 'defaut'
            source = @{ type = 'sharepoint'; url = 'https://c.sharepoint.com/sites/A/Documents' }
            destination = @{ url = 'https://c.sharepoint.com/sites/B/Cible' }
            auth = @{ mode = 'interactive'; clientId = 'id' }
        }
        $p.Validation.onError | Should -Be 'stop'
    }
}

Describe 'Invoke-SPMigration — la quarantaine écarte, elle ne masque pas' {

    BeforeEach {
        Mock -ModuleName SPMigrator Get-SPMPlanConnection { 'CX' }
        Mock -ModuleName SPMigrator Build-SPMWorkUnit {
            @(
                [pscustomobject]@{ Source = '/sites/A/Documents/ok.docx'; SourceUrl = 'https://c/ok.docx'
                    Target = '/sites/B/Cible'; Kind = 'File'; Relative = 'ok.docx'; Signature = 's1'; LocalPath = $null
                }
                [pscustomobject]@{ Source = '/sites/A/Documents/vide.docx'; SourceUrl = 'https://c/vide.docx'
                    Target = '/sites/B/Cible'; Kind = 'File'; Relative = 'vide.docx'; Signature = 's2'; LocalPath = $null
                }
            )
        }
        Mock -ModuleName SPMigrator Expand-SPMWorkUnit { @() }
        Mock -ModuleName SPMigrator Get-SPMEnumerationFailure { @() }
        Mock -ModuleName SPMigrator Test-SPMPathExists { $false }
        # La passe de métadonnée suit le transfert : sans ces simulations, elle
        # atteindrait PnP et le test mesurerait la liaison de paramètre.
        Mock -ModuleName SPMigrator Get-SPMListTitleForPath { 'Cible' }
        Mock -ModuleName SPMigrator Get-SPMItemForPath { $null }
        Mock -ModuleName SPMigrator Clear-SPMFieldCache { }
        Mock -ModuleName SPMigrator Invoke-SPMCopyJob {
            [pscustomobject]@{ Success = $true; Simulated = $false; JobId = $null
                Duration = [timespan]::FromSeconds(1); Source = $SourceUrl; Target = $TargetUrl
                Error = $null; Mechanism = 'serveur'; VersionsLost = $false
            }
        }

        $script:Etat = Join-Path ([System.IO.Path]::GetTempPath()) "spm-q-$([guid]::NewGuid()).ndjson"
    }

    AfterEach {
        foreach ($f in $script:Etat, ([System.IO.Path]::ChangeExtension($script:Etat, $null) + 'quarantine.ndjson')) {
            if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force }
        }
    }

    It 'écarte l''élément fautif et migre le reste' {
        Mock -ModuleName SPMigrator Test-SPMigrationPlan {
            [pscustomobject]@{
                Ok = $false; ErrorCount = 1; WarnCount = 0; Truncated = $false; Online = $true
                Statistics = [pscustomobject]@{ ItemsInspected = 2 }
                Findings = @([pscustomobject]@{
                        Severity = 'Error'; Rule = 'file'; Path = '/sites/A/Documents/vide.docx'
                        Message = 'Fichier vide'; Remediation = $null
                    })
            }
        }

        $r = Invoke-SPMigration -Plan (New-PlanQ -OnError 'exclude') -StatePath $script:Etat -Confirm:$false

        $r.Aborted | Should -BeFalse
        $r.Quarantined | Should -Be 1
        $r.Succeeded | Should -Be 1
        ($r.NotMigrated -join ' ') | Should -BeLike '*QUARANTAINE*'
    }

    It 'écrit un fichier nommant chaque élément écarté et son motif' {
        Mock -ModuleName SPMigrator Test-SPMigrationPlan {
            [pscustomobject]@{
                Ok = $false; ErrorCount = 1; WarnCount = 0; Truncated = $false; Online = $true
                Statistics = [pscustomobject]@{ ItemsInspected = 2 }
                Findings = @([pscustomobject]@{
                        Severity = 'Error'; Rule = 'file'; Path = '/sites/A/Documents/vide.docx'
                        Message = 'Fichier vide'; Remediation = $null
                    })
            }
        }

        Invoke-SPMigration -Plan (New-PlanQ -OnError 'exclude') -StatePath $script:Etat -Confirm:$false | Out-Null

        # Un compteur seul ne permettrait pas de reprendre le travail écarté.
        $fichier = [System.IO.Path]::ChangeExtension($script:Etat, $null) + 'quarantine.ndjson'
        Test-Path -LiteralPath $fichier | Should -BeTrue
        $ligne = (Get-Content -LiteralPath $fichier -Raw | ConvertFrom-Json)
        $ligne.source | Should -Be '/sites/A/Documents/vide.docx'
        ($ligne.reasons -join ' ') | Should -BeLike '*Fichier vide*'
    }

    It 'ANNULE quand même sur une erreur qui ne porte sur aucun élément' {
        # Source vide, copie serveur refusée, étiquettes de rétention : ces
        # erreurs condamnent le lot entier. Les « écarter » reviendrait à migrer
        # en ignorant le motif de l'arrêt.
        Mock -ModuleName SPMigrator Test-SPMigrationPlan {
            [pscustomobject]@{
                Ok = $false; ErrorCount = 1; WarnCount = 0; Truncated = $false; Online = $true
                Statistics = [pscustomobject]@{ ItemsInspected = 0 }
                Findings = @([pscustomobject]@{
                        Severity = 'Error'; Rule = 'tenant.serverCopy'; Path = $null
                        Message = 'Copie serveur refusée'; Remediation = $null
                    })
            }
        }

        $r = Invoke-SPMigration -Plan (New-PlanQ -OnError 'exclude') -StatePath $script:Etat -Confirm:$false

        $r.Aborted | Should -BeTrue
        $r.Reason | Should -BeLike '*portent sur le plan*'
    }

    It 'annule sur une erreur d''élément quand onError vaut stop' {
        Mock -ModuleName SPMigrator Test-SPMigrationPlan {
            [pscustomobject]@{
                Ok = $false; ErrorCount = 1; WarnCount = 0; Truncated = $false; Online = $true
                Statistics = [pscustomobject]@{ ItemsInspected = 2 }
                Findings = @([pscustomobject]@{
                        Severity = 'Error'; Rule = 'file'; Path = '/sites/A/Documents/vide.docx'
                        Message = 'Fichier vide'; Remediation = $null
                    })
            }
        }

        $r = Invoke-SPMigration -Plan (New-PlanQ) -StatePath $script:Etat -Confirm:$false

        $r.Aborted | Should -BeTrue
    }
}
