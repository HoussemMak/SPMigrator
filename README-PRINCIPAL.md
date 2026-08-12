# 📁 SharePoint Folder Creator - Guide Principal

## 🎯 Scripts Principaux (À Utiliser)

### 1️⃣ **SharePoint-CreateFolders-FromCSV.ps1** ⭐ PRINCIPAL
**Script principal** pour créer des dossiers et Document Sets depuis un CSV.

```powershell
.\SharePoint-CreateFolders-FromCSV.ps1
```

**Configuration Contoso** :
- ClientId : `00000000-0000-0000-0000-000000000000`
- TenantId : `contoso.onmicrosoft.com`
- Content Type ID : `0x0120D520<EXEMPLE-CONTENT-TYPE-ID>`
- **Term Group** : `Contoso Classification`
- **Term Set** : `Plan de classification`
- **Classification Field** : `Classification_x0020_Code`

---

### 2️⃣ **Validate-ClassificationCodes.ps1** 
Valide les codes de classification dans votre CSV **avant** d'exécuter le script principal.

```powershell
# Validation simple
.\Validate-ClassificationCodes.ps1

# Avec correction automatique
.\Validate-ClassificationCodes.ps1 -AutoFix
```

**Quand l'utiliser** : Avant chaque exécution du script principal pour éviter les erreurs.

---

### 3️⃣ **Diagnostic-SharePointEnvironment.ps1**
Diagnostic automatique de l'environnement SharePoint (nouveau projet).

```powershell
.\Diagnostic-SharePointEnvironment.ps1
```

**Quand l'utiliser** : 
- Premier déploiement dans un nouvel environnement
- Changement de tenant
- Vérification des permissions

---

### 4️⃣ **Explore-TermStore.ps1**
Navigation interactive dans le Term Store.

```powershell
.\Explore-TermStore.ps1 -SiteUrl "https://contoso.sharepoint.com/sites/yoursite"
```

**Quand l'utiliser** : 
- Trouver le bon Term Group et Term Set
- Explorer les termes disponibles
- Nouvel environnement inconnu

---

### 5️⃣ **List-AllTerms.ps1**
Liste tous les termes d'un Term Set spécifique.

```powershell
.\List-AllTerms.ps1 `
    -SiteUrl "https://contoso.sharepoint.com/sites/PRJ-Demo" `
    -TermGroupName "Contoso Classification" `
    -TermSetName "Plan de classification" `
    -ExportToCsv
```

**Quand l'utiliser** : 
- Obtenir la liste complète des codes de classification valides
- Créer une référence pour remplir vos CSV

---

## 📄 Fichiers CSV

### **FolderCreation.csv** (Principal)
Fichier de configuration pour créer vos dossiers/Document Sets.

**Format** :
```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ClassificationCode
https://contoso.sharepoint.com/sites/PRJ-Demo,tralala,MonDocSet,DOCSET,General,1110-Constitution et historique
```

**Colonnes** :
- `SiteURL` : URL complète du site SharePoint
- `LibraryName` : Nom de la bibliothèque
- `FolderName` : Nom du dossier/Document Set
- `FolderType` : `DOCSET` ou `DOSSIERNORMAL`
- `ParentPath` : Chemin parent (optionnel)
- `ClassificationCode` : Code de classification (optionnel, pour DOCSET)

⚠️ **IMPORTANT** : Utilisez les noms EXACTS des termes (sensible à la casse) !

Exemple : `1110-Constitution et historique` (sans espaces autour du tiret)

---

## 🗂️ Structure du Projet

```
📁 SP-Site-MigratorV1 - New/
│
├── 📜 SharePoint-CreateFolders-FromCSV.ps1  ⭐ Script principal
├── 📜 Validate-ClassificationCodes.ps1      ✓ Validation avant exécution
├── 📜 Diagnostic-SharePointEnvironment.ps1  🔍 Diagnostic environnement
├── 📜 Explore-TermStore.ps1                 🗂️ Explorer Term Store
├── 📜 List-AllTerms.ps1                     📋 Lister les termes
│
├── 📄 FolderCreation.csv                    ⭐ CSV principal
├── 📄 FolderStructure-Sample.csv            📝 Exemple
│
├── 📚 README-FolderCreation.md              📖 Documentation complète
├── 📚 README-PRINCIPAL.md                   📖 Ce fichier
├── 📚 QUICK-START-FolderCreation.md         🚀 Démarrage rapide
├── 📚 GUIDE-CONFIGURATION-ENVIRONNEMENT.md  🔧 Guide config
│
├── 📁 Logs/                                 📊 Logs d'exécution
├── 📁 Archive-Scripts/                      🗄️ Scripts anciens (Archive)
└── 📁 Archive-ValidationScripts/            🗄️ Scripts de test (Archive)
```

