# Scénario de test d'intégration

Ces scripts s'exécutent **contre un vrai tenant SharePoint**. Contrairement aux tests
unitaires de `Tests/`, ils écrivent réellement — c'est le but : vérifier ce qu'aucun test
hors ligne ne peut établir.

> **N'exécutez ceci que sur un site bac à sable.** Les scripts créent, copient et
> suppriment des bibliothèques.

---

## Ce que le scénario cherche à établir

Toute la refonte repose sur une affirmation : les travaux de copie serveur-à-serveur
(`Copy-PnPFolder`) préservent l'historique des versions, les dates et les auteurs, là où le
cycle download → disque → upload les perdait.

**Cette affirmation n'a pas été vérifiée contre un tenant réel.** Elle découle de la
documentation et de la présence du commutateur `-IgnoreVersionHistory`, qui n'aurait aucun
sens si l'historique n'était pas conservé par défaut. C'est un raisonnement solide, pas une
preuve. `Test-MigrationFidelity.ps1` fournit la preuve — ou l'infirmation.

Si la préservation ne fonctionne pas dans votre tenant, il vaut mieux le découvrir ici que
pendant une migration de production.

---

## Le scénario, exécuté plutôt que lu

`Migration.Integration.Tests.ps1` transforme les neuf étapes ci-dessous en assertions. Un
scénario que personne ne déroule ne prouve rien — et celui-ci ne l'était pas.

```powershell
$env:SPM_TEST_SITE = 'https://<tenant>.sharepoint.com/sites/<bac-a-sable>'
$env:SPM_CLIENT_ID = '<client-id>'

Invoke-Pester ./Tests/Integration -Tag Integration
```

Sans `SPM_TEST_SITE`, chaque test **s'annonce ignoré** au lieu de tomber en panne : le fichier
vit donc dans la même suite que les autres, se découvre partout, et ne s'exécute que là où un
bac à sable existe. C'est ce qui lui évite le sort de l'ancien scénario, exclu de la CI et
oublié.

Ce que la suite exige, et qui n'était affirmé nulle part :

| Assertion | Ce qu'elle empêche |
|---|---|
| `Test-EngineReadiness` rend `Ok` | Conclure sur une migration alors que le moteur n'est pas apte ici |
| `ServerCopy = 'oui'`, sonde à l'appui | Supposer la préservation des versions au lieu de la mesurer |
| Le pré-vol **échoue** sur les cas limites | Un pré-vol inutile qui laisse passer fichier vide et nom trop long |
| `Failed = 0` **et** `Submitted = 0` | Compter une soumission asynchrone comme un transfert |
| `Fidelite.Compared > 0` **et** `Ok` | « Aucun écart » prononcé sur zéro comparaison |
| Reprise : `Succeeded = 0`, `Skipped > 0` | Un état persistant qui ne reprend rien et recopie tout |
| Rapport sans réserve | Un bilan vert sur une destination vide |

Le travail CI `integration` l'exécute à la demande (`workflow_dispatch`) et chaque nuit, avec
`SPM_TEST_SITE` en secret. Sans ce secret, le travail le **dit** au lieu de passer en vert :
des tests qui s'ignorent en silence se lisent comme des tests qui passent.

---

## Prérequis

```powershell
# 1. Application Entra ID (une fois par tenant)
Register-PnPEntraIDAppForInteractiveLogin `
    -ApplicationName "SPMigrator" `
    -Tenant <votre-tenant>.onmicrosoft.com `
    -SharePointDelegatePermissions AllSites.FullControl, TermStore.Read.All

# 2. Variables d'environnement
$env:SPM_CLIENT_ID = '<client-id-retourne>'
$env:SPM_TENANT    = '<votre-tenant>.onmicrosoft.com'

