# Politique de sécurité

## Signaler une vulnérabilité

**N'ouvrez pas d'issue publique** pour une vulnérabilité de sécurité.

Utilisez l'onglet *Security → Report a vulnerability* du dépôt GitHub, ou contactez les
mainteneurs en privé. Une première réponse est visée sous 7 jours.

## Périmètre

SPMigrator manipule des identifiants Entra ID et déplace des données d'entreprise. Sont
particulièrement concernés :

- fuite d'identifiant, de jeton ou d'empreinte de certificat dans les journaux ou les rapports
- injection CAML via un nom de fichier ou de dossier contrôlé par un tiers
- traversée de chemin lors de la construction d'une URL de destination
- élévation de privilège via un plan de migration malveillant

## Barrière de confidentialité du dépôt

Le projet est issu de scripts internes ayant manipulé des données clients réelles. Trois
contrôles superposés empêchent leur publication :

| Niveau | Mécanisme | Portée |
|---|---|---|
| Local, avant commit | crochet `pre-commit` (`tools/Install-GitHooks.ps1`) | contenu indexé |
| Local, à la demande | `tools/Test-Confidentiality.ps1` | contenu suivi, ou `-IncludeUntracked` |
| Intégration continue | job `confidentialite` | contenu suivi **et historique complet** |

Le contrôle recherche huit classes de données : tenant SharePoint/onmicrosoft réel, ClientId
non nul, empreinte de certificat, secret en clair, Content Type ID propre à une bibliothèque,
chemin UNC interne, chemin utilisateur local, restriction de licence contradictoire.

**Installez le crochet dès le clone :**

```powershell
./tools/Install-GitHooks.ps1
```

Le contrôle est volontairement large et sa liste d'exceptions étroite. Un faux positif coûte
trente secondes de vérification ; un faux négatif publie les données d'un client.

> Un commit ne se corrige pas. Si une donnée sensible atteint l'historique, il faut le
> réécrire — et considérer la donnée comme compromise si le dépôt a déjà été poussé.

## Bonnes pratiques d'utilisation

**Ne mettez jamais de secret dans un plan.** Utilisez la substitution `${VARIABLE}` :

```json
{ "auth": { "clientId": "${SPM_CLIENT_ID}", "thumbprint": "${SPM_CERT_THUMBPRINT}" } }
```

**Appliquez le moindre privilège.** L'application Entra ID n'a besoin que de
`Sites.Selected` assortie d'une autorisation explicite sur les sites concernés — pas de
`Sites.FullControl.All` sur tout le tenant :

```powershell
Grant-PnPEntraIDAppSitePermission -AppId <clientId> -Site <url> -Permissions Write
```

**Les journaux contiennent des chemins réels.** Les fichiers `Logs/*.ndjson` recensent noms de
dossiers et de fichiers de production. Ils sont exclus par `.gitignore` : ne les forcez pas dans
un commit.

**Vérifiez avant d'écrire.** `Invoke-SPMigration -WhatIf` n'effectue aucune écriture ; utilisez-le
systématiquement sur un nouveau plan.

## Ce que l'outil ne fait pas

- Il ne chiffre pas les journaux ni les fichiers d'état.
- Il ne masque pas les chemins dans les rapports HTML.
- Il ne valide pas la légitimité d'une destination : un plan pointant vers un site erroné y écrira.

Traitez les journaux, les états et les rapports avec le même niveau de confidentialité que les
données migrées.
