# 🚀 Guide de Démarrage Rapide - SharePoint Folder Creator

Guide rapide pour créer des dossiers et Document Sets dans SharePoint à partir d'un fichier CSV.

---

## 📋 Prérequis

- ✅ Module **PnP.PowerShell** installé
- ✅ Permissions sur le site SharePoint cible
- ✅ ClientId configuré (ou utiliser celui par défaut)

---

## 🎯 Processus en 3 étapes

### Étape 1 : Diagnostic de l'environnement (Optionnel mais recommandé)

Exécutez d'abord le script de diagnostic pour collecter automatiquement les informations de votre environnement :

```powershell
.\Diagnostic-SharePointEnvironment.ps1
```

**Ce que fait ce script :**
- 🔍 Détecte votre TenantId
- 🔍 Liste les Content Types Document Set disponibles
- 🔍 Identifie les groupes et jeux de termes
- 🔍 Trouve les champs de métadonnées
- 📋 Génère un rapport avec les valeurs recommandées

**Résultat :** Un fichier `Logs\Diagnostic_YYYYMMDD_HHMMSS.txt` avec toutes les informations détectées.

---

### Étape 2 : Préparer votre fichier CSV

Créez ou modifiez le fichier `FolderCreation.csv` :

```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ClassificationCode
https://contoso.sharepoint.com/sites/monsite,Documents,MonDossier,DOSSIERNORMAL,,
https://contoso.sharepoint.com/sites/monsite,Documents,MonDocSet,DOCSET,,01.01.001
```

**Colonnes obligatoires :**
- `SiteURL` : URL complète du site SharePoint
- `LibraryName` : Nom de la bibliothèque
- `FolderName` : Nom du dossier/Document Set à créer
- `FolderType` : `DOSSIERNORMAL` ou `DOCSET`

**Colonnes optionnelles :**
- `ParentPath` : Chemin du parent (ex: `Dossier1/SousDossier`)
- `ClassificationCode` : Code de classification (uniquement pour DOCSET)

---

### Étape 3 : Exécuter le script principal

```powershell
.\SharePoint-CreateFolders-FromCSV.ps1
```

**Le script va :**

1. **Vous demander de confirmer ou modifier** les paramètres d'environnement :
   - ClientId
   - TenantId
   - Content Type ID
   - Groupe de termes
   - Jeu de termes
   - Nom du champ de classification

2. **Afficher un résumé** de la configuration

3. **Demander confirmation finale** avant de démarrer

4. **Traiter chaque ligne** du CSV et créer les dossiers/Document Sets

5. **Générer des rapports** :
   - Log détaillé : `Logs\FolderCreation_YYYYMMDD_HHMMSS.log`
   - Résultats CSV : `Logs\FolderCreation_Results_YYYYMMDD_HHMMSS.csv`

---

## 📊 Exemple de session interactive

```
╔══════════════════════════════════════════════════════════════╗
║     📁 SharePoint Folder & Document Set Creator 📁          ║
║              Configuration de l'environnement                ║
╚══════════════════════════════════════════════════════════════╝

═══════════════════════════════════════════════════════════════
  ÉTAPE 1: Vérification des paramètres d'environnement
═══════════════════════════════════════════════════════════════

📌 ClientId pour l'authentification PnP
   Valeur actuelle: 00000000-0000-0000-0000-000000000000
   Confirmer cette valeur? (O/n): O

📌 TenantId (domaine tenant)
   Valeur actuelle: contoso.onmicrosoft.com
   Confirmer cette valeur? (O/n): O

📌 Content Type ID pour les Document Sets
   Valeur par défaut: 0x0120D520<EXEMPLE-CONTENT-TYPE-ID>
   💡 Conseil: Laissez vide pour utiliser la valeur par défaut
   Entrez votre Content Type ID (ou appuyez sur Entrée pour défaut): [ENTER]
   ✅ Utilisation du Content Type ID par défaut

📌 Groupe de termes du magasin de métadonnées
   Valeur par défaut: GID-Global
   Entrez le nom du groupe de termes (ou appuyez sur Entrée pour défaut): [ENTER]
   ✅ Utilisation du groupe par défaut

📌 Jeu de termes pour les classifications
   Valeur par défaut: Plan Classification
   Entrez le nom du jeu de termes (ou appuyez sur Entrée pour défaut): [ENTER]
   ✅ Utilisation du jeu de termes par défaut

📌 Nom du champ de métadonnées pour la classification
   Valeur par défaut: Code_x0020_Classification
   💡 Note: 'x0020' représente un espace dans le nom du champ
   Entrez le nom interne du champ (ou appuyez sur Entrée pour défaut): [ENTER]
   ✅ Utilisation du champ par défaut

╔══════════════════════════════════════════════════════════════╗
║              📋 Résumé de la configuration                   ║
╚══════════════════════════════════════════════════════════════╝

  ClientId:              00000000-0000-0000-0000-000000000000
  TenantId:              contoso.onmicrosoft.com
  Content Type ID:       0x0120D520<EXEMPLE-CONTENT-TYPE-ID>
  Groupe de termes:      GID-Global
  Jeu de termes:         Plan Classification
  Champ classification:  Code_x0020_Classification
  Fichier CSV:           .\FolderCreation.csv

═══════════════════════════════════════════════════════════════
Voulez-vous continuer avec cette configuration? (O/n): O

✅ Configuration confirmée. Démarrage du traitement...

[Traitement des lignes du CSV...]
```

