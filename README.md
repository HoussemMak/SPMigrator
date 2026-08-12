# SPMigrator

Moteur de migration SharePoint Online en PowerShell, piloté par un plan déclaratif.

[![PowerShell 7.4+](https://img.shields.io/badge/PowerShell-7.4%2B-5391FE)](https://github.com/PowerShell/PowerShell)
[![PnP.PowerShell 2.12+](https://img.shields.io/badge/PnP.PowerShell-2.12%2B-0078D4)](https://pnp.github.io/powershell/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

---

## Pourquoi cet outil

La plupart des scripts de migration SharePoint écrits en PowerShell téléchargent chaque fichier
sur le disque puis le renvoient vers la destination. Cette approche **perd l'historique des
versions, les dates et les auteurs d'origine**, sature la bande passante, et s'effondre dès que
SharePoint Online applique une limitation de débit.

SPMigrator prend le problème autrement :

| | Script de migration typique | SPMigrator |
|---|---|---|
| Transfert | download → disque → upload | travail de copie **serveur-à-serveur** |
| Historique des versions | perdu | **préservé** |
| Created / Modified / Author / Editor | écrasés par la date du jour | **préservés** |
| HTTP 429 / Retry-After | non géré → migration en échec | backoff exponentiel + jitter, `Retry-After` respecté |
| Échec à 80 % | tout recommencer | `-Resume` reprend où ça s'est arrêté |
| Validation avant lancement | aucune | pré-vol : URL, noms, tailles, extensions |
| Simulation | impossible | `-WhatIf` sur toute écriture |
| Exécution planifiée | impossible (invites interactives) | certificat / identité managée |

---

## Installation

```powershell
# Prérequis : PowerShell 7.4.6+ et PnP.PowerShell 3.x
Install-Module PnP.PowerShell -Scope CurrentUser

git clone https://github.com/HoussemMak/SPMigrator.git
Import-Module ./SPMigrator/SPMigrator/SPMigrator.psd1
```

Vérifiez que l'environnement convient :

```powershell
Test-SPMPrerequisite
```

### Enregistrement de l'application Entra ID

Depuis septembre 2024, PnP.PowerShell n'embarque plus d'application multi-tenant par défaut :
**vous devez enregistrer la vôtre**. Une seule commande suffit :

```powershell
Register-PnPEntraIDAppForInteractiveLogin `
    -ApplicationName "SPMigrator" `
    -Tenant contoso.onmicrosoft.com `
    -SharePointDelegatePermissions AllSites.FullControl, TermStore.Read.All
```

> L'inscription interactive passe par une cmdlet **distincte**, pas par un commutateur :
> `Register-PnPEntraIDApp` crée une application *application seule* avec certificat, tandis que
> `Register-PnPEntraIDAppForInteractiveLogin` crée une application à permissions **déléguées**.
> Les permissions déléguées n'excèdent jamais les droits de la personne connectée : l'application
> ne peut pas faire plus que vous.

Notez le `ClientId` retourné, puis exposez-le à l'outil :

```powershell
$env:SPM_CLIENT_ID       = '<votre-client-id>'
$env:SPM_TENANT          = 'contoso.onmicrosoft.com'
$env:SPM_CERT_THUMBPRINT = '<empreinte>'   # pour l'exécution non surveillée
```

---

## Démarrage rapide

### 1. Évaluer avant de migrer

```powershell
New-SPSiteInventory -SiteUrl https://contoso.sharepoint.com/sites/RH -OutputPath ./inventaire.json
```

Retourne le nombre d'éléments, le volume, la profondeur maximale, le chemin le plus long et le
plus gros fichier — tout ce qu'il faut pour dimensionner les vagues et anticiper les échecs
d'URL trop longue.

### 2. Décrire la migration

```powershell
Copy-Item ./examples/plan-sharepoint-to-sharepoint.json ./mon-plan.json
$plan = New-SPMigrationPlan -Path ./mon-plan.json
```

### 3. Valider avant de toucher quoi que ce soit

```powershell
$preflight = Test-SPMigrationPlan -Plan $plan -Online
$preflight.Findings | Where-Object Severity -eq 'Error' | Format-Table Path, Message, Remediation
```

### 4. Simuler, puis exécuter

```powershell
Invoke-SPMigration -Plan $plan -WhatIf      # aucune écriture
Invoke-SPMigration -Plan $plan              # pour de vrai
Invoke-SPMigration -Plan $plan -Resume      # après un échec partiel
```

### 5. Rendre compte

```powershell
Get-SPMigrationReport -StatePath ./Logs/mon-plan.state.ndjson -HtmlPath ./rapport.html
```

---

## Le plan de migration

```json
{
  "source":      { "type": "sharepoint", "url": "https://contoso.sharepoint.com/sites/A/Documents" },
  "destination": { "url": "https://contoso.sharepoint.com/sites/B/Documents" },
  "auth": {
    "mode": "certificate",
    "clientId":   "${SPM_CLIENT_ID}",
    "tenant":     "${SPM_TENANT}",
    "thumbprint": "${SPM_CERT_THUMBPRINT}"
  },
  "options": {
    "preserveVersions": true,
    "incremental": true,
    "throttle": { "maxRetries": 6, "baseDelayMs": 1000 }
  },
  "validation": {
    "maxUrlLength": 400,
    "blockedExtensions": [".pst", ".exe"]
  }
}
```

`${NOM}` est résolu depuis les variables d'environnement : **aucun identifiant ni secret dans le
fichier versionné**. Une variable référencée mais absente provoque une erreur explicite au
chargement, jamais un échec obscur en cours d'exécution.

### Modes d'authentification

| Mode | Usage | Non surveillé |
|---|---|---|
| `interactive` | poste de travail, MFA | non |
| `devicelogin` | poste sans navigateur | non |
| `certificate` | tâche planifiée, CI | **oui** |
| `managedidentity` | Azure Automation, Functions | **oui** |

---

## Commandes

| Commande | Rôle |
|---|---|
| `New-SPMigrationPlan` | Charge et valide un plan JSON/YAML |
| `Test-SPMigrationPlan` | Validation pré-vol, avec ou sans connexion |
| `Invoke-SPMigration` | Exécute le plan (`-WhatIf`, `-Resume`, `-Incremental`) |
| `New-SPSiteInventory` | Inventaire d'évaluation avant migration |
| `Copy-SPSiteStructure` | Colonnes, types de contenu, listes, vues, navigation |
| `Copy-SPMigrationPermission` | Permissions uniques + correspondance d'identités |
| `Get-SPMigrationReport` | Rapport objet + HTML depuis l'état structuré |
| `Invoke-SPMWithRetry` | Exécute un bloc avec résilience au throttling |
| `Connect-SPMSite` | Connexion PnP mise en pool, réutilisable |
| `Test-SPMPrerequisite` | Diagnostic d'environnement |

### Ordre recommandé d'une migration complète

```powershell
# 1. Évaluer
New-SPSiteInventory -SiteUrl $src -OutputPath ./inventaire.json

# 2. Poser le schéma AVANT le contenu : sans colonnes ni types de contenu,
#    les métadonnées n'ont nulle part où atterrir.
Copy-SPSiteStructure -SourceSiteUrl $src -TargetSiteUrl $dst -TemplatePath ./modele.xml

# 3. Migrer le contenu
$plan = New-SPMigrationPlan -Path ./mon-plan.json
Invoke-SPMigration -Plan $plan

# 4. Rejouer les permissions uniques (les travaux de copie ne les transportent pas)
Copy-SPMigrationPermission -SourceSiteUrl $src -TargetSiteUrl $dst `
    -SourceList Documents -TargetList Documents `
    -IdentityMapPath ./examples/example-identity-map.csv

# 5. Rendre compte
Get-SPMigrationReport -StatePath ./Logs/mon-plan.state.ndjson -HtmlPath ./rapport.html
```

### Correspondance d'identités entre tenants

Migrer d'un tenant vers un autre change les principaux : `jean@ancien.com` n'existe pas chez
`nouveau.com`. Fournissez une table à deux colonnes :

```csv
SourceLogin,TargetLogin
jean.dupont@ancien-tenant.com,jean.dupont@nouveau-tenant.com
i:0#.f|membership|paul@ancien-tenant.com,paul.durand@nouveau-tenant.com
ancien.collaborateur@ancien-tenant.com,
```

Une cible vide marque une exclusion volontaire. **Toute identité rencontrée sans correspondance
est rapportée en fin d'exécution** — une permission perdue en silence est le pire résultat
possible. `-StrictIdentityMapping` refuse d'appliquer une permission non mappée plutôt que de
réutiliser l'identité source.

---

## Journalisation et état

Deux fichiers, deux rôles distincts :

- **`*.ndjson` (journal)** — une ligne = un événement JSON. Interrogeable directement :
  ```powershell
  Get-Content ./Logs/run.ndjson | ConvertFrom-Json |
    Where-Object throttled | Measure-Object delayMs -Sum
  ```
- **`*.state.ndjson` (état)** — une ligne = l'état d'une unité de travail. C'est la source de
  vérité pour `-Resume`, le mode incrémental et le rapport. Les compteurs ne sont **jamais**
  reconstruits en cherchant des sous-chaînes dans un log.

---

## Outils complémentaires

Le dépôt contient aussi des scripts autonomes hérités, modernisés pour s'appuyer sur le même socle :

| Script | Rôle |
|---|---|
| `SharePoint-CreateFolders-FromCSV-V2.ps1` | Crée dossiers et Document Sets depuis un CSV, avec métadonnées typées (taxonomie, date, texte, nombre, choix, booléen) |
| `SharePoint-FolderStructureReplicator.ps1` | Réplique une arborescence sans copier les fichiers |
| `Diagnostic-SharePointEnvironment.ps1` | Diagnostic de tenant |
| `Explore-TermStore.ps1`, `List-AllTerms.ps1` | Exploration du magasin de termes |

Exemple :

```powershell
./SharePoint-CreateFolders-FromCSV-V2.ps1 -CsvPath ./examples/example-FolderCreation.csv -NonInteractive -WhatIf
```

---

## Limites connues

- **L'API sous-jacente est celle des travaux de copie serveur-side (`CreateCopyJobs`)**, pas l'API
  de migration à conteneurs Azure utilisée par SPMT — cette dernière n'est pas exposée par
  PnP.PowerShell. Le débit maximal atteignable reste donc inférieur à celui de SPMT ou ShareGate,
  même si les propriétés migrées sont équivalentes.
- Les **permissions** sont rejouées après le transfert, pas pendant : `Copy-SPMigrationPermission`
  est une étape distincte à lancer explicitement.
- Les **liens de partage** et les **étiquettes de rétention / confidentialité** ne sont pas migrés.
- Les **fichiers extraits (checked out)** sont signalés par le pré-vol mais ne sont pas archivés
  automatiquement : le contenu non archivé n'est pas transféré.
- Les **pages modernes et composants WebPart** ne sont pas migrés (`Copy-SPSiteStructure` couvre le
  schéma, pas le contenu éditorial).
- La **parallélisation** repose sur l'asynchronisme des travaux côté service (`-NoWait`) ; il n'y a
  pas encore d'ordonnanceur multi-tâches côté client.

---

## Contribuer

Voir [CONTRIBUTING.md](CONTRIBUTING.md). En bref :

```powershell
./tools/Install-GitHooks.ps1                 # une fois, après le clone
./tools/Test-Confidentiality.ps1             # aucune donnée client ne doit sortir
Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
Invoke-Pester -Path ./Tests
```

Zéro diagnostic et zéro test en échec sont exigés avant toute fusion.

### Confidentialité

Ce projet est issu de scripts ayant manipulé des données clients réelles. Un crochet
`pre-commit` refuse tout commit contenant un tenant réel, un ClientId non nul, une empreinte
de certificat, un secret, un chemin UNC interne ou un Content Type ID propre à une
bibliothèque — **y compris dans une fixture de test**. L'intégration continue vérifie en plus
l'historique complet. Détails dans [SECURITY.md](SECURITY.md).

## Licence

[MIT](LICENSE)
