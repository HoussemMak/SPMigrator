# 🚀 Guide de Démarrage Rapide - Version 2 (Multi-Métadonnées)

## 🆕 Qu'est-ce que la V2 ?

La **Version 2** vous permet de créer des Document Sets avec **n'importe quel type de champ** :
- ✅ Classification (comme avant)
- ✅ **Date** (nouveau !)
- ✅ **Texte** (nouveau !)
- ✅ **Nombre** (nouveau !)
- ✅ **Choix** (nouveau !)
- ✅ **Oui/Non** (nouveau !)

---

## 📋 Processus en 3 Étapes

### Étape 1 : Découvrir les champs disponibles

Pour votre bibliothèque "Sport" avec le champ date :

```powershell
.\Get-LibraryMetadataFields.ps1 -SiteUrl "https://contoso.sharepoint.com/sites/PRJ-Demo" -LibraryName "Sport"
```

**Résultat** :
```
📌 Date Tenue Evenement
   Nom interne (InternalName):  Date_x0020_Tenue_x0020_Evenement
   Type SharePoint:             DateTime
   MetadataType pour CSV:       Date
```

➡️ **Notez** : 
- MetadataType = `Date`
- MetadataFieldName = `Date_x0020_Tenue_x0020_Evenement`

---

### Étape 2 : Créer votre CSV V2

Créez un fichier `FolderCreation.csv` avec le nouveau format :

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Sport,Evenement-Ventes-2025,DOCSET,,Date,Date_x0020_Tenue_x0020_Evenement,2025-12-15
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,Projet-Marketing,DOCSET,,Classification,Classification_x0020_Code,2000 Promotion
```

**Points clés** :
- Pour Date : utilisez `YYYY-MM-DD`
- Pour Classification : nom exact du terme
- Pour Text : texte libre
- Pour None : laissez vide

---

### Étape 3 : Exécuter le script V2

```powershell
.\SharePoint-CreateFolders-FromCSV-V2.ps1
```

Le script va :
1. Vous demander de confirmer la configuration
2. Détecter automatiquement le format V2
3. Créer les Document Sets avec les métadonnées appropriées

---

## 📊 Exemples par Type

### Exemple 1 : Événement avec Date 📅

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Sport,Marathon-MTL-2025,DOCSET,,Date,Date_x0020_Tenue_x0020_Evenement,2025-09-21
```

**Ce qui se passe** :
- ✅ Crée le Document Set "Marathon-MTL-2025"
- ✅ Applique la date 21 septembre 2025 au champ "Date Tenue Evenement"

---

### Exemple 2 : Projet avec Classification 📋

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,Projet-Innovation,DOCSET,,Classification,Classification_x0020_Code,6000 Innovation et Recherche commerciale
```

**Ce qui se passe** :
- ✅ Crée le Document Set "Projet-Innovation"
- ✅ Applique la classification "6000 Innovation..."

---

### Exemple 3 : Budget avec Montant 💰

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Finance,Budget-Q1-2025,DOCSET,,Number,Montant_x0020_Budget,250000
```

**Ce qui se passe** :
- ✅ Crée le Document Set "Budget-Q1-2025"
- ✅ Applique le montant 250,000 au champ "Montant Budget"

---

### Exemple 4 : Commentaire avec Texte 📝

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,Campagne-Ete,DOCSET,,Text,Commentaires,Campagne marketing estivale - priorité haute
```

**Ce qui se passe** :
- ✅ Crée le Document Set "Campagne-Ete"
- ✅ Applique le commentaire texte

---

### Exemple 5 : Document Set Actif/Inactif ✓

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,Projet-En-Cours,DOCSET,,YesNo,Est_x0020_Actif,Yes
```

**Ce qui se passe** :
- ✅ Crée le Document Set "Projet-En-Cours"
- ✅ Coche la case "Est Actif"

---

### Exemple 6 : Priorité avec Choix 🎯

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
https://contoso.sharepoint.com/sites/PRJ-Demo,Marketing,Projet-Urgent,DOCSET,,Choice,Priorite,Haute
```

**Ce qui se passe** :
- ✅ Crée le Document Set "Projet-Urgent"
- ✅ Sélectionne "Haute" dans le champ Priorité

---

## 🔄 Migration depuis V1

Si vous avez un ancien CSV V1 :

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ClassificationCode
https://...,Marketing,Projet1,DOCSET,,1110-Constitution et historique
```

