# Audit technique & plan de modernisation
## SP-Site-Migrator → outil de migration SharePoint open source

> Audit réalisé le 12 août 2026 · Environnement analysé : PowerShell 7.6.3, PnP.PowerShell 3.1.0 / 2.12.0 / 1.12.0, Pester 5.7.1
> Périmètre : 471 fichiers, ~15 scripts de production, 3 modules, 4 générations d'outils superposées

---

## 1. Synthèse exécutive

L'outil actuel **fonctionne** pour son cas d'usage d'origine (créer des dossiers et Document Sets pilotés par CSV chez un tenant précis), mais il n'est **pas un moteur de migration** au sens ShareGate/SPMT. Trois écarts structurels le séparent du marché :

| # | Écart structurel | Gravité |
|---|---|---|
| 1 | Le transfert de fichiers passe par **download → disque temporaire → upload** au lieu de la **Migration API SharePoint** (server-side, asynchrone). Perte de l'historique de versions, des auteurs et des dates. | 🔴 Bloquant |
| 2 | **Zéro gestion du throttling (HTTP 429 / Retry-After)**. C'est la première cause d'échec des migrations volumineuses sur SPO. | 🔴 Bloquant |
| 3 | **Aucun état persistant / reprise**. Un échec à 80 % impose de tout relancer ; « déjà existant » ≠ « déjà migré correctement ». | 🔴 Bloquant |

À cela s'ajoutent : authentification interactive uniquement (impossible en CI/tâche planifiée), identifiants et nom de tenant en dur dans 266 fichiers, quatre générations de code dupliqué, aucun test, aucun packaging, aucun dépôt Git.

**Bonne nouvelle :** l'environnement dispose déjà de tout le nécessaire (PS 7.6, PnP 3.1, Pester 5.7). Les briques modernes existent dans PnP 3.1 — elles ne sont simplement pas utilisées.

---

## 2. État des lieux

### 2.1 Générations de code superposées

| Génération | Fichiers | Rôle | Statut réel |
|---|---|---|---|
| G1 – Migration site→site | `SharePointMigration.psm1`, `.ps1`, `-FINAL.ps1` | Copie de fichiers + métadonnées, jobs parallèles | Actif mais moteur obsolète |
| G2 – Réplication de structure | `SharePointFolderStructure.psm1`, `SharePoint-FolderStructureReplicator.ps1` | Arborescence sans fichiers | Actif |
| G3 – Outil unifié | `NotOKSharePoint-MigrationTool-Unified.ps1` (67 Ko) | « All-in-one » + vérification + recovery | Le nom du fichier dit déjà l'essentiel |
| G4 – Création par CSV | `SharePoint-CreateFolders-FromCSV[-V2].ps1` | Dossiers/DocSets + métadonnées multi-types | Le plus récent et le plus utilisé |

Aucune de ces générations ne partage de socle commun. Résultat mesuré :

```
Parse-SharePointPath   → défini 3 fois (hors archives)
Safe-UrlDecode         → défini 3 fois
Write-Log              → défini 4 fois
Show-Progress          → défini 4 fois
Connect-SharePointSite → défini 2 fois
New-SharePointFolder   → défini 2 fois
```

