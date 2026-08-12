# Contribuer à SPMigrator

Merci de votre intérêt. Ce document décrit ce qui est attendu d'une contribution.

## Environnement

- PowerShell **7.4.6** ou supérieur (édition Core)
- PnP.PowerShell **3.x** — `Install-Module PnP.PowerShell -Scope CurrentUser`
- Pester **5.x** — `Install-Module Pester -Scope CurrentUser -SkipPublisherCheck`
- PSScriptAnalyzer — `Install-Module PSScriptAnalyzer -Scope CurrentUser`

Vérification rapide : `Test-SPMPrerequisite`

## Première chose à faire après un clone

```powershell
./tools/Install-GitHooks.ps1
```

Cela installe un crochet `pre-commit` qui refuse tout commit contenant une donnée
confidentielle. **Les crochets Git ne sont pas versionnés** : chaque personne qui clone le
dépôt doit exécuter cette commande une fois.

C'est la barrière la plus importante du projet. Une donnée client entrée dans un commit y
reste : la supprimer dans un commit ultérieur ne l'efface ni de l'historique, ni des clones
déjà faits.

## Avant d'ouvrir une pull request

```powershell
# 0. Confidentialité — aucune donnée client ne doit sortir
./tools/Test-Confidentiality.ps1

# 1. Analyse statique — doit retourner zéro diagnostic
Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1

# 2. Tests — doivent tous passer
Invoke-Pester -Path ./Tests

# 3. Mise en forme automatique
Get-ChildItem -Recurse -Include *.ps1,*.psm1 | ForEach-Object {
    $formatted = Invoke-Formatter -ScriptDefinition (Get-Content $_ -Raw) -Settings ./PSScriptAnalyzerSettings.psd1
    [System.IO.File]::WriteAllText($_.FullName, $formatted, (New-Object System.Text.UTF8Encoding($true)))
}
```

## Conventions de code

- **Verbes approuvés uniquement** (`Get-Verb`). Aucun `Create-`, `Apply-`, `Ensure-`.
- **Aucun préfixe `PnP`** sur une fonction locale : cela usurpe l'espace de noms du module officiel.
- `Set-StrictMode -Version Latest` est actif. Les accès à des clés potentiellement absentes passent
  par `Get-SPMPlanValue`.
- **`Write-Host` est réservé aux scripts d'entrée.** Le code du module émet des objets et journalise
  via `Write-SPMLog`.
- Toute fonction qui écrit dans SharePoint porte `[CmdletBinding(SupportsShouldProcess)]` et
  respecte `-WhatIf`.
- Tout appel réseau passe par `Invoke-SPMWithRetry`. Aucune exception.
- Tout accès à un élément de liste passe par une requête ciblée (CAML, `Get-PnPFolderItem`),
  **jamais** par `Get-PnPListItem | Where-Object`.
- Un fichier de `Public/` définit exactement une fonction exportée, portant le nom du fichier.
- Fichiers en UTF-8 **avec BOM** (le contenu est majoritairement en français).

## Tests

Les tests ne doivent **jamais** exiger un tenant SharePoint. La logique testable est volontairement
séparée des appels réseau :

- `Get-SPMRetryDecision` — testée avec des exceptions synthétiques
- `Test-SPMItemName`, `Test-SPMUrlLength`, `Test-SPMFileConstraint` — fonctions pures
- `New-SPMigrationPlan` — validation de plans en mémoire
- Magasin d'état — fichiers temporaires

Une fonction interne se teste dans la portée du module :

```powershell
$module = Get-Module SPMigrator
& $module { Test-SPMItemName -Name 'CON.txt' }
```

## Ce qui sera refusé

- Un identifiant, une empreinte de certificat, un nom de tenant ou une URL de client réels —
  **y compris dans une fixture de test**. Utilisez `contoso.sharepoint.com`, un GUID nul, ou
  un GUID manifestement synthétique.
- Un journal d'exécution ou un CSV contenant de vraies données
- Un appel réseau non protégé par `Invoke-SPMWithRetry`
- Une opération d'écriture sans `-WhatIf`
- Du code sans test lorsque la logique est testable hors connexion

## Publier

```powershell
./tools/Publish-Repository.ps1 -Visibility private -WhatIf   # simulation
./tools/Publish-Repository.ps1 -Visibility private -Tag v0.1.0
```

Le script déduit le compte GitHub de `gh auth status` — il n'y a donc **aucun placeholder à
remplacer, donc aucun placeholder oublié**. Rien n'est poussé tant que les quatre contrôles ne
sont pas verts : confidentialité du contenu, confidentialité de l'historique, analyse statique,
tests.

Pousser un tag `v*.*.*` déclenche le workflow de publication PSGallery. Celui-ci vérifie en
plus que `ProjectUri` et `LicenseUri` désignent bien le dépôt courant **et répondent** : un
placeholder non résolu pointe vers une URL inexistante et bloque la publication.

## Signaler une anomalie

Précisez : version de PowerShell, version de PnP.PowerShell, résultat de `Test-SPMPrerequisite`,
plan anonymisé, et l'extrait de journal NDJSON correspondant.

## Sécurité

Pour une vulnérabilité, ne pas ouvrir d'issue publique — voir [SECURITY.md](SECURITY.md).
