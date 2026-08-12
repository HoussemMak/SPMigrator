# 📁 SharePoint Folder & Document Set Creator - Guide d'utilisation

## 📋 Description

Ce script PowerShell permet de créer automatiquement des **dossiers normaux** et des **Document Sets** dans SharePoint Online à partir d'un fichier CSV. Il supporte :

- ✅ Création de dossiers normaux (DOSSIERNORMAL)
- ✅ Création de Document Sets (DOCSET) avec code de classification
- ✅ Création de structures imbriquées (sous-dossiers)
- ✅ Gestion automatique des dossiers parents
- ✅ Détection et ignoration des éléments déjà existants
- ✅ Logs détaillés et rapport CSV des résultats

---

## 🚀 Prérequis

1. **Module PnP.PowerShell** installé
   ```powershell
   Install-Module -Name PnP.PowerShell -Scope CurrentUser
   ```

2. **Permissions SharePoint** nécessaires :
   - Accès au site SharePoint cible
   - Permissions de création de dossiers et Document Sets
   - Accès au magasin de termes (si utilisation de codes de classification)

3. **ClientId** configuré pour l'authentification interactive

---

## 📄 Format du fichier CSV

Le fichier CSV doit contenir les colonnes suivantes :

| Colonne | Requis | Description | Exemple |
|---------|--------|-------------|---------|
| **SiteURL** | ✅ Oui | URL complète du site SharePoint | `https://contoso.sharepoint.com/sites/Demo` |
| **LibraryName** | ✅ Oui | Nom de la bibliothèque de documents | `Documents` ou `Bibiotheque` |
| **FolderName** | ✅ Oui | Nom du dossier ou Document Set à créer | `MonDossier` |
| **FolderType** | ✅ Oui | Type : `DOSSIERNORMAL` ou `DOCSET` | `DOCSET` |
| **ParentPath** | ❌ Non | Chemin du dossier parent (relatif) | `Dossier1/SousDossier2` |
| **ClassificationCode** | ❌ Non | Code de classification (uniquement pour DOCSET) | `01.01.001` |

### ⚠️ Notes importantes :

- Le fichier doit être encodé en **UTF-8**
- Les valeurs vides sont acceptées pour les colonnes optionnelles
- Pour `ParentPath` : utilisez `/` comme séparateur, pas de `/` au début
- Le `ClassificationCode` doit correspondre à un terme existant dans le magasin de termes

---

## 📝 Exemple de fichier CSV

Créez un fichier `FolderCreation.csv` :

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ClassificationCode
https://contoso.sharepoint.com/sites/Demo,Documents,MonPremierDossier,DOSSIERNORMAL,,
https://contoso.sharepoint.com/sites/Demo,Documents,MonDocumentSet,DOCSET,,01.01.001
https://contoso.sharepoint.com/sites/Demo,Documents,SousDossier1,DOSSIERNORMAL,MonPremierDossier,
https://contoso.sharepoint.com/sites/Demo,Documents,DocSetImbriqué,DOCSET,MonPremierDossier,01.02.003
https://contoso.sharepoint.com/sites/Demo,Documents,DossierNiveau2,DOSSIERNORMAL,MonPremierDossier/SousDossier1,
```

### Résultat de cet exemple :

```
Documents/
├── MonPremierDossier/           (Dossier normal)
│   ├── SousDossier1/            (Dossier normal)
│   │   └── DossierNiveau2/      (Dossier normal)
│   └── DocSetImbriqué/          (Document Set avec classification 01.02.003)
└── MonDocumentSet/              (Document Set avec classification 01.01.001)
```

---

## 🎯 Utilisation du script

### Méthode 1 : Exécution simple (avec fichier CSV par défaut)

```powershell
.\SharePoint-CreateFolders-FromCSV.ps1
```

Cela utilisera le fichier `FolderCreation.csv` dans le même répertoire.

### Méthode 2 : Spécifier un fichier CSV personnalisé

```powershell
.\SharePoint-CreateFolders-FromCSV.ps1 -CsvPath "C:\temp\MesDossiers.csv"
```

### Méthode 3 : Avec paramètres personnalisés

```powershell
.\SharePoint-CreateFolders-FromCSV.ps1 `
    -CsvPath "C:\temp\MesDossiers.csv" `
    -ClientId "votre-client-id" `
    -TenantId "contoso.onmicrosoft.com"
```

---

## 📊 Sorties du script

### 1. Affichage console

Le script affiche en temps réel :
- ✅ Succès en **vert**
- ⚠️ Avertissements en **jaune**
- ❌ Erreurs en **rouge**

### 2. Fichier de log

Fichier : `Logs\FolderCreation_YYYYMMDD_HHMMSS.log`

Contenu : Trace détaillée de toutes les opérations

Exemple :
```
[2025-10-29 14:30:15] [INFO] Démarrage du script de création de dossiers
[2025-10-29 14:30:16] [SUCCESS] Fichier CSV chargé: 5 lignes trouvées
[2025-10-29 14:30:20] [SUCCESS] Dossier créé avec succès: Documents/MonPremierDossier
[2025-10-29 14:30:25] [SUCCESS] Document Set créé: MonDocumentSet
[2025-10-29 14:30:25] [SUCCESS] Code de classification appliqué avec succès
```

