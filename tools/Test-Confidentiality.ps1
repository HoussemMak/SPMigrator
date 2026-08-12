#Requires -Version 7.4
<#
.SYNOPSIS
    Vérifie qu'aucune donnée confidentielle ne se trouve dans le contenu publiable.

.DESCRIPTION
    Ce contrôle est la dernière barrière avant publication. Il est conçu pour être
    exécuté de trois façons :

      * à la main            : ./tools/Test-Confidentiality.ps1
      * en crochet pre-commit : ./tools/Install-GitHooks.ps1
      * en intégration continue

    Il analyse par défaut ce que Git suit réellement — c'est le seul périmètre qui
    part vers le dépôt distant. Les archives, journaux et dossiers `local/` sont
    hors périmètre parce qu'ils sont exclus par .gitignore.

    Philosophie : les motifs sont volontairement larges et la liste d'exceptions
    étroite et explicite. Un faux positif coûte trente secondes de vérification ;
    un faux négatif publie les données d'un client.

.PARAMETER Path
    Racine du dépôt. Par défaut, le dossier parent de ce script.

.PARAMETER IncludeUntracked
    Analyse aussi les fichiers non suivis (utile avant un premier `git add -A`).

.PARAMETER FromGitHistory
    Analyse tous les objets de l'historique Git au lieu de l'arbre de travail.
    Indispensable : une donnée retirée dans un commit récent reste présente dans
    les commits antérieurs et dans tout clone déjà réalisé.

.PARAMETER AsJson
    Sortie machine, pour l'intégration continue.

.EXAMPLE
    ./tools/Test-Confidentiality.ps1

.EXAMPLE
    ./tools/Test-Confidentiality.ps1 -IncludeUntracked

.OUTPUTS
    Objet { Ok, Findings, Scanned }. Code de sortie 1 si une fuite est détectée.
