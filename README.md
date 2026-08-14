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
| Historique des versions | perdu | conservé par l'API — **pas encore mesuré contre un tenant**, voir la réserve ci-dessous |
| Created / Modified / Author / Editor | écrasés par la date du jour | **préservés, mesurés par relecture** |
| HTTP 429 / Retry-After | non géré → migration en échec | backoff exponentiel + jitter ; le `Retry-After` du serveur prime sur notre plafond |
| Jeton expiré en cours de route | toutes les unités restantes en échec | connexion rouverte, unité rejouée |
| Réglages de bibliothèque | versionnage, parfois | les sept réglages posés **même à faux**, puis relus |
| Échec à 80 % | tout recommencer | `-Resume` reprend où ça s'est arrêté |
| Validation avant lancement | aucune | pré-vol : URL, noms, tailles, extensions |
| Ce que le tenant autorise | découvert au premier échec | **mesuré avant** : copie serveur, droits, destination |
| Permissions uniques | option sans effet | reportées par le moteur : héritage rompu comme à la source, surplus de droit rapporté |
| Étiquettes de rétention | perdues sans un mot | comptées au pré-vol, réappliquées après copie |
| Enregistrements déclarés | perdus sans un mot | **nommés** : non restaurables, à redéclarer |
| Simulation | impossible | `-WhatIf` sur toute écriture |
| Exécution planifiée | impossible (invites interactives) | certificat / identité managée |

### La réserve, en toutes lettres

Ce tableau oppose SPMigrator à ce que fait un script de migration ordinaire. Une ligne mérite
d'être lue deux fois : **l'historique des versions n'a pas encore été mesuré contre un tenant.**

Les travaux de copie serveur-à-serveur sont conçus pour le conserver — c'est le sens du
commutateur `-IgnoreVersionHistory`, qui n'aurait aucun objet si l'historique n'était pas
préservé par défaut. C'est un raisonnement solide, pas une preuve. La seule migration réelle
menée avec cet outil portait sur des fichiers à **une seule** version : « Versions OK (1) » ne
prouve rien, un fichier sans historique ne peut pas en perdre.

Ce que cet outil mesure vraiment, il le mesure par relecture après écriture : dates, auteurs,
types de contenu et colonnes, sur 63 éléments migrés et vérifiés un à un.

Pour trancher la question des versions sur **votre** tenant, avant de vous engager :

```powershell
$env:SPM_TEST_SITE = 'https://<tenant>.sharepoint.com/sites/<bac-a-sable>'
$env:SPM_CLIENT_ID = '<client-id>'

./Tests/Integration/Initialize-TestFixture.ps1 -SiteUrl $env:SPM_TEST_SITE -IncludeEdgeCases
Invoke-Pester ./Tests/Integration -Tag Integration
```

Le jeu de test crée cinq fichiers à trois versions. Si la suite passe, la préservation est
établie chez vous — mesurée, pas supposée.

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

## Menu interactif

```powershell
./Start-SPMigrator.ps1
```

Point d'entrée unique pour qui ne veut pas retenir sept commandes. Le menu n'implémente
aucune logique de migration : chaque entrée appelle une fonction publique du module, si bien
qu'une correction du moteur profite au menu sans qu'il change.

```
   ETAT           1  Vérifier les prérequis
   PRÉPARATION    2  Charger un plan
                  3  Charger un lot CSV
                  4  Pré-vol : valider le plan courant
                  5  Inventaire d'un site
   EXÉCUTION      6  Copier le schéma (avant le contenu)
                  7  Migrer le contenu — SIMULATION
                  8  Migrer le contenu — RÉEL
                  9  Reprendre une migration interrompue
                 10  Rejouer les permissions
                 11  Exécuter le lot CSV
   APRÈS         12  Rapport de migration
   SITE ENTIER   13  Migrer un site — SIMULATION
                 14  Migrer un site — RÉEL (schéma + toutes les bibliothèques)
```

Les entrées **13 et 14** répondent à la limite « un plan = une bibliothèque » : elles énumèrent les
bibliothèques de la source, posent le schéma à destination, puis enchaînent un plan par
bibliothèque. Le titre d'une bibliothèque n'étant pas son URL — « Admin » peut vivre à
`/Documents partages` — la source est dérivée de l'URL réelle et la destination du titre.

Trois règles de sûreté sont câblées dans le menu :

- **La simulation précède le réel** dans la liste, et ce sont deux entrées distinctes. On ne
  déclenche pas un transfert en se trompant d'une touche.
- **Aucune exécution sans plan chargé**, et l'en-tête indique en permanence si le plan courant
  a passé le pré-vol. Migrer sans pré-vol exige une confirmation supplémentaire.
- **Aucune erreur n'interrompt la session** : une action qui échoue affiche sa cause et rend la
  main, l'état conservé.

Le menu accepte aussi un démarrage direct :