### 3. Fichier de résultats CSV

Fichier : `Logs\FolderCreation_Results_YYYYMMDD_HHMMSS.csv`

Contenu : Résumé de chaque ligne traitée

Colonnes :
- `LineNumber` : Numéro de ligne du CSV source
- `SiteURL` : URL du site
- `LibraryName` : Nom de la bibliothèque
- `FolderName` : Nom du dossier/Document Set
- `FolderType` : Type (DOCSET ou DOSSIERNORMAL)
- `Status` : `Success`, `AlreadyExists`, `Error`, ou `Skipped`
- `Message` : Détails du résultat
- `Path` : Chemin complet créé

---

## 🔧 Configuration avancée

### Modifier le type de contenu Document Set

Par défaut, le script utilise le Content Type ID :
```
0x0120D520<EXEMPLE-CONTENT-TYPE-ID>
```

Pour utiliser un autre type de contenu, modifiez la variable `$ContentTypeId` dans la fonction `Create-DocumentSet`.

### Modifier le magasin de termes

Par défaut :
- **Groupe de termes** : `GID-Global`
- **Jeu de termes** : `Plan Classification`

Pour modifier, ajustez les paramètres de la fonction `Get-PnPTermByName`.

### Modifier le champ de classification

Par défaut, le script utilise le champ :
```
Code_x0020_Classification
```

Si votre champ a un nom différent, modifiez-le dans la fonction `Create-DocumentSet` :
```powershell
Set-PnPListItem -List $LibraryName -Identity $listItem.Id -Values @{"VotreChamp" = $taxonomyValue}
```

**Note** : `x0020` représente un espace dans les noms de champs SharePoint.

---

## ❓ Dépannage

### Problème : "Terme non trouvé"

**Cause** : Le code de classification n'existe pas dans le magasin de termes.

**Solution** :
1. Vérifiez que le terme existe dans SharePoint
2. Vérifiez l'orthographe exacte du code
3. Vérifiez le groupe et le jeu de termes

### Problème : "Erreur de connexion"

**Cause** : Problème d'authentification ou d'URL.

**Solution** :
1. Vérifiez que l'URL du site est correcte
2. Vérifiez que vous avez les permissions nécessaires
3. Vérifiez que le ClientId est correct

### Problème : "Content Type non trouvé"

**Cause** : Le type de contenu Document Set n'est pas activé sur la bibliothèque.

**Solution** :
1. Allez dans les paramètres de la bibliothèque
2. Activez les types de contenu
3. Ajoutez le type "Document Set"

### Problème : "Dossier parent non trouvé"

**Cause** : Le chemin `ParentPath` est incorrect ou le dossier n'existe pas.

**Solution** :
1. Vérifiez l'ordre des lignes dans le CSV (créez les parents avant les enfants)
2. Vérifiez la syntaxe du chemin (utilisez `/` comme séparateur)
3. Le script crée automatiquement les parents manquants

---

## 🎓 Bonnes pratiques

### 1. Ordre des lignes dans le CSV

Créez les dossiers parents **avant** les sous-dossiers :

✅ **Bon ordre** :
```csv
Documents,Projet,DOSSIERNORMAL,,
Documents,SousProjet,DOSSIERNORMAL,Projet,
```

❌ **Mauvais ordre** :
```csv
Documents,SousProjet,DOSSIERNORMAL,Projet,
Documents,Projet,DOSSIERNORMAL,,
```

### 2. Nommage des dossiers

- Évitez les caractères spéciaux : `/ \ : * ? " < > |`
- Préférez les noms courts et descriptifs
- Utilisez PascalCase ou snake_case pour la lisibilité

### 3. Codes de classification

- Vérifiez que tous les codes existent avant d'exécuter le script
- Utilisez un format cohérent (ex: `XX.XX.XXX`)
- Documentez la correspondance code → signification

### 4. Tests

Avant un traitement massif :
1. Testez avec un petit fichier CSV (5-10 lignes)
2. Vérifiez les résultats dans SharePoint
3. Consultez les logs pour détecter les problèmes
4. Une fois validé, lancez le traitement complet

---

## 📚 Références

- [PnP PowerShell Documentation](https://pnp.github.io/powershell/)
- [SharePoint Document Sets](https://learn.microsoft.com/en-us/sharepoint/document-sets-overview)
- [Managed Metadata (Taxonomie)](https://learn.microsoft.com/en-us/sharepoint/managed-metadata)

---

## 🆘 Support

En cas de problème :
1. Consultez le fichier de log détaillé
2. Vérifiez les permissions SharePoint
3. Testez la connexion manuellement avec `Connect-PnPOnline`
4. Vérifiez que le module PnP PowerShell est à jour

---

## 📝 Notes de version

**Version 1.0** (2025-10-29)
- Création initiale du script
- Support des dossiers normaux et Document Sets
- Gestion des codes de classification
- Support des structures imbriquées
- Logs détaillés et rapport CSV

---

**Auteur** : Script généré  
**Date** : 29 octobre 2025  
**Licence** : MIT

