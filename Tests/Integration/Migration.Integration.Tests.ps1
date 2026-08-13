#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Le scénario d'intégration existait en neuf étapes de README, à dérouler à la
    main. Un scénario que personne n'exécute ne prouve rien : les défauts qui ne
    se voient que contre un vrai tenant — accès refusé, titre contre URL,
    ré-estampille, principaux système — restaient hors de portée de toute
    automatisation, et le README admettait lui-même que l'affirmation centrale du
    projet n'avait jamais été vérifiée.

    Ce fichier transforme ces étapes en assertions. Il est LANÇABLE PARTOUT : sans
    bac à sable configuré, chaque test s'annonce ignoré plutôt que de tomber en
    panne. C'est la condition pour qu'il vive dans la même suite que les autres au
    lieu d'être exclu de la CI et oublié.

    Pour l'exécuter :

        $env:SPM_TEST_SITE = 'https://<tenant>.sharepoint.com/sites/<bac-a-sable>'
        $env:SPM_CLIENT_ID = '<client-id>'
        Invoke-Pester ./Tests/Integration -Tag Integration

    IL ÉCRIT SUR LE SITE INDIQUÉ : deux bibliothèques « SPM-Test-* », créées puis
    supprimées. Ne le pointez jamais ailleurs que sur un bac à sable.
#>

BeforeDiscovery {
    $script:SiteConfigure = -not [string]::IsNullOrWhiteSpace($env:SPM_TEST_SITE)
}

BeforeAll {
    $script:RepoRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    Import-Module (Join-Path $script:RepoRoot 'SPMigrator/SPMigrator.psd1') -Force
    Set-SPMConfiguration -ConsoleOutput $false

    $script:Site = $env:SPM_TEST_SITE
    $script:SourceLib = 'SPM-Test-Source'
    $script:TargetLib = 'SPM-Test-Cible'
    $script:Pret = -not [string]::IsNullOrWhiteSpace($script:Site)

    # L'état de migration vit dans un fichier temporaire : réutiliser celui d'une
    # exécution précédente ferait passer la reprise pour un succès sans qu'une
    # seule unité ait été traitée.
    $script:StatePath = Join-Path ([System.IO.Path]::GetTempPath()) "spm-integration-$([guid]::NewGuid()).ndjson"

    function Test-Prealable {
        <# Annonce l'absence de bac à sable au lieu de la faire passer pour un échec. #>
        if (-not $script:Pret) {
            Set-ItResult -Skipped -Because 'SPM_TEST_SITE n''est pas défini : aucun bac à sable configuré.'
        }
    }

    function New-PlanDeTest {
        param([hashtable]$Validation = @{})
        New-SPMigrationPlan -InputObject @{
            name = 'integration'
            source = @{ type = 'sharepoint'; url = "$script:Site/$script:SourceLib" }
            destination = @{ url = "$script:Site/$script:TargetLib" }
            auth = @{ mode = 'interactive'; clientId = $env:SPM_CLIENT_ID }
            validation = $Validation
        }
    }
}

Describe 'Migration de bout en bout contre un tenant' -Tag 'Integration' {

    Context 'Aptitude, avant toute écriture' {

        It 'le moteur est apte sur ce tenant' {
            Test-Prealable

            $aptitude = & (Join-Path $PSScriptRoot 'Test-EngineReadiness.ps1') `
                -SourceUrl "$script:Site/$script:SourceLib" `
                -TargetUrl "$script:Site/$script:TargetLib"

            $aptitude.Ok | Should -BeTrue -Because 'un contrôle en échec ici invalide tout ce qui suit'
        }

        It 'la capacité du tenant est MESURÉE, pas supposée' {
            Test-Prealable

            $capacite = Test-SPMTenantCapability `
                -SourceUrl "$script:Site/$script:SourceLib" `
                -TargetUrl "$script:Site/$script:TargetLib" -ProbeCopy -Confirm:$false

            # C'est LA question du projet : sans copie serveur, l'historique des
            # versions n'est pas récupérable, et tout le reste change de nature.
            $capacite.ServerCopy | Should -Be 'oui' -Because 'la préservation des versions en dépend entièrement'
            $capacite.CanCreateList | Should -Not -BeFalse
        }
    }

    Context 'Le pré-vol doit ÉCHOUER sur les cas limites' {

        It 'signale le fichier vide et les noms hors règles' {
            Test-Prealable

            $plan = New-PlanDeTest -Validation @{ allowEmptyFiles = $false }
            $prevol = Test-SPMigrationPlan -Plan $plan -Online

            # Un pré-vol qui passerait malgré ces pièges serait un pré-vol inutile :
            # l'échec est ici le résultat attendu.
            $prevol.Ok | Should -BeFalse -Because 'le jeu de test contient des cas limites délibérés'
            @($prevol.Findings | Where-Object Severity -eq 'Error').Count | Should -BeGreaterThan 0
        }

        It 'inspecte réellement la source, sans énumération vide' {
            Test-Prealable

            $prevol = Test-SPMigrationPlan -Plan (New-PlanDeTest) -Online

            $prevol.Statistics.ItemsInspected | Should -BeGreaterThan 0
            $prevol.Statistics.EnumerationFailures | Should -Be 0
        }
    }

    Context 'La migration' {

        It 'transfère sans aucun échec' {
            Test-Prealable

            $resultat = Invoke-SPMigration -Plan (New-PlanDeTest) `
                -StatePath $script:StatePath -SkipPreflight -Confirm:$false

            $resultat.Failed | Should -Be 0
            $resultat.Succeeded | Should -BeGreaterThan 0
            # Une soumission asynchrone n'est pas un transfert : la compter
            # comme telle produisait un rapport à 100 % sur une cible vide.
            $resultat.Submitted | Should -Be 0
        }

        It 'préserve versions, dates et auteurs — mesuré à destination' {
            Test-Prealable

            $fidelite = & (Join-Path $PSScriptRoot 'Test-MigrationFidelity.ps1') `
                -SourceUrl "$script:Site/$script:SourceLib" `
                -TargetUrl "$script:Site/$script:TargetLib"

            $fidelite.Compared | Should -BeGreaterThan 0 -Because 'zéro comparaison ne prouve rien'
            $fidelite.Ok | Should -BeTrue
        }
    }

    Context 'La reprise' {

        It 'ignore tout et ne retransfère rien' {
            Test-Prealable

            $reprise = Invoke-SPMigration -Plan (New-PlanDeTest) `
                -StatePath $script:StatePath -SkipPreflight -Resume -Confirm:$false

            # Une seconde migration complète signalerait que l'état persistant ne
            # remplit pas son rôle — c'est ce qui produisait 180 éléments à
            # destination pour 63 à la source.
            $reprise.Succeeded | Should -Be 0
            $reprise.Skipped | Should -BeGreaterThan 0
        }
    }

    Context 'Le rapport' {

        It 'ne pose aucune réserve sur une migration complète' {
            Test-Prealable

            $rapport = Get-SPMigrationReport -StatePath $script:StatePath

            $rapport.NothingTransferred | Should -BeFalse
            $rapport.Running | Should -Be 0
            $rapport.Alerts.Count | Should -Be 0 -Because 'une migration saine ne doit produire aucune réserve'
        }
    }
}