# 3. Vérifier l'environnement
Import-Module ./SPMigrator/SPMigrator.psd1
Test-SPMPrerequisite
```

Un site bac à sable est nécessaire. Les deux bibliothèques de test y seront créées.

---

## Déroulé

### Étape 0 — Aptitude, sans rien écrire

Avant de créer quoi que ce soit, vérifiez que le moteur tient debout **contre votre tenant**.
Les 190 tests unitaires prouvent que le code est cohérent ; ils ne prouvent pas que SharePoint
accepte ce qu'il envoie.

```powershell
./Tests/Integration/Test-EngineReadiness.ps1 `
    -SourceUrl 'https://<tenant>.sharepoint.com/sites/<src>/Documents partages' `
    -TargetUrl 'https://<tenant>.sharepoint.com/sites/<dst>/Archives'
```

Sept contrôles en lecture seule : prérequis, connexions, décodage des chemins, énumération de
la source, schéma et versionnage à destination, pré-vol en ligne, simulation. Aucune écriture.

| Contrôle en échec | Ce que cela veut dire |
|---|---|
| **3 Chemins decodes** | Un `%20` subsiste : le chemin n'atteindra pas SharePoint |
| **4 Enumeration** | Zéro élément — l'URL ne désigne pas ce que vous croyez, ou l'accès manque |
| **5 Versionnage** | Sans versionnage à destination, l'historique n'a nulle part où s'écrire |
| **6 Pre-vol** | À lire : sur un jeu à cas limites, l'échec est le résultat attendu |

Ajoutez `-ProbeCopy` pour trancher la seule question qui décide de tout le reste — l'API de
travaux de copie est-elle autorisée sur ce tenant ? Ce contrôle copie **un** fichier dans un
dossier sonde qu'il supprime ensuite. C'est le seul qui écrit, et il coûte trente secondes.

```powershell
./Tests/Integration/Test-EngineReadiness.ps1 -SourceUrl $src -TargetUrl $dst -ProbeCopy
```

Un refus ici signifie que l'historique des versions ne sera pas récupérable sans consentement
administrateur — mieux vaut le savoir avant d'avoir vidé une destination.

### Étape 1 — Préparer le jeu de test

```powershell
$site = 'https://<tenant>.sharepoint.com/sites/<bac-a-sable>'

./Tests/Integration/Initialize-TestFixture.ps1 -SiteUrl $site -LibraryName 'SPM-Test-Source' -IncludeEdgeCases
```

Crée une bibliothèque avec :

| Élément | Pourquoi |
|---|---|
| 5 fichiers × 3 versions | L'historique est l'enjeu central |
| Arborescence sur 3 niveaux | Copie récursive |
| Noms accentués (`éèàçù`) | Encodage d'URL, cause classique d'échec |
| Colonne personnalisée `SPMTestReference` | L'ancien moteur perdait les colonnes hors de sa liste devinée |
| Fichier vide, nom de 250 caractères | Cas limites que le pré-vol doit signaler |

Le script **vérifie** que les versions existent réellement. Sans historique à la source,
le test de fidélité ne prouverait rien.

### Étape 2 — Inventaire

```powershell
New-SPSiteInventory -SiteUrl $site -LibraryName 'SPM-Test-Source' -OutputPath ./local/inventaire.json
```

Attendu : volume, profondeur maximale 3, chemin le plus long, et un avertissement si une URL
approche la limite de 400 caractères.

### Étape 3 — Pré-vol (aucune écriture)

```powershell
$plan = New-SPMigrationPlan -InputObject @{
    source      = @{ type = 'sharepoint'; url = "$site/SPM-Test-Source" }
    destination = @{ url  = "$site/SPM-Test-Cible" }
    auth        = @{ mode = 'interactive'; clientId = $env:SPM_CLIENT_ID }
    validation  = @{ allowEmptyFiles = $false }
}

$preflight = Test-SPMigrationPlan -Plan $plan -Online
$preflight.Findings | Format-Table Severity, Rule, Path, Message -AutoSize
```

**Avec `-IncludeEdgeCases`, le pré-vol doit échouer** — c'est le résultat attendu. Il doit
signaler le fichier vide et, selon la profondeur, le nom trop long. Un pré-vol qui passerait
malgré ces pièges serait un pré-vol inutile.

### Étape 4 — Créer la destination et simuler

```powershell
Connect-SPMSite -Url $site -ClientId $env:SPM_CLIENT_ID -Interactive
New-PnPList -Title 'SPM-Test-Cible' -Template DocumentLibrary
Set-PnPList -Identity 'SPM-Test-Cible' -EnableVersioning $true -MajorVersions 50