```powershell
./Start-SPMigrator.ps1 -PlanPath ./mon-plan.json
./Start-SPMigrator.ps1 -CsvPath ./examples/example-migration-batch.csv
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

### Un lot de migrations en CSV

Un plan décrit **une** source et **une** destination. Pour enchaîner plusieurs transferts, le
menu lit un CSV et génère un plan par ligne — validé par `New-SPMigrationPlan`, donc soumis
exactement aux mêmes règles qu'un plan écrit à la main.

Modèle : [`examples/example-migration-batch.csv`](examples/example-migration-batch.csv)

| Colonne | Rôle |
|---|---|
| `Name` | nom du lot — sert au nom du plan et au fichier d'état |
| `SourceType` | `sharepoint` ou `fileshare` |
| `Source` | URL SharePoint, ou chemin UNC si `fileshare` |
| `Destination` | URL de la bibliothèque ou du dossier cible |
| `PreserveVersions` | `true` / `false` — l'historique suit-il |
| `Incremental` | ne retransfère que ce qui a changé (signature taille + date) |
| `Recurse` | descendre dans les sous-dossiers |
| `Overwrite` | écraser à destination |
| `BlockedExtensions` | extensions refusées, séparées par `;` |
| `Enabled` | `false` désactive la ligne sans la supprimer |

Les valeurs booléennes acceptent `true/false`, `oui/non`, `vrai/faux`, `1/0`. Toute autre
valeur est **refusée** plutôt que devinée : une coquille sur `PreserveVersions` ne doit pas
se traduire silencieusement par un historique perdu.

---

## Commandes

| Commande | Rôle |
|---|---|
| `New-SPMigrationPlan` | Charge et valide un plan JSON/YAML |
| `Test-SPMigrationPlan` | Validation pré-vol, avec ou sans connexion (`-ProbeCapability`) |
| `Test-SPMTenantCapability` | Ce que le tenant autorise : copie serveur, création de bibliothèque, modèle de site |
| `Test-SPMigrationFidelity` | Compare la destination à la source après migration — dossiers compris |
| `Invoke-SPMigration` | Exécute le plan (`-WhatIf`, `-Resume`, `-Incremental`) |
| `New-SPSiteInventory` | Inventaire d'évaluation avant migration |
| `Get-SPMSite` | Énumère les sites visibles — le menu propose au lieu de faire saisir |
| `Copy-SPSiteStructure` | Colonnes, types de contenu, listes, vues, navigation (`-Method Auto`) |
| `Copy-SPSiteSchema` | Bibliothèques, réglages et colonnes, créés un par un — voie de secours |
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
- **La préservation de l'historique des versions n'est pas mesurée.** Une migration a été vérifiée
  de bout en bout — 63 éléments, dates, auteurs, types de contenu et colonnes conformes, relecture
  à l'appui — mais tous les fichiers de ce jeu n'avaient qu'une seule version. « Versions OK (1) »
  ne prouve donc rien. Utilisez `Tests/Integration/Initialize-TestFixture.ps1`, qui crée des
  fichiers à trois versions, pour trancher.
- **Un plan couvre UNE bibliothèque.** Migrer un site entier demande un plan par bibliothèque. Le
  modèle « une source, une destination » ne connaît pas la notion de site.
- **La montée en charge n'est pas éprouvée.** 63 éléments ne disent rien de 100 000 : le throttling
  n'apparaît qu'à l'échelle, et `Get-SPMStatistics` est resté à zéro retry.
- **Aucune parallélisation côté client.** Le débit dépend du service. `throttle.maxParallel` a été
  **retiré** du plan : il n'était lu par aucune ligne, et laissait croire à un levier qui n'existe
  pas. Un plan qui le porte encore reste accepté, avec un avertissement.
- **Ce que la migration ne transporte pas, et le dit** : dossiers système, permissions uniques
  (`Copy-SPMigrationPermission`, étape distincte), liens de partage, étiquettes de rétention et de
  confidentialité, pages et composants WebPart, affichages personnalisés, alertes, corbeille.
  Cette liste figure dans le résultat de `Invoke-SPMigration` (`NotMigrated`) et dans le journal.
- **Le repli local perd l'historique des versions.** `options.allowLocalFallback` autorise un
  téléchargement/téléversement quand la copie serveur est refusée sur un élément. Seule la version
  courante arrive alors — c'est une propriété du mécanisme, pas un réglage. Désactivé par défaut,
  pour que la perte soit un choix.
- **`options.async` ne confirme rien.** En mode asynchrone, le service accepte le travail sans
  l'avoir exécuté : l'unité est enregistrée `Submitted`, jamais `Completed`, et le bilan la compte
  à part. Le suivi de travail (`Receive-PnPCopyMoveJobStatus`) n'est pas branché — c'est pourquoi
  `async` vaut **faux** par défaut.
- **`options.recurse` ne s'applique qu'aux téléversements depuis un partage.** Une copie
  SharePoint vers SharePoint emporte l'arborescence complète : la récursion est le fait du service.
  `Copy-PnPFolder` refuse d'ailleurs `-Recurse` hors du jeu de paramètres `-LocalPath`.
- **Le repli `PerLibrary` du schéma ne reprend pas tout.** Il crée les bibliothèques et leurs
  colonnes — ce sans quoi aucun contenu ne peut atterrir. Navigation, sécurité de site, pages et
  entrées de sac de propriétés restent à la charge de l'opérateur.
- **Les principaux système ne se restaurent pas.** « Application SharePoint », `app@sharepoint` et
  le compte de flux de travail sont générés par le service dans leur tenant d'origine. Leur
  `Author`/`Editor` est signalé comme non restaurable ; les dates, elles, passent.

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