Pire : `Get-DocumentSetContentType` est **défini deux fois dans le même fichier**
([SharePoint-CreateFolders-FromCSV-V2.ps1:306](SharePoint-CreateFolders-FromCSV-V2.ps1#L306) et [:656](SharePoint-CreateFolders-FromCSV-V2.ps1#L656)).
PowerShell garde la dernière définition — la première (~100 lignes, avec sa logique de cache et de fallback `PreferredContentTypeId`) est **du code mort silencieux**. Les deux versions ont des signatures différentes (`-PreferredContentTypeId` vs `-PreferredContentTypeName`), ce qui rend le comportement réel non conforme à la documentation interne.

### 2.2 Volumétrie du dépôt

- 471 fichiers, dont ~200 dans `Archive-Scripts/` (« FIX-XXX.md », « FINAL-FIX-IMPLEMENTED.md », « NULL-URL-FIX.md »…)
- ~90 CSV de logs d'exécution contenant de vrais noms de dossiers et de fichiers clients
- 266 fichiers contenant `contoso` et/ou le ClientId `00000000-0000-0000-0000-000000000000`
- Aucun `.git`, aucun `.gitignore`, aucune licence

---

## 3. Lacunes détaillées

### A. Moteur de transfert — l'écart n°1 avec ShareGate

**Constat.** [`Copy-SharePointFile`](SharePointMigration.psm1#L588) procède ainsi pour **chaque fichier** :

1. `Connect-SharePointSite` (source)
2. `Get-PnPFile -AsFile` vers `[IO.Path]::GetTempFileName()`
3. `Connect-SharePointSite` (destination)
4. `Get-PnPFile` pour tester l'existence
5. `Add-PnPFile -Values $sourceMetadata`
6. `Connect-SharePointSite` (destination, à nouveau) pour vérifier les métadonnées

Soit **3 reconnexions et 2 transferts complets du contenu** par fichier, plus un aller-retour disque.

**Conséquences directes :**
- ❌ **Historique de versions perdu** — seule la version courante est transférée
- ❌ **Created / Modified / Author / Editor perdus** : ces champs sont *explicitement retirés* ([SharePointMigration.psm1:564](SharePointMigration.psm1#L564))
  ```powershell
  $systemFields = @("Created","Modified","Author","Editor","File_x0020_Size",...)
  foreach ($key in $Metadata.Keys) { if ($key -notin $systemFields) { ... } }
  ```
  Tous les fichiers migrés portent donc la date du jour et l'identité du compte de migration. **C'est rédhibitoire pour un usage documentaire ou réglementaire.**
- ❌ Bande passante ×2, latence dominée par les allers-retours
- ❌ Aucune validation d'intégrité (pas de comparaison de taille ni de hash)

**Le standard 2026.** Le transfert doit s'exécuter **côté service**. Deux API le permettent, et il faut les distinguer :

| API | Utilisée par | Exposée dans PnP.PowerShell |
|---|---|---|
| Migration API à conteneurs Azure (`CreateMigrationJob`) | SPMT, ShareGate, AvePoint | ❌ non |
| Travaux de copie/déplacement serveur-side (`CreateCopyJobs`) | « Déplacer vers » / « Copier vers » de l'interface | ✅ **oui** |

> **Correction par rapport à une première formulation de cet audit :** `Copy-PnPFile` / `Copy-PnPFolder` reposent sur `CreateCopyJobs`, pas sur l'API de migration à conteneurs Azure. La conclusion opérationnelle est inchangée — c'est asynchrone, côté service, et cela préserve versions et authorship — mais le débit maximal atteignable reste inférieur à celui de SPMT. Pour un outil PowerShell, c'est le meilleur mécanisme disponible.

Ces cmdlets sont **déjà présentes dans PnP 3.1** :

```powershell
# Vérifié sur PnP.PowerShell 3.1.0 :
Copy-PnPFile   : SourceUrl, TargetUrl, Overwrite, Force, IgnoreVersionHistory, AllowSchemaMismatch, NoWait
Copy-PnPFolder : SourceUrl, LocalPath, TargetUrl, Overwrite, Force, IgnoreVersionHistory,
                 AllowSchemaMismatch, NoWait, Recurse, RemoveAfterCopy
```

La présence même du switch `-IgnoreVersionHistory` prouve que **l'historique est préservé par défaut**. `-LocalPath` permet en outre d'injecter une arborescence de partage de fichiers directement, et `-NoWait` rend le job asynchrone (on récupère un identifiant de job à suivre).

> **Action :** remplacer intégralement la boucle download/upload par `Copy-PnPFolder -Recurse` / `Copy-PnPFile` en mode `-NoWait`, avec suivi des jobs. Gain attendu : ×5 à ×20 en débit, et préservation native des versions et de l'authorship.

---

### B. Métadonnées et taxonomie

| Constat | Localisation | Problème |
|---|---|---|
| Liste de champs **devinée en dur** | [psm1:467-470](SharePointMigration.psm1#L467) | `@("Description","Category","Status","Priority","Tags","Department","Project","DocumentType","Version")` — toute colonne personnalisée hors de cette liste est **silencieusement perdue**. Il faut lire le schéma réel via `Get-PnPField`. |
| Taxonomie formatée à la main | [V2:478](SharePoint-CreateFolders-FromCSV-V2.ps1#L478) | `"-1;#$($term.Name)\|$($term.Id)"` — ne fonctionne que pour un champ `TaxonomyFieldType` mono-valeur. Casse sur `TaxonomyFieldTypeMulti`, sur les termes à labels multilingues et sur les chemins de termes ambigus. `Set-PnPTaxonomyFieldValue` existe pour cela. |
| Recherche d'élément en O(n) | [V2:458](SharePoint-CreateFolders-FromCSV-V2.ps1#L458) | `Get-PnPListItem -List $ListName \| Where-Object {...}` télécharge **toute la bibliothèque** côté client pour retrouver un seul Document Set. Sur 100 000 éléments : plusieurs minutes et une consommation mémoire massive, **par Document Set créé**. Correctif : requête CAML sur `FileLeafRef`/`FileDirRef` via `-Query`, ou `Get-PnPFolder -AsListItem`. |
| Temporisation arbitraire | [V2:455](SharePoint-CreateFolders-FromCSV-V2.ps1#L455) | `Start-Sleep -Seconds 2` après création du DocSet. Sur 10 000 lignes = 5,5 h de sommeil pur. Remplacer par une boucle de tentative avec backoff. |
| Aucun batching | tout le code | `New-PnPBatch` / `Invoke-PnPBatch` existent, et `Set-PnPListItem` / `Add-PnPListItem` acceptent `-Batch` (vérifié sur 3.1). Actuellement : **1 aller-retour REST par élément**. Le batching divise typiquement par 10 à 50 le nombre d'appels. |

---

### C. Authentification et sécurité

**C1 — Interactif uniquement, secrets en dur.**
```powershell
[string]$ClientId = "00000000-0000-0000-0000-000000000000",
[string]$TenantId = "contoso.onmicrosoft.com"
```
Présent dans les paramètres par défaut de plusieurs scripts et dans 266 fichiers au total. Cela : bloque toute exécution non surveillée, empêche la réutilisation par un tiers, et expose l'App Registration du client une fois le dépôt public.

**C2 — `-UseWebLogin` : paramètre inexistant.**
[`NotOKSharePoint-MigrationTool-Unified.ps1:~317`](NotOKSharePoint-MigrationTool-Unified.ps1#L310) utilise `Connect-PnPOnline -UseWebLogin` comme *fallback*. Vérification faite sur la machine :

```
UseWebLogin présent dans PnP 3.1 : False
```

Ce paramètre a été retiré avec PnP 2.x. Le `catch` de secours lèvera donc un `ParameterBindingException` au lieu de rattraper l'erreur — **le chemin de repli est mort**, ce qui transforme une panne d'authentification récupérable en échec sec.

**C3 — L'« option nucléaire » de reconnexion.**
```powershell
Disconnect-PnPOnline -ClearPersistedLogin
Remove-Module PnP.PowerShell -Force
Import-Module PnP.PowerShell -Force
Connect-PnPOnline -Url $SiteUrl -Interactive -ClientId $ClientId
```
Exécuté **à chaque changement de site** et même à chaque fichier via `Copy-SharePointFile`. Coût : rechargement complet du module (~2-4 s) + potentiellement une nouvelle invite MFA. Sur une migration multi-sites, cela peut représenter des heures d'attente et des dizaines d'invites.

**Le standard 2026 :** un objet connexion par site, conservé et passé explicitement.
```powershell
$src = Connect-PnPOnline -Url $srcUrl -ClientId $id -Interactive -ReturnConnection
$dst = Connect-PnPOnline -Url $dstUrl -ClientId $id -Interactive -ReturnConnection
Get-PnPListItem -List 'Documents' -Connection $src
Add-PnPListItem  -List 'Documents' -Connection $dst
```
`-Connection` est disponible sur **toutes** les cmdlets PnP 3.1. Aucune déconnexion/reconnexion n'est nécessaire.

**C4 — Modes d'authentification non exploités.** PnP 3.1 offre (jeux de paramètres vérifiés) : certificat (`-Thumbprint` / `-CertificatePath`), `-ManagedIdentity` (system & user-assigned), `-AzureADWorkloadIdentity`, `-DeviceLogin`, `-AccessToken`, `-EnvironmentVariable`, `-OSLogin`. Aucun n'est utilisé. Sans app-only par certificat, **pas de migration planifiée ni de CI**.

**C5 — Contrainte de plateforme non documentée.** PnP.PowerShell 3.1 exige `PowerShellVersion = 7.4.6` et `CompatiblePSEditions = Core`. Les scripts ne le vérifient nulle part : un lancement sous Windows PowerShell 5.1 échouera de manière obscure. Trois versions de PnP cohabitent sur le poste (1.12, 2.12, 3.1) sans `#Requires -Modules @{ModuleName='PnP.PowerShell'; ModuleVersion='3.1.0'}`.

---

### D. Performance et résistance au throttling

**D1 — Aucune gestion du throttling. Recherche exhaustive :**
```
Recherche de : 429 | Retry-After | TooManyRequests | throttl
Résultat : 0 occurrence sur l'ensemble du dépôt
```
SharePoint Online renvoie `429 Too Many Requests` ou `503` avec un en-tête `Retry-After` dès qu'un client est trop agressif. Sans traitement, la migration s'effondre en erreurs — et le tenant peut se retrouver throttlé plus durablement.

**Attendu :** backoff exponentiel + jitter, respect strict de `Retry-After`, lecture des en-têtes `RateLimit-Limit` / `RateLimit-Remaining` / `RateLimit-Reset`, et **décoration du User-Agent** (`ISV|<Société>|<Produit>/<Version>`) — Microsoft applique explicitement un throttling réduit au trafic correctement décoré.

**D2 — Parallélisme obsolète.** `Start-Job` crée un **processus PowerShell complet** par tâche (~60-100 Mo de RAM, rechargement du module PnP à chaque fois). Sous PS 7, `Start-ThreadJob` ou `ForEach-Object -Parallel -ThrottleLimit` sont un ordre de grandeur plus légers. La boucle d'ordonnancement fait par ailleurs `Start-Sleep -Seconds 2` entre chaque sondage, et le `MaxConcurrentJobs` par défaut est à **1 ou 2**.

**D3 — Statistiques reconstruites par grep sur les logs.**
```powershell
$logContent = Get-Content $MainLogPath
$totalFiles = ($fileOperations | Where-Object { $_ -like "*UPLOAD*" -and $_ -like "*SUCCESS*" }).Count
```
Le compteur final relit et analyse le fichier de log par correspondance de chaînes. Fragile (une chaîne de log modifiée fausse les chiffres), lent (O(n) sur un log de plusieurs centaines de Mo) et impossible à consommer par un outil tiers.

---

### E. Résilience et reprise

| Manque | Impact |
|---|---|
| Aucun **état persistant** (checkpoint) | Un échec à 80 % impose de tout relancer depuis zéro |
| « Skip si existe » basé sur l'**existence seule** | Un fichier tronqué ou partiellement uploadé est considéré comme migré |
| Aucune **validation d'intégrité** | Ni taille, ni hash, ni nombre de versions comparés |
| Aucun mode **incrémental / delta** | ShareGate propose « Copy only new and modified » — indispensable pour les migrations en plusieurs vagues avec bascule finale |
| Aucun **rollback** ni journal de transaction | Impossible d'annuler une vague |

`Invoke-FailedMigrationRecovery` existe dans l'outil unifié, mais reconstruit sa liste à partir des logs texte plutôt que d'un état structuré.

---

### F. Pré-vol et validation — totalement absent

ShareGate refuse de démarrer avant d'avoir vérifié. Rien de tout cela n'existe ici :

- Caractères interdits dans les noms (`" * : < > ? / \ |`), noms réservés, points en fin de nom
- **Longueur d'URL server-relative > 400 caractères** (cause d'échec n°1 des migrations de partages de fichiers profonds)
- Taille de fichier > 250 Go, fichiers de 0 octet
- Extensions bloquées par le tenant, fichiers `.pst` / exécutables
- Fichiers **extraits (checked out)** — ils ne peuvent pas être copiés proprement
- Éléments avec permissions uniques
- Seuil de 5 000 éléments par vue
- **Rapport d'inventaire pré-migration** : nombre d'éléments, volume total, chemin le plus long, plus gros fichier, nombre de versions

C'est la fonctionnalité la plus rentable à ajouter : elle transforme des échecs en cours de route en anomalies connues avant le lancement.

---

### G. Fidélité de la migration — matrice de parité

| Élément migré | ShareGate | SPMT | Outil actuel |
|---|:---:|:---:|:---:|
| Contenu des fichiers | ✅ | ✅ | ⚠️ via download/upload |
| **Historique des versions** | ✅ | ✅ | ❌ |
| **Created / Modified / Author / Editor** | ✅ | ✅ | ❌ *explicitement supprimés* |
| Colonnes personnalisées | ✅ | ✅ | ⚠️ liste devinée en dur |
| Métadonnées gérées (taxonomie) | ✅ | ✅ | ⚠️ mono-valeur seulement |
| Types de contenu / Document Sets | ✅ | ⚠️ | ✅ *point fort* |
| **Permissions & héritage rompu** | ✅ | ✅ | ❌ |
| **Mappage utilisateurs / groupes** | ✅ | ✅ | ❌ |
| Liens de partage | ✅ | ⚠️ | ❌ |
| Étiquettes de rétention / confidentialité | ✅ | ⚠️ | ❌ |
| Fichiers extraits (checked out) | ✅ | ✅ | ❌ |
| Vues, colonnes de site, paramètres de liste | ✅ | ⚠️ | ❌ |
| Pages modernes / composants WebPart | ✅ | ❌ | ❌ |
| Navigation, thème, structure du site | ✅ | ❌ | ❌ |
| **Migration incrémentale** | ✅ | ✅ | ❌ |
| **Pré-vol & rapport d'inventaire** | ✅ | ✅ | ❌ |
| **Reprise après échec** | ✅ | ✅ | ❌ |
| Rapport post-migration exploitable | ✅ | ✅ | ⚠️ CSV plat |
| Mode simulation (dry-run) | ✅ | ⚠️ | ❌ |

> Deux dépendances existent déjà pour combler une partie de l'écart sans tout réécrire :
> `Get-PnPSiteTemplate` / `Invoke-PnPSiteTemplate` (structure, colonnes, types de contenu, vues, navigation) et
> `Get-PnPListItemPermission` / `Set-PnPListItemPermission` / `Set-PnPFolderPermission` (permissions).

---

### H. Qualité logicielle

| Manque | Détail |
|---|---|
| **Aucun dépôt Git** | `git rev-parse` → *not a repository*. Aucun historique, aucune branche, aucun `.gitignore`. |
| **Aucun manifeste de module** (`.psd1`) | Pas de version, pas de dépendances déclarées, pas de `RequiredModules`, pas d'export contrôlé. Publication PSGallery impossible en l'état. |
| **Aucun test** | Pester 5.7.1 est pourtant installé sur le poste. |
| **Aucune analyse statique** | PSScriptAnalyzer absent du flux de travail. |
| **Aucune CI** | Pas de GitHub Actions. |
| **Verbes non approuvés** | `Apply-Metadata`, `Create-DocumentSet`, `Create-NormalFolder`, `Ensure-FolderPath`, `Normalize-TextForMatch`, `Parse-SharePointPath`, `Parse-Path`, `Report-PerformanceStatistics`, `Safe-UrlDecode` → avertissement à l'import du module et non-conformité aux conventions PowerShell. |
| **Collision de namespace** | `function Get-PnPTermByName` ([V2:265](SharePoint-CreateFolders-FromCSV-V2.ps1#L265)) usurpe le préfixe `PnP`. À proscrire absolument dans un module public. |
| **UI et logique entremêlées** | 108 `Write-Host` dans un seul script ; la configuration passe par 5 `Read-Host` successifs ([V2:58-156](SharePoint-CreateFolders-FromCSV-V2.ps1#L58)) → **exécution non surveillée impossible**. |
| **Aucun `[CmdletBinding()]`, `-WhatIf`, `-Confirm`** | 0 occurrence dans le code de production. Pour un outil qui écrit en masse dans SharePoint, l'absence de dry-run est un risque opérationnel majeur. |
| **`exit 1` en plein script** | [V2:898, 909, 925](SharePoint-CreateFolders-FromCSV-V2.ps1#L898) — termine la session hôte si le script est sourcé. Utiliser `throw` ou un objet de résultat. |
| **Préférences globales écrasées** | `$global:WarningPreference = 'SilentlyContinue'`, `$global:ProgressPreference`, `$global:VerbosePreference`… modifiés globalement et jamais restaurés : effets de bord sur la session de l'appelant. |
| **Encodage** | Emoji et caractères de dessin de boîte dans tous les affichages → illisibles hors console UTF-8. Les accents dans les noms de bibliothèques sont un problème connu, contourné par `Normalize-TextForMatch` — un symptôme, pas une solution. |

---

### I. Préparation à la publication publique

**Bloquants avant tout `git init` public :**

1. **Données client réelles.** `contoso.sharepoint.com`, noms de sites réels (`DEPT-Sales`, `DEPT-Production`, `PRJ-Demo`, `PartnerAccounts`), plan de classification complet, et ~90 CSV de logs contenant de vrais noms de dossiers et fichiers.
2. **ClientId de l'App Registration du client** en dur dans les paramètres par défaut.
3. `Archive-Scripts/` (~200 fichiers de type « FIX-*.md ») — bruit qui décrédibilise le dépôt.
4. Aucune licence (MIT ou Apache-2.0 recommandée), aucun `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, `CHANGELOG.md`.
5. Documentation en français uniquement, nom de produit incohérent (`SP-Site-Migrator`, `Unified Migration Tool`, `Folder Creator`…).
6. Aucun schéma documenté pour les CSV d'entrée, aucun dossier `examples/` anonymisé.

---

## 4. Architecture cible proposée

```
SPMigrator/                          # module PowerShell publiable
├── SPMigrator.psd1                  # manifeste, SemVer, RequiredModules
├── SPMigrator.psm1
├── Public/                          # cmdlets exportées (verbes approuvés)
│   ├── New-SPMigrationPlan.ps1      # lit YAML/JSON → objet de plan validé
│   ├── Test-SPMigrationPlan.ps1     # PRÉ-VOL : chemins, noms, tailles, permissions
│   ├── Invoke-SPMigration.ps1       # exécution, -WhatIf, -Resume, -Incremental
│   ├── Get-SPMigrationStatus.ps1    # suivi temps réel des jobs
│   ├── Get-SPMigrationReport.ps1    # rapport HTML + JSON
│   ├── New-SPSiteInventory.ps1      # assessment pré-migration
│   └── Resume-SPMigration.ps1
├── Private/
│   ├── Connection/                  # pool de connexions -ReturnConnection
│   ├── Transfer/                    # wrappers Copy-PnPFile / Copy-PnPFolder (Migration API)
│   ├── Resilience/                  # Invoke-WithRetry : 429/503, Retry-After, backoff+jitter
│   ├── State/                       # magasin d'état SQLite ou JSONL (checkpoint/reprise)
│   ├── Mapping/                      # mappage utilisateurs, types de contenu, colonnes
│   └── Validation/                  # règles de pré-vol
├── Tests/                           # Pester 5 : unitaires (PnP mocké) + intégration
├── docs/                            # PlatyPS → Markdown → GitHub Pages
├── examples/                        # plans YAML anonymisés
└── .github/workflows/ci.yml         # PSScriptAnalyzer + Pester + publication PSGallery
```

**Principes directeurs :**

1. **Migration API d'abord.** `Copy-PnPFolder -Recurse -NoWait` par défaut ; le mode download/upload devient un repli explicite (`-LegacyTransfer`) pour les cas non couverts.
2. **Objets de connexion, pas d'état global.** Un pool `@{ url = $connection }`, `-Connection` passé partout, zéro `Disconnect-PnPOnline` en cours de route.
3. **Résilience transversale.** Chaque appel réseau passe par un `Invoke-WithRetry` unique gérant 429/503/`Retry-After`, avec backoff exponentiel et jitter.
4. **État avant logs.** Un magasin d'état structuré (SQLite ou JSONL) est la source de vérité ; les logs sont dérivés, jamais l'inverse.
5. **Séparation UI / logique.** Les fonctions retournent des objets ; l'affichage se fait dans une couche unique. `Write-Verbose` / `Write-Progress` / `Write-Information`, plus jamais `Write-Host` dans la logique métier.
6. **Configuration déclarative.** Un fichier YAML/JSON validé par JSON Schema remplace les `Read-Host`. `-NonInteractive` par défaut en CI.
7. **`-WhatIf` obligatoire.** `[CmdletBinding(SupportsShouldProcess)]` sur toute cmdlet qui écrit.

**Exemple de plan cible :**

```yaml
version: 1
source:
  type: sharepoint            # ou fileshare
  url: https://contoso.sharepoint.com/sites/legacy
destination:
  url: https://contoso.sharepoint.com/sites/modern
auth:
  mode: certificate           # interactive | certificate | managedidentity | devicelogin
  clientId: ${SPM_CLIENT_ID}
  tenant:   ${SPM_TENANT}
  thumbprint: ${SPM_CERT_THUMBPRINT}
options:
  preserveVersions: true
  preservePermissions: true
  incremental: true
  throttle: { maxParallel: 8, maxRetries: 6, baseDelayMs: 1000 }
mappings:
  users:        ./mappings/users.csv
  contentTypes: ./mappings/contenttypes.csv
validation:
  maxUrlLength: 400
  blockedExtensions: [.pst, .exe]
  failOnCheckedOut: true
```

---

## 5. Feuille de route

### Phase 0 — Fondations (1 semaine) — *à faire en premier*
- [ ] `git init` + `.gitignore` (`Logs/`, `*.csv` de résultats, `Archive-*/`)
- [ ] **Scrubbing complet** : tenant, ClientId, noms de sites, logs clients → variables d'environnement + fichiers d'exemple anonymisés
- [ ] Suppression d'`Archive-Scripts/` et `Archive-ValidationScripts/` (l'historique Git les remplace)
- [ ] Manifeste `.psd1` + SemVer + `#Requires -Version 7.4` et `RequiredModules PnP.PowerShell 3.x`
- [ ] PSScriptAnalyzer + GitHub Actions (lint bloquant)

### Phase 1 — Socle technique (2-3 semaines)
- [ ] Un seul `Write-Log` structuré (JSONL) ; suppression des 3 doublons
- [ ] Pool de connexions `-ReturnConnection` / `-Connection` ; suppression de toute la logique « nucléaire »
- [ ] **`Invoke-WithRetry`** : 429/503, `Retry-After`, backoff exponentiel + jitter, User-Agent décoré
- [ ] Suppression du `Get-DocumentSetContentType` mort et de tous les helpers dupliqués
- [ ] Renommage aux verbes approuvés ; suppression du préfixe `PnP` usurpé
- [ ] Premiers tests Pester (parsing d'URL, validation de plan, logique de retry avec PnP mocké)

### Phase 2 — Nouveau moteur de transfert (3-4 semaines)
- [ ] `Copy-PnPFolder -Recurse -NoWait` + suivi de jobs asynchrones
- [ ] Repli `-LegacyTransfer` documenté
- [ ] Lecture du schéma réel des colonnes (`Get-PnPField`) au lieu de la liste devinée
- [ ] `Set-PnPTaxonomyFieldValue` pour la taxonomie mono et multi-valeurs
- [ ] Batching via `New-PnPBatch` / `Invoke-PnPBatch`
- [ ] Remplacement de `Get-PnPListItem | Where-Object` par des requêtes CAML ciblées

### Phase 3 — Pré-vol, état et reprise (2-3 semaines)
- [ ] `Test-SPMigrationPlan` : longueur d'URL, caractères interdits, tailles, checked-out, permissions uniques, seuil 5 000
- [ ] `New-SPSiteInventory` : rapport d'assessment (volume, profondeur, versions, plus gros fichiers)
- [ ] Magasin d'état (SQLite/JSONL) + `-Resume`
- [ ] Mode `-Incremental` (comparaison date de modification + taille + hash)
- [ ] `-WhatIf` sur toutes les opérations d'écriture

### Phase 4 — Parité fonctionnelle (4-6 semaines)
- [ ] Permissions et héritage rompu (`Get-/Set-PnPListItemPermission`, `Set-PnPFolderPermission`)
- [ ] Mappage utilisateurs/groupes piloté par CSV
- [ ] Structure de site via `Get-PnPSiteTemplate` / `Invoke-PnPSiteTemplate`
- [ ] Rapport HTML post-migration + export JSON exploitable
- [ ] Mode `-Delta` pour bascule finale

### Phase 5 — Ouverture communautaire (1-2 semaines)
- [ ] Licence MIT, `CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md`, `CHANGELOG.md`
- [ ] Documentation bilingue FR/EN générée par PlatyPS
- [ ] `examples/` avec plans YAML anonymisés
- [ ] Publication PSGallery automatisée via GitHub Actions
- [ ] Templates d'issues et de PR

---

## 6. Priorisation par rapport effort / impact

| Priorité | Action | Effort | Impact |
|:---:|---|:---:|:---:|
| 1 | Gestion du throttling (`Invoke-WithRetry`) | S | 🔴 Critique |
| 2 | Scrubbing des données client + `.gitignore` | S | 🔴 Bloquant publication |
| 3 | Pool de connexions `-Connection` | S | 🟠 Élevé |
| 4 | Migration API (`Copy-PnPFolder`) | M | 🔴 Critique |
| 5 | Suppression du filtre sur Created/Modified/Author | S | 🔴 Critique *(fidélité)* |
| 6 | Remplacement de `Get-PnPListItem \| Where-Object` | S | 🟠 Élevé |
| 7 | Pré-vol / validation | M | 🟠 Élevé |
| 8 | État persistant + reprise | M | 🟠 Élevé |
| 9 | Manifeste + tests + CI | M | 🟡 Moyen |
| 10 | Permissions & mappage utilisateurs | L | 🟡 Moyen |

Les points 1, 3, 5 et 6 sont des corrections **de quelques heures chacune** avec un impact disproportionné. Ce sont les premiers à traiter.

---

## 7. Ce qu'il faut conserver

L'audit ne recommande pas une réécriture totale. Sont solides et méritent d'être portés tels quels dans la nouvelle architecture :

- **La logique Document Sets / Content Types** (`Get-DocumentSetContentType` v2, détection par nom avec cache) — c'est un point où l'outil dépasse SPMT.
- **Le pilotage par CSV** et la souplesse du modèle `MetadataType` / `MetadataFieldName` / `MetadataValue`.
- **`Normalize-TextForMatch` / `Resolve-LibraryName`** — la résolution tolérante aux accents est une vraie réponse à un vrai problème francophone.
- **La rétrocompatibilité V1/V2 du CSV** — bon réflexe de conception.
- **La richesse du logging par opération** (`Write-FileLog` / `Write-FolderLog` avec statuts `ATTEMPTING`/`SUCCESS`/`FAILED`) — il ne manque que le format structuré.
- **Les scripts de diagnostic** (`Diagnostic-SharePointEnvironment`, `Explore-TermStore`, `List-AllTerms`) — excellente base pour la future commande `New-SPSiteInventory`.