Invoke-SPMigration -Plan $plan -SkipPreflight -WhatIf
```

Le versionnage doit être actif **à destination** : sans lui, aucun historique ne peut y être
écrit, quelle que soit la qualité du transfert.

### Étape 5 — Migrer

```powershell
Invoke-SPMigration -Plan $plan -SkipPreflight -Confirm:$false
```

`-SkipPreflight` uniquement parce que les cas limites sont volontaires. **En production, ne
jamais le passer.**

### Étape 6 — Le test qui compte

```powershell
./Tests/Integration/Test-MigrationFidelity.ps1 `
    -SourceUrl "$site/SPM-Test-Source" `
    -TargetUrl "$site/SPM-Test-Cible" `
    -ReportPath ./local/fidelite.json
```

Compare fichier par fichier : taille, nombre de versions, `Created`, `Modified`, `Author`,
`Editor`, colonnes personnalisées.

Interprétation :

| Résultat | Signification |
|---|---|
| `FIDELITE CONFIRMEE` | L'affirmation centrale du projet est vérifiée sur votre tenant |
| Écarts sur `Versions` | La copie n'a transféré que la version courante — à remonter, c'est structurant |
| Écarts sur `Created`/`Author` | Le service n'a pas conservé l'authorship dans cette configuration |
| Écarts sur `Metadonnees` | Une colonne n'existe pas à destination : appliquez d'abord `Copy-SPSiteStructure` |

### Étape 7 — Reprise et incrémental

```powershell
# Relance : tout doit être ignoré, rien re-transféré
Invoke-SPMigration -Plan $plan -SkipPreflight -Resume -Confirm:$false
```

Attendu : `Ignorées` égal au nombre d'unités, `Réussies` à zéro. Une seconde migration
complète signalerait que l'état persistant ne remplit pas son rôle.

### Étape 8 — Rapport

```powershell
Get-SPMigrationReport -StatePath ./Logs/*.state.ndjson -HtmlPath ./local/rapport.html
Invoke-Item ./local/rapport.html
```

### Étape 9 — Nettoyage

```powershell
./Tests/Integration/Remove-TestFixture.ps1 -SiteUrl $site -LibraryName 'SPM-Test-Source','SPM-Test-Cible'
```

---

## Grille de lecture

| Étape | Attendu | Si l'attendu n'est pas au rendez-vous |
|---|---|---|
| 1 | 5 fichiers, 3 versions chacun | Le versionnage n'était pas actif avant le téléversement |
| 3 | Pré-vol en **échec** sur les cas limites | Les règles de validation ne couvrent pas ce cas — à signaler |
| 5 | Migration terminée, 0 échec | Lire `Logs/*.ndjson`, chercher `throttled: true` |
| 6 | `FIDELITE CONFIRMEE` | Voir le tableau d'interprétation ci-dessus |
| 7 | Tout ignoré | L'état persistant ne remplit pas son rôle |

---

## Ce que ce scénario ne couvre pas

- **Volume.** Cinq fichiers ne disent rien du comportement sur 100 000. Le throttling
  n'apparaît qu'à l'échelle : `Get-SPMStatistics` restera probablement à zéro.
- **Migration entre tenants.** Le scénario reste dans un seul tenant, donc la correspondance
  d'identités n'est pas exercée.
- **Permissions.** `Copy-SPMigrationPermission` demande des éléments à héritage rompu, non
  créés ici.
- **Partage de fichiers vers SharePoint.** Le chemin `-LocalPath` n'est pas couvert.

Ces manques sont assumés : ce scénario valide la fidélité et le comportement nominal. La
tenue en charge se mesure sur un jeu réel.