---

## 🚀 Processus Recommandé

### Pour une première utilisation :

1. **Diagnostic** (optionnel mais recommandé) :
   ```powershell
   .\Diagnostic-SharePointEnvironment.ps1
   ```

2. **Lister les termes disponibles** :
   ```powershell
   .\List-AllTerms.ps1 -TermGroupName "Contoso Classification" -TermSetName "Plan de classification" -ExportToCsv
   ```

3. **Préparer votre CSV** avec les noms exacts des termes

4. **Valider le CSV** :
   ```powershell
   .\Validate-ClassificationCodes.ps1
   ```

5. **Exécuter la création** :
   ```powershell
   .\SharePoint-CreateFolders-FromCSV.ps1
   ```

### Pour une utilisation courante :

1. **Mettre à jour** `FolderCreation.csv`

2. **Valider** (recommandé) :
   ```powershell
   .\Validate-ClassificationCodes.ps1
   ```

3. **Exécuter** :
   ```powershell
   .\SharePoint-CreateFolders-FromCSV.ps1
   ```

---

## ⚠️ Points d'Attention

### Noms des termes
- **Sensible à la casse** : `1110-Constitution` ≠ `1110-constitution`
- **Espaces importants** : `1110-Constitution` ≠ `1110 - Constitution`
- **Copier-coller** recommandé depuis la sortie de `List-AllTerms.ps1`

### Nom du champ de classification
- Utiliser le **nom interne** : `Classification_x0020_Code`
- Pas le nom affiché : ~~`Code de classification`~~
- Vérifier avec `List-LibraryFields.ps1` (dans Archive) si besoin

### Configuration par environnement
Chaque environnement peut avoir :
- Différents Term Groups
- Différents Term Sets
- Différents noms de champs
- Différents Content Type IDs

⚠️ **Toujours vérifier** la configuration avant de migrer vers un nouvel environnement !

---

## 📊 Logs et Résultats

Après chaque exécution, consultez :

- **Log détaillé** : `Logs\FolderCreation_YYYYMMDD_HHMMSS.log`
- **Résultats CSV** : `Logs\FolderCreation_Results_YYYYMMDD_HHMMSS.csv`

Les logs contiennent :
- ✅ Créations réussies
- ⚠️ Éléments déjà existants
- ❌ Erreurs avec détails

---

## 🗄️ Dossiers d'Archive

### `Archive-Scripts/`
Scripts de l'ancien système ou versions obsolètes. **Ne pas utiliser**.

### `Archive-ValidationScripts/`
Scripts de test et validation utilisés pendant le développement :
- Scripts de diagnostic temporaires
- Fichiers CSV de test
- Fichiers de configuration temporaires

**Ne pas utiliser** sauf pour référence ou debugging avancé.

---

## 🆘 Dépannage Rapide

| Problème | Solution |
|----------|----------|
| "Terme non trouvé" | Vérifiez le nom exact avec `List-AllTerms.ps1` |
| "Field not present" | Vérifiez le nom interne du champ |
| "Term Set not found" | Vérifiez Term Group et Term Set avec `Explore-TermStore.ps1` |
| "Permission denied" | Vérifiez vos permissions SharePoint |
| "Content Type not found" | Vérifiez le Content Type ID |

---

## 📞 Support

Pour plus de détails, consultez :
- **README-FolderCreation.md** : Documentation complète du script principal
- **QUICK-START-FolderCreation.md** : Guide de démarrage rapide
- **GUIDE-CONFIGURATION-ENVIRONNEMENT.md** : Comment trouver chaque paramètre

---

**Version** : 1.0 (Finale)  
**Date** : 30 octobre 2025  
**Statut** : ✅ Testé et fonctionnel pour Contoso

