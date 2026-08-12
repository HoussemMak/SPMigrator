# 🔧 Guide de Configuration d'Environnement

Ce guide vous aide à trouver et configurer les paramètres spécifiques à votre environnement SharePoint pour utiliser le script `SharePoint-CreateFolders-FromCSV.ps1`.

---

## 📋 Table des matières

1. [ClientId - Application Azure AD](#1-clientid---application-azure-ad)
2. [TenantId - Identifiant du tenant](#2-tenantid---identifiant-du-tenant)
3. [Content Type ID - Type de contenu Document Set](#3-content-type-id---type-de-contenu-document-set)
4. [Term Group et Term Set - Magasin de termes](#4-term-group-et-term-set---magasin-de-termes)
5. [Nom du champ de classification](#5-nom-du-champ-de-classification)

---

## 1. ClientId - Application Azure AD

Le **ClientId** est l'identifiant de votre application enregistrée dans Azure AD qui permet au script de se connecter à SharePoint.

### 🔍 Comment trouver votre ClientId

#### Option A : Via le portail Azure

1. Connectez-vous au [Portail Azure](https://portal.azure.com)
2. Allez dans **Azure Active Directory** → **App registrations** (Inscriptions d'applications)
3. Cherchez votre application (ou créez-en une nouvelle si nécessaire)
4. Copiez l'**Application (client) ID**

#### Option B : Créer une nouvelle application

Si vous n'avez pas encore d'application :

1. Dans Azure AD → **App registrations**, cliquez sur **New registration**
2. Nom : `SharePoint-PnP-Script` (ou autre nom descriptif)
3. Supported account types : **Single tenant**
4. Redirect URI : `http://localhost`
5. Cliquez sur **Register**
6. Notez l'**Application (client) ID**

#### Permissions requises

L'application doit avoir ces permissions API :

- **SharePoint** → `Sites.FullControl.All` (Delegated)
- **Microsoft Graph** → `Sites.ReadWrite.All` (Delegated)

### 📝 Format attendu

```
ClientId: 00000000-0000-0000-0000-000000000000
Format:   XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX (GUID)
```

---

## 2. TenantId - Identifiant du tenant

Le **TenantId** est le nom de domaine de votre organisation Microsoft 365.

### 🔍 Comment trouver votre TenantId

#### Option A : Depuis l'URL SharePoint

Si votre site SharePoint est : `https://contoso.sharepoint.com/...`

Alors votre TenantId est généralement : `contoso.onmicrosoft.com`

#### Option B : Via le portail Azure

1. Connectez-vous au [Portail Azure](https://portal.azure.com)
2. Allez dans **Azure Active Directory**
3. Dans **Overview**, trouvez **Primary domain** ou **Tenant ID**

#### Option C : Via PowerShell

```powershell
Connect-PnPOnline -Url "https://votre-contoso.sharepoint.com" -Interactive
$tenantInfo = Get-PnPTenant
$tenantInfo
```

### 📝 Format attendu

```
TenantId: contoso.onmicrosoft.com
Format:   [nom-organisation].onmicrosoft.com
```

### Exemples réels

- Contoso : `contoso.onmicrosoft.com`
- Contoso : `contoso.onmicrosoft.com`

---

## 3. Content Type ID - Type de contenu Document Set

Le **Content Type ID** identifie le type de contenu "Document Set" dans SharePoint.

### 🔍 Comment trouver votre Content Type ID

#### Option A : Via SharePoint UI

1. Allez dans **SharePoint Admin Center**
2. Naviguez vers **Content services** → **Content type gallery**
3. Cherchez le type de contenu **Document Set**
4. Cliquez dessus et notez l'**ID** dans l'URL ou les propriétés

#### Option B : Via PnP PowerShell

```powershell
# Connexion au site
Connect-PnPOnline -Url "https://votre-contoso.sharepoint.com/sites/votre-site" -Interactive

# Récupérer tous les Content Types
$contentTypes = Get-PnPContentType

# Filtrer les Document Sets
$contentTypes | Where-Object { $_.Name -like "*Document Set*" } | Select-Object Name, Id

# Exemple de sortie :
# Name          Id
# ----          --
# Document Set  0x0120D520...
```

#### Option C : Via une bibliothèque spécifique

```powershell
Connect-PnPOnline -Url "https://votre-contoso.sharepoint.com/sites/votre-site" -Interactive

# Obtenir les types de contenu d'une bibliothèque
$list = Get-PnPList -Identity "Documents"
$list.ContentTypes | Select-Object Name, Id

# Cherchez celui qui est un Document Set
```

### 📝 Format attendu

```
ContentTypeId: 0x0120D520<EXEMPLE-CONTENT-TYPE-ID>
Format:        0x0120D520... (commence toujours par 0x0120D520)
```

### ⚠️ Note importante

Si vous utilisez un Document Set personnalisé (hérité du Document Set de base), l'ID sera plus long. Par exemple :
```
0x0120D520<EXEMPLE-CONTENT-TYPE-ID>00A1B2C3D4E5F6...
```

### Valeur par défaut

Le script utilise par défaut l'ID du Document Set standard de SharePoint :
```
0x0120D520<EXEMPLE-CONTENT-TYPE-ID>
```

Si cela ne fonctionne pas, vous devez trouver l'ID spécifique à votre site.

---

## 4. Term Group et Term Set - Magasin de termes

Le **Term Group** et **Term Set** définissent où se trouvent vos termes de classification dans le magasin de métadonnées géré.

### 🔍 Comment trouver vos Term Group et Term Set

#### Option A : Via SharePoint Admin Center

1. Allez dans **SharePoint Admin Center**
2. Cliquez sur **Content services** → **Term store**
3. Dans l'arborescence à gauche, vous verrez les **groupes de termes** (Term Groups)
4. Développez un groupe pour voir les **jeux de termes** (Term Sets)

Exemple d'arborescence :
```
📁 GID-Global (Term Group)
   ├── 📋 Plan Classification (Term Set)
   │   ├── 01.01.001 - Administration
   │   ├── 01.02.002 - Finance
   │   └── ...
   ├── 📋 Autres classifications
   └── ...
```

#### Option B : Via PnP PowerShell

```powershell
# Connexion
Connect-PnPOnline -Url "https://contoso-admin.sharepoint.com" -Interactive

# Lister tous les groupes de termes
Get-PnPTermGroup | Select-Object Name, Id

# Exemple de sortie :
# Name        Id
# ----        --
# GID-Global  12345678-1234-...
# People      87654321-4321-...

# Lister les Term Sets d'un groupe spécifique
Get-PnPTermSet -TermGroup "GID-Global" | Select-Object Name, Id

# Exemple de sortie :
# Name                   Id
# ----                   --
# Plan Classification    abcd1234-...
# Départements           efgh5678-...
```

#### Option C : Naviguer dans le site SharePoint

1. Allez sur votre site SharePoint
2. Paramètres (roue dentée) → **Site settings**
3. Sous **Site Administration** → **Term store management**
4. Vous verrez l'arborescence complète

### 📝 Format attendu

```
TermGroupName: GID-Global
TermSetName:   Plan Classification

Format: Noms exacts (sensibles à la casse)
```

### Valeurs par défaut du script

```
TermGroupName: GID-Global
TermSetName:   Plan Classification
```

---

## 5. Nom du champ de classification

Le **nom interne du champ** est utilisé pour stocker la valeur de classification dans les métadonnées du Document Set.

### 🔍 Comment trouver le nom interne du champ

#### Option A : Via les paramètres de la bibliothèque

1. Allez dans votre bibliothèque SharePoint
2. Paramètres (roue dentée) → **Library settings**
3. Sous **Columns**, cliquez sur le nom de votre colonne de classification
4. Regardez l'URL dans la barre d'adresse :
   ```
   .../_layouts/15/FldEdit.aspx?Field=Code_x0020_Classification&...
                                      ^^^^^^^^^^^^^^^^^^^^^^^^^
                                      Nom interne du champ
   ```

#### Option B : Via PnP PowerShell

```powershell
Connect-PnPOnline -Url "https://votre-contoso.sharepoint.com/sites/votre-site" -Interactive

# Lister les champs d'une liste
$list = Get-PnPList -Identity "Documents"
$fields = Get-PnPField -List $list

# Filtrer pour trouver votre champ
$fields | Where-Object { $_.Title -like "*Classification*" } | Select-Object Title, InternalName

# Exemple de sortie :
# Title                  InternalName
# -----                  ------------
# Code Classification    Code_x0020_Classification
```

#### Option C : Tester avec le script

Si vous n'êtes pas sûr, le script vous indiquera une erreur si le nom est incorrect :
```
Error: The field 'Code_x0020_Classification' does not exist
```

### 📝 Format attendu

```
ClassificationFieldName: Code_x0020_Classification

Format: Nom interne exact (InternalName, pas DisplayName)
```

### ⚠️ Règle importante : Encodage des espaces

SharePoint encode les espaces dans les noms internes avec `_x0020_` :

| Nom affiché (Display Name) | Nom interne (Internal Name) |
|----------------------------|------------------------------|
| Code Classification        | Code_x0020_Classification    |
| TM                         | TM                           |
| Plan de Classification     | Plan_x0020_de_x0020_Classification |
| Status                     | Status                       |

**Règle simple** : Remplacez chaque espace par `_x0020_`

### Valeur par défaut du script

```
ClassificationFieldName: Code_x0020_Classification
```

---

## 🎯 Exemple complet de configuration

Voici un exemple de configuration complète pour un environnement réel :

### Exemple d'environnement

```
ClientId:              00000000-0000-0000-0000-000000000000
TenantId:              contoso.onmicrosoft.com
ContentTypeId:         0x0120D520<EXEMPLE-CONTENT-TYPE-ID>
TermGroupName:         GID-Global
TermSetName:           Plan Classification
ClassificationField:   Code_x0020_Classification
```

### Environnement Contoso

```
ClientId:              00000000-0000-0000-0000-000000000000
TenantId:              contoso.onmicrosoft.com
ContentTypeId:         0x0120D520<EXEMPLE-CONTENT-TYPE-ID>
TermGroupName:         TM-Taxonomy
TermSetName:           Classifications TM
ClassificationField:   TM
```

---

## 🛠️ Script de diagnostic

Utilisez ce script PowerShell pour collecter automatiquement les informations de votre environnement :

```powershell
# Script de diagnostic d'environnement SharePoint
# À exécuter avant d'utiliser SharePoint-CreateFolders-FromCSV.ps1

Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Cyan
Write-Host "║         Diagnostic d'environnement SharePoint               ║" -ForegroundColor Cyan
Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Cyan
Write-Host ""

# Demander l'URL du site
$siteUrl = Read-Host "Entrez l'URL de votre site SharePoint"

try {
    # Connexion
    Write-Host "Connexion au site..." -ForegroundColor Yellow
    Connect-PnPOnline -Url $siteUrl -Interactive
    Write-Host "✅ Connexion réussie" -ForegroundColor Green
    Write-Host ""
    
    # 1. Informations du tenant
    Write-Host "📌 Informations du tenant:" -ForegroundColor Cyan
    $web = Get-PnPWeb
    $siteUrl -match "https://([^.]+)\.sharepoint\.com"
    $tenantName = $Matches[1]
    Write-Host "   TenantId suggéré: $contoso.onmicrosoft.com" -ForegroundColor White
    Write-Host ""
    
    # 2. Content Types disponibles
    Write-Host "📌 Content Types de type Document Set:" -ForegroundColor Cyan
    $contentTypes = Get-PnPContentType
    $docSetTypes = $contentTypes | Where-Object { $_.Id -like "0x0120D520*" }
    $docSetTypes | ForEach-Object {
        Write-Host "   Nom: $($_.Name)" -ForegroundColor White
        Write-Host "   ID:  $($_.Id)" -ForegroundColor Gray
        Write-Host ""
    }
    
    # 3. Term Groups disponibles
    Write-Host "📌 Groupes de termes disponibles:" -ForegroundColor Cyan
    try {
        $termGroups = Get-PnPTermGroup
        $termGroups | ForEach-Object {
            Write-Host "   Groupe: $($_.Name)" -ForegroundColor White
            $termSets = Get-PnPTermSet -TermGroup $_.Name
            $termSets | ForEach-Object {
                Write-Host "      └─ Term Set: $($_.Name)" -ForegroundColor Gray
            }
        }
    } catch {
        Write-Host "   ⚠️ Impossible d'accéder au magasin de termes" -ForegroundColor Yellow
        Write-Host "   Connectez-vous avec un compte administrateur" -ForegroundColor Yellow
    }
    Write-Host ""
    
    # 4. Champs de taxonomie dans Documents
    Write-Host "📌 Champs de type Taxonomy dans 'Documents':" -ForegroundColor Cyan
    try {
        $list = Get-PnPList -Identity "Documents"
        $fields = Get-PnPField -List $list
        $taxFields = $fields | Where-Object { $_.TypeAsString -eq "TaxonomyFieldType" }
        $taxFields | ForEach-Object {
            Write-Host "   Nom affiché:  $($_.Title)" -ForegroundColor White
            Write-Host "   Nom interne:  $($_.InternalName)" -ForegroundColor Gray
            Write-Host ""
        }
    } catch {
        Write-Host "   ⚠️ Bibliothèque 'Documents' non trouvée" -ForegroundColor Yellow
    }
    
    Write-Host "╔══════════════════════════════════════════════════════════════╗" -ForegroundColor Green
    Write-Host "║              Diagnostic terminé                              ║" -ForegroundColor Green
    Write-Host "╚══════════════════════════════════════════════════════════════╝" -ForegroundColor Green
    
} catch {
    Write-Host "❌ Erreur: $($_.Exception.Message)" -ForegroundColor Red
}
```

**Sauvegardez ce script dans** : `Diagnostic-SharePointEnvironment.ps1`

**Exécution** :
```powershell
.\Diagnostic-SharePointEnvironment.ps1
```

---

## ❓ FAQ - Questions fréquentes

### Q1 : Comment savoir si mon Content Type ID est correct ?

**R** : Si le Content Type ID est incorrect, vous verrez cette erreur :
```
The specified content type could not be found
```

Vérifiez que l'ID commence par `0x0120D520` (Document Set de base).

### Q2 : Que faire si je ne trouve pas le Term Group ?

**R** : Vous devez avoir les permissions d'administrateur du magasin de termes. Contactez votre administrateur SharePoint.

### Q3 : Puis-je utiliser le script sans code de classification ?

**R** : Oui ! Si vous créez uniquement des dossiers normaux (`DOSSIERNORMAL`), vous n'avez pas besoin de configurer le magasin de termes.

### Q4 : Comment tester ma configuration ?

**R** : Créez un fichier CSV avec une seule ligne de test et exécutez le script. Vérifiez les logs pour identifier les problèmes.

### Q5 : Le script fonctionne dans mon environnement de test mais pas en production

**R** : Les Content Type IDs et les Term Sets peuvent être différents entre les environnements. Refaites la configuration pour la production.

---

## 📞 Support

Si vous rencontrez des difficultés :

1. ✅ Exécutez le script de diagnostic ci-dessus
2. ✅ Vérifiez les logs dans `Logs\FolderCreation_YYYYMMDD_HHMMSS.log`
3. ✅ Consultez les messages d'erreur spécifiques
4. ✅ Validez vos permissions SharePoint

---

**Dernière mise à jour** : 29 octobre 2025  
**Version** : 1.0

