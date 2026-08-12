# Scripts historiques

Ces scripts constituent les générations précédentes de l'outil. Ils sont **conservés parce
qu'ils fonctionnent** et que des équipes s'en servent encore, mais ils ne sont plus la voie
recommandée et ne sont pas soumis aux mêmes exigences de qualité que le reste du dépôt.

| Script | Rôle | Remplacé par |
|---|---|---|
| `NotOKSharePoint-MigrationTool-Unified.ps1` | Outil « tout-en-un » : migration, vérification, reprise | `Invoke-SPMigration` |
| `SharePointMigration-FINAL.ps1` + `SharePointMigration.psm1` | Migration site-à-site par jobs parallèles | `Invoke-SPMigration` |
| `SharePoint-FolderStructureReplicator.ps1` + `SharePointFolderStructure.psm1` | Réplication d'arborescence sans fichiers | `Invoke-SPMigration` (une arborescence est une unité de copie) |
| `SharePoint-CreateFolders-FromCSV.ps1` | Version 1 du créateur de dossiers | `SharePoint-CreateFolders-FromCSV-V2.ps1` (racine) |
| `run_migrations_*.ps1`, `create_individual_csvs.ps1` | Orchestration par lots | `Invoke-SPMigration` avec `tasks` dans le plan |
| `Verify-SourceFolders.ps1` | Vérification de dossiers source | `Test-SPMigrationPlan -Online` |

## Limites connues de ces scripts

Elles sont documentées ici pour éviter de les redécouvrir :

- **Le transfert passe par le disque local** (download puis upload). L'historique des versions
  n'est pas transféré. Les dates et auteurs le sont désormais (correctif appliqué), mais
  seulement si le compte de migration en a le droit.
- **Aucune gestion du throttling.** Sur un volume important, HTTP 429 fait échouer la migration.
- **Aucun état persistant.** Un échec impose de tout relancer.
- **`Start-Job` crée un processus complet par tâche**, avec rechargement du module PnP à chaque
  fois. `Start-ThreadJob` serait un ordre de grandeur plus léger.
- Les compteurs de fin d'exécution sont reconstruits par recherche de sous-chaînes dans le
  fichier journal : ils deviennent faux dès qu'un libellé change.

## Correctifs appliqués avant archivage

Ces scripts ont tout de même été corrigés, car ils sont encore utilisés :

- `Created` / `Modified` / `Author` / `Editor` ne sont plus supprimés avant écriture.
- Les métadonnées sont lues depuis le schéma réel de la bibliothèque et non depuis une liste
  de noms de colonnes devinée en dur.
- `Connect-PnPOnline -UseWebLogin` (paramètre retiré de PnP 2.x) remplacé par `-DeviceLogin`.
- `PNPPOWERSHELL_TELEMETRY_DISABLED` remplacé par `PNP_DISABLETELEMETRY`.
- Une référence de variable invalide (`$Var:` interprété comme un espace de noms) corrigée dans
  `SharePointMigration-FINAL.ps1` : le fichier ne compilait pas.

## Analyse statique

Le dossier `legacy/` est exclu de la vérification de style de la CI, mais doit rester exempt
d'erreurs de niveau `Error` :

```powershell
Invoke-ScriptAnalyzer -Path ./legacy -Recurse -Severity Error
```