**Option 1 : Utiliser directement**
```powershell
.\SharePoint-CreateFolders-FromCSV-V2.ps1 -CsvPath ".\MonCSV-V1.csv"
```
✅ Fonctionne ! Le script V2 est rétrocompatible.

**Option 2 : Convertir vers V2**
```powershell
.\Convert-CSV-V1-to-V2.ps1 -InputCsv ".\MonCSV-V1.csv"
```
Cela crée `MonCSV-V1_V2.csv` avec le nouveau format.

---

## 🎯 Workflow Typique

### Scénario : Créer des événements sportifs avec dates

```powershell
# 1. Découvrir les champs de la bibliothèque "Sport"
.\Get-LibraryMetadataFields.ps1 -LibraryName "Sport"

# Résultat : Date_x0020_Tenue_x0020_Evenement (Type: Date)

# 2. Créer le CSV
# SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
# ...,Sport,Marathon-2025,DOCSET,,Date,Date_x0020_Tenue_x0020_Evenement,2025-09-21
# ...,Sport,Tournoi-Hockey,DOCSET,,Date,Date_x0020_Tenue_x0020_Evenement,2025-11-15

# 3. Exécuter
.\SharePoint-CreateFolders-FromCSV-V2.ps1
```

---

## 💡 Astuces

### Astuce 1 : Mix de types dans le même CSV

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
...,Marketing,Projet1,DOCSET,,Classification,Classification_x0020_Code,2000 Promotion
...,Sport,Event1,DOCSET,,Date,Date_x0020_Tenue_x0020_Evenement,2025-12-15
...,Finance,Budget1,DOCSET,,Number,Montant,150000
```

✅ Vous pouvez **mélanger différents types** dans le même fichier !

### Astuce 2 : Sans métadonnée

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
...,Marketing,DossierSimple,DOCSET,,None,,
```

✅ Créez un Document Set **sans métadonnée** en utilisant `MetadataType=None`

### Astuce 3 : Dossier normal (pas de changement)

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,MetadataType,MetadataFieldName,MetadataValue
...,Marketing,Archives,DOSSIERNORMAL,General,None,,
```

✅ Les dossiers normaux fonctionnent comme avant

---

## 🔍 Trouver le Nom Interne d'un Champ

### Méthode Rapide

```powershell
.\Get-LibraryMetadataFields.ps1 -LibraryName "VotreBibliothèque"
```

Le script affiche tous les champs avec :
- ✅ Nom interne exact
- ✅ Type pour le CSV
- ✅ Choix disponibles (si applicable)

### Règle de conversion Nom → Nom Interne

| Nom affiché | Nom interne |
|-------------|-------------|
| Date Tenue Evenement | `Date_x0020_Tenue_x0020_Evenement` |
| Code de classification | `Classification_x0020_Code` |
| Montant | `Montant` |

**Règle** : Remplacez chaque espace par `_x0020_`

---

## ⚠️ Points d'Attention

### Formats de Date

✅ **BON** :
```
2025-12-15
2025-01-01
2026-03-20
```

❌ **MAUVAIS** :
```
15/12/2025  (format localisé)
12-15-2025  (ambigu)
2025/12/15  (slash au lieu de tiret)
```

### Valeurs Booléennes (YesNo)

✅ **BON** :
```
Yes, No
True, False
1, 0
```

❌ **MAUVAIS** :
```
Oui, Non
yes, no (minuscule peut fonctionner mais non recommandé)
```

---

## 📞 Aide Rapide

| Besoin | Script | Commande |
|--------|--------|----------|
| Découvrir les champs | Get-LibraryMetadataFields | `.\Get-LibraryMetadataFields.ps1 -LibraryName "Sport"` |
| Convertir V1 → V2 | Convert-CSV-V1-to-V2 | `.\Convert-CSV-V1-to-V2.ps1 -InputCsv "old.csv"` |
| Créer les éléments | SharePoint-CreateFolders-FromCSV-V2 | `.\SharePoint-CreateFolders-FromCSV-V2.ps1` |
| Lister les termes | List-AllTerms | `.\List-AllTerms.ps1 -TermGroupName "..."` |

---

## ✅ Résumé

**V1** : Classification uniquement  
**V2** : Classification + Date + Text + Number + Choice + YesNo

Le script V2 est **rétrocompatible** avec les CSV V1. 

**Recommandation** : Utilisez le format V2 pour tous les nouveaux CSV.

---

**Version** : 2.0  
**Date** : 30 octobre 2025  
**Statut** : ✅ Prêt pour production