---

## 🎯 Scénarios d'utilisation courants

### Scénario 1 : Créer une structure de dossiers simple

**CSV:**
```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ClassificationCode
https://contoso.sharepoint.com/sites/projet,Documents,Contrats,DOSSIERNORMAL,,
https://contoso.sharepoint.com/sites/projet,Documents,Factures,DOSSIERNORMAL,,
https://contoso.sharepoint.com/sites/projet,Documents,Rapports,DOSSIERNORMAL,,
```

**Résultat:**
```
Documents/
├── Contrats/
├── Factures/
└── Rapports/
```

---

### Scénario 2 : Créer des Document Sets avec classification

**CSV:**
```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ClassificationCode
https://contoso.sharepoint.com/sites/projet,Documents,Projet Alpha,DOCSET,,01.01.001
https://contoso.sharepoint.com/sites/projet,Documents,Projet Beta,DOCSET,,01.02.005
```

**Résultat:**
```
Documents/
├── Projet Alpha/ (Document Set avec classification 01.01.001)
└── Projet Beta/ (Document Set avec classification 01.02.005)
```

---

### Scénario 3 : Structure imbriquée avec parents

**CSV:**
```csv
SiteURL,LibraryName,FolderName,FolderType,ParentPath,ClassificationCode
https://contoso.sharepoint.com/sites/projet,Documents,Projets,DOSSIERNORMAL,,
https://contoso.sharepoint.com/sites/projet,Documents,Alpha,DOCSET,Projets,01.01.001
https://contoso.sharepoint.com/sites/projet,Documents,Documents,DOSSIERNORMAL,Projets/Alpha,
https://contoso.sharepoint.com/sites/projet,Documents,Livrables,DOSSIERNORMAL,Projets/Alpha,
```

**Résultat:**
```
Documents/
└── Projets/
    └── Alpha/ (Document Set)
        ├── Documents/
        └── Livrables/
```

---

## ⚙️ Options avancées

### Spécifier un fichier CSV personnalisé

```powershell
.\SharePoint-CreateFolders-FromCSV.ps1 -CsvPath "C:\temp\MesDossiers.csv"
```

### Mode non-interactif (paramètres en ligne de commande)

```powershell
.\SharePoint-CreateFolders-FromCSV.ps1 `
    -CsvPath ".\MesDossiers.csv" `
    -ClientId "votre-client-id" `
    -TenantId "contoso.onmicrosoft.com"
```

---

## 📝 Fichiers générés

Après l'exécution, vous trouverez dans le dossier `Logs\` :

### 1. Fichier de log détaillé
`FolderCreation_YYYYMMDD_HHMMSS.log`

Contenu :
```
[2025-10-29 14:30:15] [INFO] Démarrage du script
[2025-10-29 14:30:16] [SUCCESS] Fichier CSV chargé: 5 lignes
[2025-10-29 14:30:20] [SUCCESS] Dossier créé: Documents/MonDossier
[2025-10-29 14:30:25] [SUCCESS] Document Set créé: MonDocSet
[2025-10-29 14:30:25] [SUCCESS] Code de classification appliqué
```

### 2. Fichier de résultats CSV
`FolderCreation_Results_YYYYMMDD_HHMMSS.csv`

Colonnes :
- LineNumber
- SiteURL
- LibraryName
- FolderName
- FolderType
- Status (Success/Error/AlreadyExists/Skipped)
- Message
- Path

---

## ❓ Dépannage rapide

### Problème : "Terme non trouvé"
**Solution :** Vérifiez que le code de classification existe dans le magasin de termes.

### Problème : "Content Type not found"
**Solution :** Exécutez le script de diagnostic pour trouver le bon Content Type ID.

### Problème : "Erreur de connexion"
**Solution :** Vérifiez le ClientId et que vous avez les permissions sur le site.

### Problème : "Field does not exist"
**Solution :** Vérifiez le nom interne du champ de classification (avec _x0020_ pour les espaces).

---

## 📚 Documentation complète

Pour plus de détails, consultez :

- **README-FolderCreation.md** : Documentation complète du script
- **GUIDE-CONFIGURATION-ENVIRONNEMENT.md** : Comment trouver chaque paramètre
- **Diagnostic-SharePointEnvironment.ps1** : Script de diagnostic automatique

---

## 🎓 Conseils pratiques

✅ **Testez d'abord** : Créez un CSV avec 2-3 lignes de test avant le traitement complet

✅ **Ordre des lignes** : Créez les dossiers parents avant les enfants

✅ **Nommage** : Évitez les caractères spéciaux dans les noms de dossiers

✅ **Logs** : Consultez toujours les logs en cas de problème

✅ **Backup** : Les éléments existants ne sont jamais supprimés, seulement ignorés

---

## 📞 Support

En cas de problème :

1. Consultez le fichier de log dans `Logs\`
2. Exécutez le script de diagnostic
3. Vérifiez vos permissions SharePoint
4. Consultez la documentation complète

---

**Version** : 1.0  
**Date** : 29 octobre 2025  
**Auteur** : Script généré pour simplifier la gestion SharePoint