#>
[CmdletBinding()]
param(
    [string]$Path = (Split-Path $PSScriptRoot -Parent),
    [switch]$IncludeUntracked,
    [switch]$FromGitHistory,
    [switch]$AsJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Push-Location $Path
try {
    # ------------------------------------------------------------------ motifs
    # Chaque motif décrit une classe de donnée qui ne doit jamais être publiée.
    $rules = @(
        @{
            Name        = 'Tenant SharePoint réel'
            Pattern     = '(?i)\b([A-Za-z0-9][A-Za-z0-9-]{1,40})\.(sharepoint|onmicrosoft)\.com'
            Remediation = "Remplacez par contoso.sharepoint.com / contoso.onmicrosoft.com."
        }
        @{
            Name        = 'Identifiant d''application non nul'
            Pattern     = '(?i)(ClientId|AppId|ApplicationId)\s*[=:]\s*[''"]?(?!00000000-0000-0000-0000-000000000000)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
            Remediation = "Utilisez `${SPM_CLIENT_ID} ou un GUID nul."
        }
        @{
            Name        = 'Empreinte de certificat'
            Pattern     = '(?i)(thumbprint|empreinte)\s*[=:]\s*[''"]?[0-9a-f]{40}'
            Remediation = "Utilisez `${SPM_CERT_THUMBPRINT}."
        }
        @{
            Name        = 'Secret en clair'
            Pattern     = '(?i)\b(ClientSecret|password|motdepasse|passwd|apikey|api_key|access_token|refresh_token)[''"]?\s*[=:]\s*[''"][^''"\s${][^''"\s]{5,}'
            Remediation = 'Aucun secret ne doit figurer dans le dépôt, même expiré.'
        }
        @{
            Name        = 'Content Type ID réel'
            # Un Document Set générique fait 0x0120D520 + 32 hex. Au-delà, l'identifiant
            # est propre à une bibliothèque : il désigne un environnement client.
            Pattern     = '0x0120D520[0-9A-Fa-f]{40,}'
            Remediation = 'Remplacez par 0x0120D520<EXEMPLE-CONTENT-TYPE-ID>.'
        }
        @{
            Name        = 'Chemin UNC interne'
            # Les chemins UNC apparaissent avec 2 barres en PowerShell et 4 en JSON echappe.
            # Un chemin UNC commence en debut de litteral : les barres ne sont jamais
            # precedees d'un caractere de mot (sinon c'est un chemin local echappe).
            Pattern     = '(?<![A-Za-z0-9:])\\{2,4}[A-Za-z0-9][A-Za-z0-9._-]{2,}\\{1,2}[A-Za-z0-9._$-]+'
            Remediation = 'Utilisez \\serveur-fichiers\Partage.'
        }
        @{
            Name        = 'Chemin utilisateur local'
            Pattern     = '(?i)[A-Z]:\\Users\\(?!<|%|\$)[A-Za-z0-9._-]{2,}\\'
            Remediation = 'Utilisez un chemin relatif ou $HOME.'
        }
        @{
            Name        = 'Restriction de licence contradictoire'
            Pattern     = '(?i)(usage|utilisation)\s+interne\s+\S+'
            Remediation = 'Le dépôt est publié sous licence MIT : retirez toute restriction interne.'
        }
    )

    # ------------------------------------------------------------- exceptions
    # Valeurs neutres, fictives ou volontairement présentes.
    $allowed = @(
        'contoso.sharepoint.com', 'contoso.onmicrosoft.com'
        'contoso-admin.sharepoint.com', 'contoso-my.sharepoint.com'
        'ancien-tenant.com', 'nouveau-tenant.com', 'ancien.com', 'nouveau.com'
        'example.com', 'fabrikam.com', 'localhost'
        '00000000-0000-0000-0000-000000000000'
        '11111111-1111-1111-1111-111111111111'
        'f2b6a4d1-9c3e-4a7b-8d52-1e0c7a9b4f36'      # GUID du manifeste du module
        '0x0120D520<EXEMPLE-CONTENT-TYPE-ID>'
        '\\serveur-fichiers\'
        'noreply@anthropic.com'
    )

    # Fichiers dont le contenu décrit les règles elles-mêmes : les motifs y sont
    # attendus et ne constituent pas une fuite.
    # Réduit au strict minimum : chaque exemption est un angle mort. Ne figurent
    # ici que les fichiers qui DOIVENT contenir les motifs pour les rechercher
    # ou les démontrer. Tout le reste est contrôlé sans exception.
    $selfReferential = @(
        'tools/Test-Confidentiality.ps1'      # définit les motifs
        'Tests/Confidentiality.Tests.ps1'     # fixtures de détection attendue
    )

    function Test-Allowed {
        param([string]$Value)
        foreach ($a in $allowed) {
            if ($Value -like "*$a*") { return $true }
        }
        # Placeholders explicites : <TENANT>, ${VAR}, %VAR%, votre-…, your…
        if ($Value -match '(?i)(\$\{|<[A-Z_-]+>|%[A-Z_]+%|votre-|your|tenantname|yourdomain|monsite|mysite)') { return $true }
        return $false
    }

    # ------------------------------------------------------------- périmètre
    $textExtensions = '.ps1', '.psm1', '.psd1', '.md', '.json', '.csv', '.txt', '.yml', '.yaml', '.xml', '.gitignore', '.gitattributes'
    if ($FromGitHistory) {
        $findings = [System.Collections.Generic.List[object]]::new()
        $scanned = 0

        foreach ($entry in (git rev-list --objects --all)) {
            $parts = $entry -split ' ', 2
            $sha = $parts[0]
            $name = if ($parts.Count -gt 1) { $parts[1] } else { '(sans nom)' }

            $objectType = git cat-file -t $sha 2>&1 | Select-Object -First 1
            if ("$objectType" -ne 'blob') { continue }

            $ext = [System.IO.Path]::GetExtension($name).ToLowerInvariant()
            if ($ext -and $ext -notin $textExtensions) { continue }

            $normalized = $name -replace '\\', '/'
            if ($selfReferential -contains $normalized) { continue }

            $content = (git cat-file -p $sha 2>&1) -join "`n"
            if (-not $content) { continue }
            $scanned++

            foreach ($rule in $rules) {
                foreach ($match in [regex]::Matches($content, $rule.Pattern)) {
                    if (Test-Allowed $match.Value) { continue }
                    $findings.Add([pscustomobject]@{
                            Rule        = $rule.Name
                            File        = "$name (objet $($sha.Substring(0, 8)))"
                            Line        = 0
                            Value       = $match.Value
                            Remediation = "Un commit ne se corrige pas : recréez l'historique. " + $rule.Remediation
                        })
                }
            }
        }

        $result = [pscustomobject]@{
            Ok       = ($findings.Count -eq 0)
            Scanned  = $scanned
            Findings = $findings.ToArray()
        }

        if ($AsJson) { $result | ConvertTo-Json -Depth 6 }
        elseif ($result.Ok) {
            Write-Host "Historique Git : $scanned objet(s) analyse(s), aucune fuite detectee." -ForegroundColor Green
        }
        else {
            Write-Host "Historique Git : $($findings.Count) fuite(s) sur $scanned objet(s)." -ForegroundColor Red
            $findings | Select-Object -First 30 | ForEach-Object { Write-Host "    $($_.File)  ->  $($_.Value)" }
        }

        if (-not $result.Ok) { exit 1 }
        if (-not $AsJson) { return $result }
        return
    }

    $files = if ($IncludeUntracked) {
        Get-ChildItem -Recurse -File |
            Where-Object { $_.FullName -notmatch '[\\/](\.git|Archive-Scripts|Archive-ValidationScripts|TryandTest|local|Logs)[\\/]' } |
            ForEach-Object { Resolve-Path -Relative $_.FullName }
    }
    else {
        git ls-files
    }

    $findings = [System.Collections.Generic.List[object]]::new()
    $scanned = 0

    foreach ($file in $files) {
        $clean = ($file -replace '^\.[\\/]', '') -replace '\\', '/'
        if (-not (Test-Path -LiteralPath $clean)) { continue }

        $ext = [System.IO.Path]::GetExtension($clean).ToLowerInvariant()
        if ($ext -and $ext -notin $textExtensions) { continue }

        $isSelfRef = $selfReferential -contains $clean
        $content = Get-Content -LiteralPath $clean -Raw -ErrorAction SilentlyContinue
        if (-not $content) { continue }
        $scanned++

        foreach ($rule in $rules) {
            foreach ($match in [regex]::Matches($content, $rule.Pattern)) {
                if (Test-Allowed $match.Value) { continue }
                if ($isSelfRef) { continue }

                $line = ($content.Substring(0, $match.Index) -split "`n").Count
                $findings.Add([pscustomobject]@{
                        Rule        = $rule.Name
                        File        = $clean
                        Line        = $line
                        Value       = $match.Value
                        Remediation = $rule.Remediation
                    })
            }
        }
    }

    $result = [pscustomobject]@{
        Ok       = ($findings.Count -eq 0)
        Scanned  = $scanned
        Findings = $findings.ToArray()
    }

    if ($AsJson) {
        $result | ConvertTo-Json -Depth 6
    }
    else {
        if ($result.Ok) {
            Write-Host "Confidentialite : $scanned fichier(s) analyse(s), aucune fuite detectee." -ForegroundColor Green
        }
        else {
            Write-Host "Confidentialite : $($findings.Count) fuite(s) potentielle(s) sur $scanned fichier(s)." -ForegroundColor Red
            Write-Host ''
            $findings | Group-Object Rule | ForEach-Object {
                Write-Host "  [$($_.Name)]" -ForegroundColor Yellow
                $_.Group | ForEach-Object {
                    Write-Host "    $($_.File):$($_.Line)  ->  $($_.Value)"
                }
                Write-Host "    Correctif : $($_.Group[0].Remediation)" -ForegroundColor Gray
                Write-Host ''
            }
        }
    }

    if (-not $result.Ok) { exit 1 }
    if (-not $AsJson) { return $result }
}
finally {
    Pop-Location
}
