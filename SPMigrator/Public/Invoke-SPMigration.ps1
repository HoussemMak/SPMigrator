function Invoke-SPMigration {
    <#
    .SYNOPSIS
        Exécute un plan de migration.

    .DESCRIPTION
        Moteur de migration reposant sur les travaux de copie serveur-à-serveur
        de SharePoint Online (Copy-PnPFolder / Copy-PnPFile), et non plus sur un
        cycle download vers disque temporaire puis upload.

        Apports par rapport au moteur précédent :
          * historique des versions, dates et auteurs préservés par le service
          * le contenu ne transite plus par le poste d'exécution
          * état persistant : -Resume reprend là où l'exécution précédente s'est arrêtée
          * -Incremental ne re-migre que ce qui a changé (taille + date, pas seulement l'existence)
          * throttling 429/503 absorbé par le socle de résilience
          * -WhatIf simule intégralement sans aucune écriture

    .PARAMETER Plan
        Plan produit par New-SPMigrationPlan.

    .PARAMETER StatePath
        Fichier d'état NDJSON. Par défaut : .\Logs\<nom-du-plan>.state.ndjson

    .PARAMETER Resume
        Reprend une exécution : les unités déjà terminées sont ignorées.

    .PARAMETER Incremental
        Ne migre que les unités dont la signature source a changé.
        Surcharge options.incremental du plan.

    .PARAMETER SkipPreflight
        Saute la validation pré-vol. Déconseillé : à réserver aux relances.

    .EXAMPLE
        $plan = New-SPMigrationPlan -Path .\plan.json
        Invoke-SPMigration -Plan $plan -WhatIf

    .EXAMPLE
        Invoke-SPMigration -Plan $plan -Resume

    .OUTPUTS
        Objet de synthèse { Succeeded, Failed, Skipped, Duration, StatePath, Findings }.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [pscustomobject]$Plan,

        [string]$StatePath,

        [switch]$Resume,

        [switch]$Incremental,

        [switch]$SkipPreflight
    )

    process {
        $started = Get-Date

        # ------------------------------------------------------- configuration
        Set-SPMConfiguration `
            -MaxRetries $Plan.Throttle.maxRetries `
            -BaseDelayMs $Plan.Throttle.baseDelayMs `
            -MaxDelayMs $Plan.Throttle.maxDelayMs

        if (-not $StatePath) {
            $safeName = ($Plan.Name -replace '[^\w\-]', '_')
            $StatePath = Join-Path (Join-Path (Get-Location) 'Logs') "$safeName.state.ndjson"
        }

        $stateInfo = Initialize-SPMState -Path $StatePath -Fresh:(-not $Resume)
        Write-SPMLog -Level INFO -Operation 'Migration' -Message (
            "Démarrage de '$($Plan.Name)' — état : $StatePath ($($stateInfo.Completed)/$($stateInfo.Units) déjà terminées)"
        )

        $useIncremental = $Incremental -or [bool]$Plan.Options.incremental

        # ------------------------------------------------------------ pré-vol
        $preflight = $null
        if (-not $SkipPreflight) {
            $preflight = Test-SPMigrationPlan -Plan $Plan -Online
            if (-not $preflight.Ok) {
                Write-SPMLog -Level ERROR -Operation 'Migration' -Message (
                    "Pré-vol en échec : $($preflight.ErrorCount) erreur(s) bloquante(s). Migration annulée."
                )
                return [pscustomobject]@{
                    Succeeded = 0; Failed = 0; Skipped = 0
                    Aborted = $true
                    Reason = 'Pré-vol en échec'
                    Duration = (Get-Date) - $started
                    StatePath = $StatePath
                    Findings = $preflight.Findings
                }
            }
        }
        else {
            Write-SPMLog -Level WARNING -Operation 'Migration' -Message 'Pré-vol ignoré (-SkipPreflight) : des échecs en cours de route sont possibles.'
        }

        # ------------------------------------------------- construction du lot
        $units = Build-SPMWorkUnit -Plan $Plan
        Write-SPMLog -Level INFO -Operation 'Migration' -Message "$($units.Count) unité(s) de travail à traiter"

        $succeeded = 0
        $submitted = 0
        $failed = 0
        $skipped = 0
        $simulated = 0

        # Deux connexions, deux rôles distincts :
        #   * la SOURCE soumet le travail de copie — CreateCopyJobs s'invoque sur
        #     le site qui détient le contenu à exporter ;
        #   * la DESTINATION prépare la cible (création des dossiers).
        # N'ouvrir que la destination, comme le faisait la version précédente,
        # revenait à demander au site cible d'exporter un contenu qu'il n'a pas.
        $destConnection = $null
        $srcConnection = $null
        if ($PSCmdlet.ShouldProcess($Plan.Destination.Url, 'Se connecter aux deux sites')) {
            $destConnection = Get-SPMPlanConnection -Plan $Plan -Which Destination
            if ($Plan.Source.Type -eq 'sharepoint') {
                $srcConnection = Get-SPMPlanConnection -Plan $Plan -Which Source
            }
        }

        # Un téléversement depuis un partage réseau part forcément de la
        # destination : il n'y a pas de site source à interroger.
        $submitConnection = $srcConnection ?? $destConnection

        # ------------------------------------------------------------ exécution
        foreach ($unit in $units) {
            $key = Get-SPMStateKey -SourceUrl $unit.Source -TargetUrl $unit.Target
            $signature = if ($useIncremental) { $unit.Signature } else { $null }

            if (Test-SPMUnitCompleted -Key $key -SourceSignature $signature) {
                $skipped++
                Write-SPMLog -Level DEBUG -Operation 'Migration' -Message "Déjà à jour, ignorée : $($unit.Source)"
                continue
            }

            Write-SPMStateRecord -Key $key -Status Running -SourceUrl $unit.Source -TargetUrl $unit.Target

            $result = Invoke-SPMCopyJob `
                -SourceUrl $unit.SourceUrl `
                -LocalPath $unit.LocalPath `
                -TargetUrl $unit.Target `
                -Kind $unit.Kind `
                -PreserveVersions ([bool]$Plan.Options.preserveVersions) `
                -Overwrite:([bool]$Plan.Options.overwrite) `
                -Recurse:([bool]$Plan.Options.recurse) `
                -AllowSchemaMismatch:([bool]$Plan.Options.allowSchemaMismatch) `
                -NoWait:([bool]$Plan.Options.async) `
                -Connection $submitConnection `
                -DestinationConnection $destConnection

            if ($result.Simulated) {
                $simulated++
                continue
            }

            if ($result.Success) {
                # Une soumission asynchrone n'est pas une réussite : le service
                # a accepté le travail, il ne l'a pas encore exécuté. L'écrire
                # « Completed » produisait un rapport à 100 % de réussite sur une
                # destination restée vide.
                if ($Plan.Options.async) {
                    $submitted++
                    Write-SPMStateRecord -Key $key -Status Submitted -SourceUrl $unit.Source -TargetUrl $unit.Target `
                        -JobId $result.JobId `
                        -Data @{ durationMs = [int]$result.Duration.TotalMilliseconds }
                }
                else {
                    $succeeded++
                    Write-SPMStateRecord -Key $key -Status Completed -SourceUrl $unit.Source -TargetUrl $unit.Target `
                        -SourceSignature $unit.Signature -JobId $result.JobId `
                        -Data @{ durationMs = [int]$result.Duration.TotalMilliseconds }
                }
            }
            else {
                $failed++
                Write-SPMStateRecord -Key $key -Status Failed -SourceUrl $unit.Source -TargetUrl $unit.Target `
                    -Error $result.Error
            }
        }

        if ($submitted) {
            Write-SPMLog -Level WARNING -Operation 'Migration' -Message (
                "$submitted travail(aux) SOUMIS et non confirmés (options.async). " +
                "Leur exécution par le service n'est pas vérifiée : ne les comptez pas comme migrés " +
                "tant que le suivi de travail n'est pas branché. Posez options.async = false pour " +
                "obtenir un résultat confirmé."
            )
        }

        $duration = (Get-Date) - $started
        $spmStats = Get-SPMStatistics

        Write-SPMLog -Level $(if ($failed -eq 0 -and $submitted -eq 0) { 'SUCCESS' } else { 'WARNING' }) -Operation 'Migration' -Message (
            "Terminé en $($duration.ToString('hh\:mm\:ss')) — $succeeded confirmée(s), $failed en échec, $skipped ignorée(s)" +
            $(if ($submitted) { ", $submitted SOUMISE(S) NON CONFIRMÉE(S)" }) +
            $(if ($simulated) { ", $simulated simulée(s)" })
        ) -Data @{
            succeeded = $succeeded
            submitted = $submitted
            failed = $failed
            skipped = $skipped
            simulated = $simulated
            durationMs = [int]$duration.TotalMilliseconds
            retries = $spmStats.Retries
            throttleEvents = $spmStats.ThrottleEvents
        }

        if ($failed -gt 0) {
            Write-SPMLog -Level INFO -Operation 'Migration' -Message (
                "Relancez avec -Resume pour ne retraiter que les $failed unité(s) en échec."
            )
        }

        return [pscustomobject]@{
            Succeeded = $succeeded
            Submitted = $submitted
            Failed = $failed
            Skipped = $skipped
            Simulated = $simulated
            Aborted = $false
            Reason = $null
            Duration = $duration
            StatePath = $StatePath
            Resilience = $spmStats
            Findings = if ($preflight) { $preflight.Findings } else { @() }
        }
    }
}
