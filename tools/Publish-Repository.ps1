#Requires -Version 7.4
<#
.SYNOPSIS
    Publie le dépôt sur GitHub, après tous les contrôles.

.DESCRIPTION
    Regroupe en une commande vérifiée ce qui, fait à la main, se prête aux
    erreurs de copier-coller : remplacement des placeholders, création du dépôt
    distant, premier push, pose du tag.

    Rien n'est poussé tant que les quatre contrôles ne sont pas verts :
      1. confidentialité du contenu suivi
      2. confidentialité de l'historique Git complet
      3. analyse statique
      4. tests

    Le compte GitHub est déduit de `gh auth status` : aucun placeholder à
    remplacer, donc aucun placeholder oublié.

.PARAMETER Name
    Nom du dépôt distant. Par défaut SPMigrator.

.PARAMETER Visibility
    public ou private. Aucune valeur par défaut : c'est une décision explicite.

.PARAMETER Tag
    Tag à poser après le push, par exemple v0.1.0. Omettre pour ne pas taguer.

.PARAMETER WhatIf
    Affiche ce qui serait fait sans rien pousser.

.EXAMPLE
    ./tools/Publish-Repository.ps1 -Visibility private -WhatIf

.EXAMPLE
    ./tools/Publish-Repository.ps1 -Visibility public -Tag v0.1.0
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$Name = 'SPMigrator',

    [Parameter(Mandatory)]
    [ValidateSet('public', 'private')]
    [string]$Visibility,

    [ValidatePattern('^v\d+\.\d+\.\d+$')]
    [string]$Tag,

    [string]$RepositoryRoot = (Split-Path $PSScriptRoot -Parent)
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Push-Location $RepositoryRoot
try {
    # ------------------------------------------------------------- prérequis
    # Résolution explicite de l'exécutable : selon le PATH, « gh » peut désigner
    # un script d'enrobage non exécutable dans un pipeline PowerShell.
    $gh = Get-Command gh -All -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandType -eq 'Application' -and $_.Source -match '\.(exe|cmd|bat)$' } |
        Select-Object -First 1 -ExpandProperty Source

    if (-not $gh) {
        $gh = (Get-Command gh -ErrorAction SilentlyContinue).Source
    }
    if (-not $gh) {
        throw "Le CLI GitHub (gh) est introuvable. Installez-le : https://cli.github.com"
    }

    $authStatus = & $gh auth status 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) {
        throw "gh n'est pas authentifié. Exécutez : gh auth login"
    }

    $owner = [regex]::Match($authStatus, 'Logged in to \S+ account (\S+)').Groups[1].Value
    if (-not $owner) {
        throw "Impossible de déduire le compte GitHub depuis gh auth status."
    }
    Write-Host "Compte GitHub : $owner" -ForegroundColor Cyan

    # -------------------------------------------------------- contrôles bloquants
    Write-Host ''
    Write-Host 'Contrôles avant publication' -ForegroundColor Cyan
    Write-Host '───────────────────────────' -ForegroundColor DarkGray

    $checks = @(
        @{ Name = 'Confidentialité (contenu suivi)'; Action = { & "$PSScriptRoot/Test-Confidentiality.ps1" -Path $RepositoryRoot -AsJson | Out-Null } }
        @{ Name = 'Confidentialité (historique Git)'; Action = { & "$PSScriptRoot/Test-Confidentiality.ps1" -Path $RepositoryRoot -FromGitHistory -AsJson | Out-Null } }
        @{ Name = 'Analyse statique'; Action = {
                Import-Module PSScriptAnalyzer -ErrorAction Stop
                $files = git ls-files | Where-Object { $_ -match '\.(ps1|psm1|psd1)$' -and $_ -notlike 'legacy/*' }
                $issues = foreach ($f in $files) {
                    Invoke-ScriptAnalyzer -Path $f -Settings "$RepositoryRoot/PSScriptAnalyzerSettings.psd1" -ErrorAction SilentlyContinue
                }
                if ($issues) { throw "$($issues.Count) diagnostic(s) : $(($issues | Select-Object -First 3 | ForEach-Object { "$($_.ScriptName):$($_.Line)" }) -join ', ')" }
            }
        }
        @{ Name = 'Tests'; Action = {
                Import-Module Pester -MinimumVersion 5.0 -ErrorAction Stop
                $config = New-PesterConfiguration
                $config.Run.Path = "$RepositoryRoot/Tests"
                $config.Run.PassThru = $true
                $config.Output.Verbosity = 'None'
                $result = Invoke-Pester -Configuration $config
                if ($result.FailedCount -gt 0) { throw "$($result.FailedCount) test(s) en échec" }
            }
        }
    )

    foreach ($check in $checks) {
        Write-Host ("  {0,-36}" -f $check.Name) -NoNewline
        try {
            # -WhatIf ne doit JAMAIS simuler une vérification : un contrôle
            # simulé ne contrôle rien et rendrait la simulation trompeuse.
            # Seules les actions de publication sont concernées par -WhatIf.
            $output = & {
                $WhatIfPreference = $false
                & $check.Action
            } 2>&1
            Write-Host 'OK' -ForegroundColor Green
            if ($VerbosePreference -eq 'Continue' -and $output) {
                $output | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
            }
        }
        catch {
            Write-Host 'ECHEC' -ForegroundColor Red
            Write-Host "    $($_.Exception.Message)" -ForegroundColor Red
            throw "Publication interrompue : $($check.Name)"
        }
    }

    # ------------------------------------------- cohérence du manifeste
    $manifestPath = Join-Path $RepositoryRoot 'SPMigrator/SPMigrator.psd1'
    $manifestText = Get-Content -LiteralPath $manifestPath -Raw
    $declaredOwner = [regex]::Match($manifestText, "ProjectUri\s*=\s*'https://github\.com/([^/]+)/").Groups[1].Value

    if ($declaredOwner -ne $owner) {
        Write-Host ''
        Write-Host "  Le manifeste declare le compte '$declaredOwner' au lieu de '$owner'." -ForegroundColor Yellow
        if ($PSCmdlet.ShouldProcess($manifestPath, "Corriger le compte en '$owner'")) {
            $manifestText = $manifestText -replace "github\.com/$([regex]::Escape($declaredOwner))/", "github.com/$owner/"
            [System.IO.File]::WriteAllText($manifestPath, $manifestText, (New-Object System.Text.UTF8Encoding($true)))
            Write-Host "  Manifeste corrige." -ForegroundColor Green
        }
    }

    if (-not (git status --porcelain)) {
        Write-Host ''
        Write-Host 'Arbre de travail propre.' -ForegroundColor Green
    }
    else {
        throw "L'arbre de travail contient des modifications non commitees. Commitez-les d'abord."
    }

    # ------------------------------------------------------------- publication
    $repoUrl = "https://github.com/$owner/$Name"
    Write-Host ''
    Write-Host "Publication : $repoUrl ($Visibility)" -ForegroundColor Cyan

    $repoExists = $false
    & $gh repo view "$owner/$Name" 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { $repoExists = $true }

    if (-not $repoExists) {
        if ($PSCmdlet.ShouldProcess($repoUrl, "Creer le depot GitHub ($Visibility)")) {
            & $gh repo create "$owner/$Name" "--$Visibility" --description 'Moteur de migration SharePoint Online en PowerShell, pilote par plan declaratif.' --disable-wiki
            if ($LASTEXITCODE -ne 0) { throw "Echec de la creation du depot." }
            Write-Host "  Depot cree." -ForegroundColor Green
        }
    }
    else {
        Write-Host "  Le depot existe deja." -ForegroundColor Yellow
    }

    if (-not (git remote | Where-Object { $_ -eq 'origin' })) {
        if ($PSCmdlet.ShouldProcess("$repoUrl.git", "Ajouter le distant 'origin'")) {
            git remote add origin "$repoUrl.git"
            Write-Host "  Distant 'origin' ajoute." -ForegroundColor Green
        }
    }

    if ($PSCmdlet.ShouldProcess('origin/main', 'Pousser la branche main')) {
        git push -u origin main
        if ($LASTEXITCODE -ne 0) { throw "Echec du push de main." }
        Write-Host "  Branche main poussee." -ForegroundColor Green
    }

    if ($Tag) {
        $existing = git tag -l $Tag
        if ($existing) {
            $taggedCommit = git rev-list -n 1 $Tag
            $headCommit = git rev-parse HEAD
            if ($taggedCommit -ne $headCommit) {
                throw "Le tag $Tag existe deja mais pointe vers $($taggedCommit.Substring(0,8)) au lieu de HEAD ($($headCommit.Substring(0,8))). " +
                "Supprimez-le puis relancez :  git tag -d $Tag"
            }
        }
        elseif ($PSCmdlet.ShouldProcess($Tag, 'Creer le tag')) {
            git tag -a $Tag -m "Version $($Tag -replace '^v', '')"
        }

        if ($PSCmdlet.ShouldProcess("origin/$Tag", 'Pousser le tag (declenche la publication PSGallery)')) {
            git push origin $Tag
            if ($LASTEXITCODE -ne 0) { throw "Echec du push du tag." }
            Write-Host "  Tag $Tag pousse : le workflow de publication va demarrer." -ForegroundColor Green
        }
    }

    Write-Host ''
    Write-Host "Termine : $repoUrl" -ForegroundColor Green
    if ($Tag) {
        Write-Host "Suivi du workflow : gh run watch" -ForegroundColor Gray
    }
}
finally {
    Pop-Location
}
