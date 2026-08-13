function Test-SPMigrationPlan {
    <#
    .SYNOPSIS
        Validation pré-vol d'un plan de migration.

    .DESCRIPTION
        Vérifie, AVANT tout transfert, ce qui ferait échouer la migration en cours
        de route : longueur d'URL projetée, caractères interdits, noms réservés,
        fichiers vides ou trop volumineux, extensions bloquées, fichiers extraits.

        C'est l'étape que faisaient ShareGate et SPMT et que l'outil précédent
        n'avait pas du tout. Elle transforme des échecs partiels difficiles à
        reprendre en une liste d'anomalies connues avant le lancement.

        Sans -Online, la validation est purement locale : structure du plan,
        cohérence des options, règles de nommage applicables aux tâches déclarées.
        Avec -Online, l'arborescence source est réellement énumérée.

    .PARAMETER Plan
        Plan produit par New-SPMigrationPlan.

    .PARAMETER Online
        Se connecte et énumère la source pour valider chaque élément.

    .PARAMETER MaxItems
        Nombre maximal d'éléments inspectés en mode -Online (0 = illimité).
        Toute troncature est signalée explicitement dans le résultat.

    .EXAMPLE
        $plan = New-SPMigrationPlan -Path .\plan.json
        $result = Test-SPMigrationPlan -Plan $plan -Online
        $result.Findings | Where-Object Severity -eq 'Error'

    .OUTPUTS
        Objet { Ok, Findings, Statistics, Truncated }.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [pscustomobject]$Plan,

        [switch]$Online,

        [ValidateRange(0, [int]::MaxValue)]
        [int]$MaxItems = 0
    )

    process {
        $findings = [System.Collections.Generic.List[object]]::new()
        $stats = [ordered]@{
            ItemsInspected = 0
            Folders = 0
            Files = 0
            TotalBytes = 0
            MaxUrlLength = 0
            MaxDepth = 0
            LongestPath = ''
            LargestFile = ''
            LargestBytes = 0
            EnumerationFailures = 0
        }
        $truncated = $false

        # ------------------------------------------------ validations locales
        if ($Plan.Source.Type -eq 'fileshare') {
            if (-not (Test-Path -LiteralPath $Plan.Source.Path)) {
                $findings.Add((New-SPMValidationFinding -Severity Error -Rule 'source.path' `
                            -Message "Chemin source introuvable : $($Plan.Source.Path)" `
                            -Remediation 'Vérifiez le chemin ou les droits d''accès au partage.'))
            }
        }

        if ($Plan.Options.preservePermissions) {
            $findings.Add((New-SPMValidationFinding -Severity Warning -Rule 'options.preservePermissions' `
                        -Message 'La préservation des permissions est activée : elle est appliquée après le transfert et suppose que les principaux existent à destination.' `
                        -Remediation 'Fournissez une table de correspondance utilisateurs si les identités diffèrent entre les tenants.'))
        }

        if (-not $Plan.Options.preserveVersions) {
            $findings.Add((New-SPMValidationFinding -Severity Warning -Rule 'options.preserveVersions' `
                        -Message 'preserveVersions = false : seule la version courante sera migrée, l''historique sera perdu.' `
                        -Remediation 'Passez preserveVersions à true sauf besoin explicite de réduire le volume.'))
        }

        if ($Plan.Auth.Mode -eq 'interactive') {
            $findings.Add((New-SPMValidationFinding -Severity Info -Rule 'auth.mode' `
                        -Message 'Mode interactif : une invite d''authentification sera présentée. Inadapté à une exécution planifiée.' `
                        -Remediation 'Utilisez auth.mode = certificate ou managedidentity pour une exécution non surveillée.'))
        }

        # -------------------------------------------------- validations en ligne
        if ($Online) {
            # Chemins DÉCODÉS : voir Get-SPMServerRelativePath. Dériver de
            # .AbsolutePath ici ferait mesurer la longueur d'URL sur une forme
            # percent-encodée, donc sur des caractères qui n'existent pas.
            $destRoot = Get-SPMServerRelativePath -Url $Plan.Destination.Url

            # La connexion destination est ouverte des maintenant : elle sera reutilisee
            # par le pool lors de la migration, et son ouverture valide les identifiants.
            Get-SPMPlanConnection -Plan $Plan -Which Destination | Out-Null

            $items = @()
            if ($Plan.Source.Type -eq 'sharepoint') {
                $srcConnection = Get-SPMPlanConnection -Plan $Plan -Which Source
                $srcFolder = Get-SPMServerRelativePath -Url $Plan.Source.Url

                Write-SPMLog -Level INFO -Operation 'Preflight' -Message "Énumération de la source : $srcFolder"
                Clear-SPMEnumerationFailure
                $items = @(Get-SPMFolderInventory -FolderUrl $srcFolder -Connection $srcConnection)

                # Un sous-arbre illisible fausse tout ce qui suit : les compteurs,
                # la plus longue URL, le verdict. Le signaler comme erreur est le
                # seul moyen d'empêcher un pré-vol vert sur un inventaire tronqué.
                foreach ($echec in (Get-SPMEnumerationFailure)) {
                    $findings.Add((New-SPMValidationFinding -Severity Error -Rule 'source.enumeration' `
                                -Message "Dossier illisible : le sous-arbre n'a pas pu être inspecté ($($echec.Error))" `
                                -Path $echec.FolderUrl `
                                -Remediation 'Vérifiez les permissions du compte de migration sur ce dossier, puis relancez le pré-vol.'))
                }
                $stats.EnumerationFailures = @(Get-SPMEnumerationFailure).Count

                # Zéro élément sur une source SharePoint déclarée n'est presque
                # jamais un vrai « dossier vide » : c'est le symptôme d'une URL
                # qui ne désigne pas ce qu'on croit.
                if ($items.Count -eq 0 -and $stats.EnumerationFailures -eq 0) {
                    $findings.Add((New-SPMValidationFinding -Severity Error -Rule 'source.empty' `
                                -Message 'Aucun élément trouvé à la source. Un pré-vol ne peut rien conclure sur une énumération vide.' `
                                -Path $srcFolder `
                                -Remediation 'Vérifiez que source.url désigne bien une bibliothèque ou un dossier existant, et que le compte y a accès.'))
                }
            }
            else {
                Write-SPMLog -Level INFO -Operation 'Preflight' -Message "Énumération du partage : $($Plan.Source.Path)"
                $base = (Resolve-Path -LiteralPath $Plan.Source.Path).Path
                $items = @(Get-ChildItem -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
                        [pscustomobject]@{
                            Name = $_.Name
                            ServerRelativeUrl = $_.FullName.Substring($base.Length).Replace('\', '/').TrimStart('/')
                            IsFolder = $_.PSIsContainer
                            SizeBytes = if ($_.PSIsContainer) { 0 } else { $_.Length }
                            LastModified = $_.LastWriteTime
                            Depth = ($_.FullName.Substring($base.Length).Split([char]'\').Count - 1)
                        }
                    })
            }

            if ($MaxItems -gt 0 -and $items.Count -gt $MaxItems) {
                $truncated = $true
                Write-SPMLog -Level WARNING -Operation 'Preflight' -Message (
                    "Inspection limitée à $MaxItems éléments sur $($items.Count) : la couverture est PARTIELLE."
                )
                $items = $items[0..($MaxItems - 1)]
            }

            $blocked = @($Plan.Validation.blockedExtensions | ForEach-Object { "$_".ToLowerInvariant() })

            foreach ($item in $items) {
                $stats.ItemsInspected++
                if ($item.IsFolder) { $stats.Folders++ } else {
                    $stats.Files++
                    $stats.TotalBytes += $item.SizeBytes
                    if ($item.SizeBytes -gt $stats.LargestBytes) {
                        $stats.LargestBytes = $item.SizeBytes
                        $stats.LargestFile = $item.ServerRelativeUrl
                    }
                }
                if ($item.Depth -gt $stats.MaxDepth) { $stats.MaxDepth = $item.Depth }

                # --- nom ---
                $nameProblems = Test-SPMItemName -Name $item.Name -IsFolder:$item.IsFolder
                foreach ($p in $nameProblems) {
                    $findings.Add((New-SPMValidationFinding -Severity Error -Rule 'name' `
                                -Message $p -Path $item.ServerRelativeUrl `
                                -Remediation 'Renommez l''élément à la source avant migration.'))
                }

                # --- contraintes fichier ---
                if (-not $item.IsFolder) {
                    # L'état d'extraction n'était pas transmis : l'option
                    # validation.failOnCheckedOut existait dans le plan, était
                    # documentée, et n'était lue par aucune ligne. Une option
                    # qui ne fait rien est pire qu'une option absente.
                    $estExtrait = [bool]($item.PSObject.Properties['IsCheckedOut'] -and $item.IsCheckedOut)

                    $fileProblems = Test-SPMFileConstraint -Name $item.Name -SizeBytes $item.SizeBytes `
                        -BlockedExtensions $blocked -AllowEmptyFile:([bool]$Plan.Validation.allowEmptyFiles) `
                        -IsCheckedOut:$estExtrait
                    foreach ($p in $fileProblems) {
                        if ($p -in $nameProblems) { continue }

                        # Un fichier extrait bloque ou avertit selon le plan :
                        # son contenu non archivé ne partira pas, mais c'est à
                        # l'exploitant de décider si cela justifie un arrêt.
                        $severite = if ($p -match 'extrait|checked out') {
                            if ($Plan.Validation.failOnCheckedOut) { 'Error' } else { 'Warning' }
                        }
                        else { 'Error' }

                        $findings.Add((New-SPMValidationFinding -Severity $severite -Rule 'file' `
                                    -Message $p -Path $item.ServerRelativeUrl))
                    }
                }

                # --- longueur d'URL PROJETÉE à destination ---
                $relative = $item.ServerRelativeUrl
                if ($Plan.Source.Type -eq 'sharepoint') {
                    $srcBase = Get-SPMServerRelativePath -Url $Plan.Source.Url
                    if ($relative.StartsWith($srcBase, [StringComparison]::OrdinalIgnoreCase)) {
                        $relative = $relative.Substring($srcBase.Length).TrimStart('/')
                    }
                }
                $projected = "$destRoot/$relative"

                $urlCheck = Test-SPMUrlLength -ServerRelativeUrl $projected -MaxLength $Plan.Validation.maxUrlLength
                if ($urlCheck.Length -gt $stats.MaxUrlLength) {
                    $stats.MaxUrlLength = $urlCheck.Length
                    $stats.LongestPath = $projected
                }
                if (-not $urlCheck.Ok) {
                    $findings.Add((New-SPMValidationFinding -Severity Error -Rule 'url.length' `
                                -Message "URL de destination de $($urlCheck.Length) caractères (limite $($urlCheck.MaxLength))" `
                                -Path $projected -Remediation $urlCheck.RecommendedFix))
                }
                elseif ($urlCheck.Margin -lt 40) {
                    $findings.Add((New-SPMValidationFinding -Severity Warning -Rule 'url.length' `
                                -Message "URL de destination proche de la limite (marge : $($urlCheck.Margin) caractères)" `
                                -Path $projected))
                }
            }

            if ($stats.Files -gt $script:SPMLimits.ListViewThreshold) {
                $findings.Add((New-SPMValidationFinding -Severity Warning -Rule 'listview.threshold' `
                            -Message "$($stats.Files) fichiers dans un même périmètre : au-delà du seuil d'affichage de $($script:SPMLimits.ListViewThreshold)." `
                            -Remediation 'Prévoyez des colonnes indexées et des vues filtrées à destination.'))
            }
        }

        $errors = @($findings | Where-Object Severity -eq 'Error')
        $warnings = @($findings | Where-Object Severity -eq 'Warning')

        $result = [pscustomobject]@{
            Ok = ($errors.Count -eq 0)
            Findings = $findings.ToArray()
            ErrorCount = $errors.Count
            WarnCount = $warnings.Count
            Statistics = [pscustomobject]$stats
            Truncated = $truncated
            Online = [bool]$Online
        }

        Write-SPMLog -Level $(if ($result.Ok) { 'SUCCESS' } else { 'ERROR' }) -Operation 'Preflight' -Message (
            "Pré-vol : $($errors.Count) erreur(s), $($warnings.Count) avertissement(s), " +
            "$($stats.ItemsInspected) élément(s) inspecté(s)$(if ($truncated) { ' [TRONQUÉ]' })"
        ) -Data @{
            errors = $errors.Count
            warnings = $warnings.Count
            inspected = $stats.ItemsInspected
            truncated = $truncated
        }

        return $result
    }
}
