# 📋 Nouvelle Colonne ContentTypeName - Guide d'Utilisation

## 🆕 Nouvelle Colonne dans CSV V2.2

Une nouvelle colonne **`ContentTypeName`** a été ajoutée pour vous donner un **contrôle précis** sur quel Document Set utiliser.

---

## 📄 Format CSV Complet V2.2

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ContentTypeName,MetadataType,MetadataFieldName,MetadataValue
```

### Colonnes

| Colonne | Requis | Description | Exemple |
|---------|--------|-------------|---------|
| SiteURL | ✅ | URL du site | `https://...` |
| LibraryName | ✅ | Nom de la bibliothèque | `Sport` |
| FolderName | ✅ | Nom du dossier/Document Set | `Event-2025` |
| FolderType | ✅ | `DOCSET` ou `DOSSIERNORMAL` | `DOCSET` |
| ParentPath | ❌ | Chemin parent | `General` |
| **ContentTypeName** | ❌ **NOUVEAU** | Nom du Document Set à utiliser | `Evenement Ventes (Année)` |
| MetadataType | ❌ | Type de métadonnée | `Date`, `Classification` |
| MetadataFieldName | ❌ | Nom interne du champ | `Date_Tenue_Evenement` |
| MetadataValue | ❌ | Valeur à appliquer | `2025-12-15` |

---

## 🎯 Pourquoi Cette Colonne ?

### Problème

Certaines bibliothèques ont **plusieurs** Content Types Document Set activés :

```
Sport/
  ├─ Document Set (standard)
  ├─ Evenement Ventes (Année) ⭐
  └─ Dossier Projet ⭐
```

**Question** : Lequel utiliser ?

### Solution

Spécifiez le nom exact dans la colonne **`ContentTypeName`** :

```csv
...,Sport,Event1,DOCSET,,Evenement Ventes (Année),Date,...,2025-12-15
...,Sport,Event2,DOCSET,,Dossier Projet,Date,...,2025-12-16
```

---

## 📋 Comment Trouver les Content Types Disponibles ?

### Script Automatique

```powershell
.\List-ContentTypes.ps1 -LibraryName "Sport"
```

**Résultat** :
```
╔══════════════════════════════════════════════════════════════╗
║   Document Sets trouvés: 2 type(s)                           ║
╚══════════════════════════════════════════════════════════════╝

[1] Evenement Ventes (Année)
    ID: 0x0120D520<EXEMPLE>...
    Type: Document Set personnalisé ⭐

[2] Dossier Projet
    ID: 0x0120D52000B16FE...
    Type: Document Set personnalisé ⭐

💡 UTILISATION DANS LE CSV V2:

Colonne 'ContentTypeName' (optionnelle):
  ✅ ContentTypeName: Evenement Ventes (Année)
  ✅ ContentTypeName: Dossier Projet
```

---

## ✅ Exemples d'Utilisation

### Exemple 1 : Spécifier le Content Type

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ContentTypeName,MetadataType,MetadataFieldName,MetadataValue
https://...,Sport,Event-Ventes,DOCSET,,Evenement Ventes (Année),Date,Date_Tenue_Evenement,2025-12-15
https://...,Sport,Event-General,DOCSET,,Dossier Projet,Date,Date_Tenue_Evenement,2025-12-20
```

**Résultat** :
- Event-Ventes → Créé avec "Evenement Ventes (Année)" ✅
- Event-General → Créé avec "Dossier Projet" ✅

---

### Exemple 2 : Laisser Vide (Détection Automatique)

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ContentTypeName,MetadataType,MetadataFieldName,MetadataValue
https://...,Sport,Event-Auto,DOCSET,,,Date,Date_Tenue_Evenement,2025-12-15
```

**Résultat** :
- Event-Auto → Le script choisit automatiquement le Content Type personnalisé (préférence au standard)

---

### Exemple 3 : Mix dans le Même CSV

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ContentTypeName,MetadataType,MetadataFieldName,MetadataValue
https://...,Sport,Event1,DOCSET,,Evenement Ventes (Année),Date,Date_Tenue_Evenement,2025-12-15
https://...,Sport,Event2,DOCSET,,Dossier Projet,Date,Date_Tenue_Evenement,2025-12-20
https://...,Marketing,Projet1,DOCSET,,,Classification,Classification_x0020_Code,2000 Promotion
```

**Résultat** :
- Event1 → "Evenement Ventes (Année)" (spécifié) ✅
- Event2 → "Dossier Projet" (spécifié) ✅
- Projet1 → Détection automatique pour Marketing ✅

---

## 🔧 Algorithme de Sélection

Le script utilise cet ordre de priorité :

```
1. ContentTypeName spécifié dans le CSV ?
   └─ OUI → Utiliser ce Content Type (si trouvé)
   └─ NON → Aller à l'étape 2

2. Content Type en cache pour cette bibliothèque ?
   └─ OUI → Utiliser le cache
   └─ NON → Aller à l'étape 3

3. Détection automatique :
   └─ 1 seul Document Set ? → L'utiliser
   └─ Plusieurs Document Sets ?
      └─ Content Type personnalisé existe ? → Le préférer
      └─ Sinon → Prendre le premier
```

---

## ⚠️ Cas Particuliers

### Si ContentTypeName est Incorrect

```csv
...,Sport,Event1,DOCSET,,NomInexistant,Date,...,2025-12-15
```

**Ce qui se passe** :
```
⚠️  Content Type 'NomInexistant' non trouvé dans 'Sport'
Content Types disponibles: Evenement Ventes (Année), Dossier Projet
Utilisation de la détection automatique...
✅ Content Type sélectionné: Evenement Ventes (Année) (premier personnalisé)
```

Le script continue avec la détection automatique (pas d'échec) !

---

### Si ContentTypeName est Laissé Vide

```csv
...,Sport,Event1,DOCSET,,,Date,...,2025-12-15
```

**Ce qui se passe** :
```
🔍 Détection automatique du Content Type pour 'Sport'...
✅ Content Type sélectionné: Evenement Ventes (Année)
```

---

## 📊 Avantages de ContentTypeName

### Avantage 1 : Contrôle Précis
✅ Vous choisissez **exactement** quel Document Set utiliser

### Avantage 2 : Flexibilité
✅ Différents Document Sets pour différents types d'événements dans la **même bibliothèque**

### Avantage 3 : Documentation
✅ Le CSV devient auto-documenté (on voit quel type est utilisé)

### Avantage 4 : Optionnel
✅ Si laissé vide, la détection automatique fonctionne toujours

---

## 🚀 Test avec Votre Cas

J'ai mis à jour `FolderCreation-SportEvents.csv` avec le bon Content Type :

```powershell
.\SharePoint-CreateFolders-FromCSV-V2.ps1 -CsvPath ".\FolderCreation-SportEvents.csv"
```

**Ce qui va se passer** :
```
[INFO] 🔍 Recherche du Content Type spécifié: 'Evenement Ventes (Année)'
[SUCCESS] ✅ Content Type trouvé par nom: Evenement Ventes (Année)
[SUCCESS] Document Set créé: Evenement Ventes 2025
[INFO] Application de la métadonnée - Type: Date
[SUCCESS] Date validée et formatée: 2025-12-15
[SUCCESS] Métadonnée appliquée avec succès ✅
```

---

**Version** : 2.2 (ContentTypeName ajouté)  
**Date** : 31 octobre 2025  
**Statut** : ✅ Prêt pour test

