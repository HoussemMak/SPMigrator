# 📁 SharePoint Folder Creator V2 - Support Multi-Types de Métadonnées

## 🆕 Nouveautés de la Version 2

La **Version 2** étend le script original pour supporter **tous les types de champs SharePoint**, pas seulement les codes de classification.

### ✨ Fonctionnalités V2

- ✅ **Classification** (Managed Metadata / Taxonomie)
- ✅ **Date** (champs de date)
- ✅ **Text** (texte simple ou multi-ligne)
- ✅ **Number** (nombres décimaux)
- ✅ **Choice** (choix simple)
- ✅ **YesNo** (booléen Oui/Non)
- ✅ **None** (pas de métadonnée)
- ✅ **Rétrocompatibilité** avec l'ancien format CSV V1

---

## 📋 Nouveau Format CSV V2

### Colonnes

| Colonne | Requis | Description | Exemple |
|---------|--------|-------------|---------|
| **SiteURL** | ✅ Oui | URL complète du site | `https://contoso.sharepoint.com/sites/projet` |
| **LibraryName** | ✅ Oui | Nom de la bibliothèque | `Documents` |
| **FolderName** | ✅ Oui | Nom du dossier/Document Set | `MonProjet` |
| **FolderType** | ✅ Oui | `DOCSET` ou `DOSSIERNORMAL` | `DOCSET` |
| **ParentPath** | ❌ Non | Chemin parent | `Dossier1/SousDossier` |
| **MetadataType** | ❌ Non | Type de métadonnée (voir ci-dessous) | `Classification`, `Date`, `Text` |
| **MetadataFieldName** | ❌ Non | Nom interne du champ | `Date_x0020_Tenue_x0020_Evenement` |
| **MetadataValue** | ❌ Non | Valeur à appliquer | `2025-12-15` |

### Types de Métadonnées Supportés

| MetadataType | Description | Format de MetadataValue | Exemple |
|--------------|-------------|------------------------|---------|
| **Classification** | Managed Metadata (Taxonomie) | Nom exact du terme | `1110-Constitution et historique` |
| **Date** | Champ de date | `YYYY-MM-DD` | `2025-12-15` |
| **Text** | Texte simple ou multi-ligne | Texte libre | `Ceci est une description` |
| **Number** | Nombre décimal | Nombre | `150000` ou `99.5` |
| **Choice** | Liste de choix | Valeur du choix | `Haute`, `Moyenne`, `Basse` |
| **YesNo** | Booléen | `Yes`, `No`, `True`, `False`, `1`, `0` | `Yes` |
| **None** | Aucune métadonnée | (vide) | |

---

## 📝 Exemples d'Utilisation

### Exemple 1 : Document Set avec Code de Classification

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,ProjetAlpha,DOCSET,,Classification,Classification_x0020_Code,1110-Constitution et historique
```

**Résultat** : Document Set "ProjetAlpha" avec classification "1110-Constitution et historique"

---

### Exemple 2 : Document Set avec Date d'Événement

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Sport,Evenement-Ventes-2025,DOCSET,,Date,Date_x0020_Tenue_x0020_Evenement,2025-12-15
```

**Résultat** : Document Set "Evenement-Ventes-2025" avec date du 15 décembre 2025

---

### Exemple 3 : Document Set avec Texte

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,Campagne-Ete,DOCSET,,Text,Commentaires,Campagne marketing pour l'été 2025
```

**Résultat** : Document Set avec commentaire texte

---

### Exemple 4 : Document Set avec Budget (Nombre)

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,Budget-Q1,DOCSET,,Number,Montant_x0020_Budget,250000
```

**Résultat** : Document Set avec budget de 250,000$

---

### Exemple 5 : Document Set avec Priorité (Choice)

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,Projet-Urgent,DOCSET,,Choice,Priorite,Haute
```

**Résultat** : Document Set avec priorité "Haute"

---

### Exemple 6 : Document Set actif/inactif (YesNo)

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,Campagne-Active,DOCSET,,YesNo,Est_x0020_Actif,Yes
```

**Résultat** : Document Set avec checkbox "Est Actif" cochée

---

### Exemple 7 : Dossier normal sans métadonnée

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,ArchivesDocs,DOSSIERNORMAL,General,None,,
```

**Résultat** : Dossier normal sans métadonnée

---

### Exemple 8 : Document Set sans métadonnée

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,ProjetSimple,DOCSET,,None,,
```

**Résultat** : Document Set sans métadonnée

---

## 🔧 Comment Trouver le Nom Interne du Champ

Le **nom interne** est crucial. Voici comment le trouver :

### Méthode 1 : Script automatique (Recommandé)

```powershell
.\List-LibraryFields.ps1 -LibraryName "Sport"
```

Ce script affiche :
```
✓ Nom affiché:   Date Tenue Evenement
  Nom interne:   Date_x0020_Tenue_x0020_Evenement  ← Utilisez ceci
  Type:          DateTime
```

### Méthode 2 : Via SharePoint UI

1. Allez dans **Library Settings** → **Columns**
2. Cliquez sur le nom de la colonne
3. Regardez l'URL :
   ```
   ...?Field=Date_x0020_Tenue_x0020_Evenement&...
             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
             Nom interne du champ
   ```

### Méthode 3 : Via PnP PowerShell

```powershell
Connect-PnPOnline -Url "https://contoso.sharepoint.com/sites/yoursite" -Interactive
$fields = Get-PnPField -List "Sport"
$fields | Where-Object { $_.Title -like "*Date*" } | Select-Object Title, InternalName
```

### ⚠️ Règle d'encodage des espaces

SharePoint encode les espaces avec `_x0020_` :

| Nom affiché | Nom interne |
|-------------|-------------|
| Date Tenue Evenement | `Date_x0020_Tenue_x0020_Evenement` |
| Montant Budget | `Montant_x0020_Budget` |
| Est Actif | `Est_x0020_Actif` |
| Description | `Description` (pas d'espace) |

---

## 🎯 Utilisation du Script V2

### Exécution simple

```powershell
.\SharePoint-CreateFolders-FromCSV-V2.ps1
```

### Avec fichier CSV personnalisé

```powershell
.\SharePoint-CreateFolders-FromCSV-V2.ps1 -CsvPath ".\MesDossiers-V2.csv"
```

---

## 🔄 Rétrocompatibilité avec V1

Le script **détecte automatiquement** le format du CSV :

### Format V1 (ancien) - Toujours supporté

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ClassificationCode
https://...,Documents,MonDocSet,DOCSET,,1110-Constitution et historique
```

Le script le convertit automatiquement en :
- `MetadataType` = `Classification`
- `MetadataFieldName` = `Classification_x0020_Code` (par défaut)
- `MetadataValue` = valeur de `ClassificationCode`

### Format V2 (nouveau) - Flexible

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://...,Sport,Evenement,DOCSET,,Date,Date_x0020_Tenue_x0020_Evenement,2025-12-15
```

---

## 📊 Fichier CSV Complet avec Tous les Types

Voir le fichier `FolderCreation-Examples-V2.csv` pour un exemple complet avec tous les types supportés.

---

## ⚙️ Configuration Interactive

Lors de l'exécution, le script V2 vous demande :

1. **ClientId** : Confirmation ou modification
2. **TenantId** : Confirmation ou modification
3. **Content Type ID** : Pour les Document Sets
4. **Term Group** : Pour les métadonnées de type Classification
5. **Term Set** : Pour les métadonnées de type Classification

**Note** : Les paramètres Term Group et Term Set ne sont nécessaires que si vous utilisez `MetadataType=Classification`.

---

## 🎓 Bonnes Pratiques

### 1. Nommage des champs

✅ **BON** : Utilisez le nom interne exact
```csv
MetadataFieldName: Date_x0020_Tenue_x0020_Evenement
```

❌ **MAUVAIS** : N'utilisez pas le nom affiché
```csv
MetadataFieldName: Date Tenue Evenement
```

### 2. Format des dates

✅ **BON** : Format ISO (YYYY-MM-DD)
```csv
MetadataValue: 2025-12-15
```

❌ **MAUVAIS** : Formats localisés
```csv
MetadataValue: 15/12/2025  (peut causer des erreurs)
MetadataValue: 12-15-2025  (ambigu)
```

### 3. Valeurs booléennes

✅ **BON** : Valeurs explicites
```csv
MetadataValue: Yes, No, True, False, 1, 0
```

❌ **MAUVAIS** : Valeurs ambiguës
```csv
MetadataValue: Oui, Non, maybe
```

### 4. Nombres

✅ **BON** : Format numérique simple
```csv
MetadataValue: 150000
MetadataValue: 99.5
```

❌ **MAUVAIS** : Avec symboles ou espaces
```csv
MetadataValue: 150,000$
MetadataValue: 99 dollars
```

---

## 🔍 Validation avant Exécution

Utilisez toujours le script de validation (mis à jour pour V2) :

```powershell
.\Validate-ClassificationCodes-V2.ps1
```

Ce script vérifie :
- ✅ Existence des termes de classification
- ✅ Format des dates
- ✅ Format des nombres
- ✅ Existence des champs dans les bibliothèques

---

## 📊 Cas d'Usage Réels

### Cas 1 : Événements sportifs avec dates

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Sport,Marathon-Montreal-2025,DOCSET,,Date,Date_x0020_Evenement,2025-09-20
https://contoso.sharepoint.com/sites/PRJ-Demo,Sport,Tournoi-Hockey-2025,DOCSET,,Date,Date_x0020_Evenement,2025-11-15
```

### Cas 2 : Mix de métadonnées (Classification + Autres)

Pour un Document Set avec **plusieurs champs**, créez plusieurs lignes ou utilisez un type composite.

**Note** : Actuellement, le script V2 supporte **1 métadonnée par Document Set**. 

Pour plusieurs métadonnées, vous avez 2 options :

#### Option A : Créer d'abord, puis mettre à jour
```csv
# Ligne 1: Créer avec première métadonnée
https://...,Marketing,ProjetX,DOCSET,,Classification,Classification_x0020_Code,1110-Constitution
# Ligne 2: Mettre à jour la même (si déjà existe, skip création mais pourrait mettre à jour)
```

#### Option B : Utiliser PowerShell directement après création
Le script crée le Document Set, puis vous mettez à jour manuellement les autres champs.

---

## 🆚 Comparaison V1 vs V2

| Fonctionnalité | V1 | V2 |
|----------------|----|----|
| Dossiers normaux | ✅ | ✅ |
| Document Sets | ✅ | ✅ |
| Code de classification | ✅ | ✅ |
| Champs Date | ❌ | ✅ |
| Champs Texte | ❌ | ✅ |
| Champs Nombre | ❌ | ✅ |
| Champs Choice | ❌ | ✅ |
| Champs YesNo | ❌ | ✅ |
| Rétrocompatibilité | - | ✅ |

---

## 🚀 Migration de V1 vers V2

### Si vous avez un CSV V1

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ClassificationCode
https://...,Marketing,DocSet1,DOCSET,,1110-Constitution et historique
```

**Deux options** :

#### Option 1 : Utiliser tel quel (rétrocompatibilité)
```powershell
.\SharePoint-CreateFolders-FromCSV-V2.ps1 -CsvPath ".\MonCSV-V1.csv"
```
Le script V2 le reconnaît automatiquement et le traite correctement.

#### Option 2 : Convertir vers V2 (recommandé)
```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://...,Marketing,DocSet1,DOCSET,,Classification,Classification_x0020_Code,1110-Constitution et historique
```

---

## 🔧 Script de Conversion V1 → V2

Pour convertir automatiquement un CSV V1 vers V2 :

```powershell
# Script de conversion (créé automatiquement)
.\Convert-CSV-V1-to-V2.ps1 -InputCsv ".\MonCSV-V1.csv" -OutputCsv ".\MonCSV-V2.csv"
```

---

## ⚠️ Limitations Actuelles

1. **Une seule métadonnée par Document Set** dans le CSV
   - Pour plusieurs métadonnées, créez le Document Set puis mettez à jour manuellement
   
2. **Champs de taxonomie multi-valeurs** non supportés
   - Seulement les champs à valeur unique
   
3. **Champs Person/Group** non supportés dans cette version
   - À venir dans une future version

---

## 📞 Support

Pour toute question sur les nouveaux types de métadonnées :

1. Consultez `README-V2-MultiMetadata.md` (ce fichier)
2. Exécutez `.\List-LibraryFields.ps1` pour voir les champs disponibles
3. Testez avec `FolderCreation-Examples-V2.csv`

---

**Version** : 2.0  
**Date** : 30 octobre 2025  
**Compatibilité** : Rétrocompatible avec V1  
**Statut** : ✅ Prêt pour production

