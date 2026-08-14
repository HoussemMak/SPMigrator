# Journal des modifications

Format inspiré de [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/).
Versionnement sémantique.

## [0.3.1]

### La vague 3 est close

**Le mode conçu pour éprouver sans risque ne laissait aucune trace.** `Add-Content` est une
cmdlet : elle est elle-même soumise à `ShouldProcess`. Sous `-WhatIf`, elle n'écrivait donc **ni
journal ni état**, annonçait « What if: Performing the operation "Add Content" » à chaque ligne, et
`Get-SPMigrationReport` échouait ensuite sur « Fichier d'état introuvable ». Reproduit, puis
corrigé : l'écriture passe par l'API .NET, qui n'a pas cette notion. Journaliser n'est pas une
écriture métier — c'est la trace de ce qu'on *aurait* fait, et elle doit survivre précisément quand
on ne fait rien.

**Un journal porte plusieurs exécutions ; un fichier d'état en décrit une.** Le rapport additionnait
le throttling de tout le fichier : trois migrations dans une session rendaient les compteurs de la
première illisibles. Chaque enregistrement porte désormais un `runId`, le rapport ne retient que
celui de l'exécution décrite, et **compte à part** ce qu'il a écarté — un journal partagé est la
norme, pas l'exception. Les compteurs sont remis à zéro au début de chaque migration : la seconde
héritait des reprises de la première.

`$script:SPMStateWriter` a été **retiré** : déclaré pour tenir un handle unique, jamais ouvert ni
utilisé. Une variable qui promet une optimisation inexistante fait chercher un problème de
performance là où il n'y en a pas.

**Les liens de partage, recensés avant d'être rompus.** Ils ne se migrent pas — les travaux de copie
ne les transportent pas et rien dans PnP ne les rejoue. Aucune trace n'en existait dans le dépôt.
`New-SPSiteInventory -IncludeSharingLinks` compte les liens, isole les **anonymes** — ceux dont la
rupture surprend le plus, parce que personne ne sait qui s'en sert — et nomme les destinataires
distincts. « Voici les N liens et les M destinataires qui cesseront de fonctionner » est une phrase
qu'un client contresigne avant ; la même, découverte après, ressemble à une panne. Un appel par
élément : l'option est explicite, jamais d'office.

Un défaut trouvé en écrivant les tests : « aucun lien » et « on n'a pas pu regarder » revenaient
tous deux à `$null` — une fonction qui rend une collection vide rend `$null`. La distinction que le
code prétendait faire n'existait pas. Seule l'exception les sépare.

**Aide sur place.** Entrée « a » : l'ordre qui marche, la commande d'enregistrement Entra ID, et ce
qui n'est jamais migré. Un « Choix inconnu » nu n'apprenait rien ; il dit maintenant ce que le menu
accepte. Sur une reprise, les fichiers d'état sont **listés avec leur date et leur contenu** —
tant d'unités, tant de terminées, tant en échec — et choisis par numéro : retaper un chemin de
mémoire est exactement ce qu'on fait mal après avoir perdu trois heures de transfert.

300 tests (11 neufs), 0 échec, couverture 67,8 %.

## [0.3.0]

### Choisir plutôt que saisir

Toutes les entrées du menu demandaient des URL au clavier, sans rien vérifier avant
l'authentification. Une faute de frappe ne se découvrait qu'après la connexion, sous la forme d'un
« zéro élément » — c'est-à-dire du symptôme le plus coûteux de ce projet, celui qui se lit comme un
dossier vide.

`Get-SPMSite` énumère les sites que le compte voit, avec de simples droits d'utilisateur : pas
besoin d'être administrateur du locataire. Le menu en fait une liste numérotée. La saisie manuelle
reste là — la recherche peut être indisponible sur un locataire, et l'outil ne doit pas devenir
inutilisable pour autant.

Le menu ne savait par ailleurs que **charger** un plan, alors qu'il construisait déjà des
hashtables de plan pour le CSV. L'entrée « Créer un plan » pose cinq questions et valide par le même
chemin que n'importe quel plan de fichier : un premier essai n'exige plus d'écrire un JSON à la main
avant d'avoir rien vu fonctionner.

Trois corrections d'usage qui, ensemble, changent la journée d'un opérateur :

- le pré-vol en ligne — qui énumère toute la source — n'est plus rejoué au lancement quand il vient
  de passer, et le menu **le dit**, sans quoi on croirait qu'il n'a pas eu lieu ;
- les constats s'affichent en table triée par gravité, avec règle, chemin et **remède**, au lieu
  d'un `Format-List` déroulant des blocs illisibles ;
- la sonde de capacité et la vérification de fidélité sont accessibles depuis le menu, au lieu
  d'exiger un appel de commande.

### Le menu, refait

Bannière au nom de l'outil avec sa version lue dans le manifeste — jamais recopiée : deux numéros
qui divergent valent moins que pas de numéro du tout. Le cadre est calculé, pas aligné à la main.

Les entrées sont regroupées par ce qu'elles engagent — **ÉPROUVER** (aucune écriture) et
**EXÉCUTER** (écrit à destination) — et colorées en conséquence. Ce qui exige un plan le dit avant
qu'on appuie, pas après.

Les couleurs passent par des séquences ANSI quand l'hôte les rend, et se taisent si `NO_COLOR` est
défini : la convention est respectée par les terminaux comme par les chaînes d'intégration, où un
échappement non interprété transformerait le menu en soupe de caractères.

Un défaut trouvé en éprouvant le rendu : `Clear-Host` lève « The handle is invalid » dès que la
sortie est redirigée — dans un tube, un journal, une chaîne d'intégration. Le menu s'arrêtait sur sa
toute première ligne. Effacer l'écran est un confort ; il ne doit pas conditionner le
fonctionnement.

289 tests (4 neufs), 0 échec.

## [0.2.0]

### Quarantaine, affichages, et des promesses qu'on peut tenir

**Le pré-vol était binaire.** Chaque anomalie produisait une erreur, et le moteur annulait dès la
première. Sur des dizaines de milliers de fichiers il y aura toujours un `~$brouillon.docx` : la
seule échappatoire était `-SkipPreflight`, qui désactive **tous** les contrôles, y compris celui de
la longueur d'URL — une porte de sortie plus coûteuse que le problème qu'elle contourne.

`validation.onError = 'exclude'` met l'élément fautif en quarantaine : écarté du lot, inscrit dans
un fichier `.quarantine.ndjson` **avec son motif**, compté dans le bilan, et le reste part. Un
compteur seul ne permettrait pas de reprendre le travail écarté.

La quarantaine a une limite, et elle est délibérée : une erreur qui ne porte sur **aucun élément** —
source vide, copie serveur refusée, étiquettes de rétention — ne s'écarte pas. Elle condamne le lot
entier, parce que l'exclure reviendrait à migrer en ignorant le motif de l'arrêt.

**Les affichages suivent la bibliothèque.** `New-PnPList` ne crée que l'affichage par défaut : une
migration fidèle au fichier près pouvait rendre une bibliothèque méconnaissable à l'écran. Colonnes,
tri, filtre et seuil sont recopiés ; un affichage refusé n'emporte pas les suivants.

**Ce qui reste derrière est nommé.** Quatre étages du code filtrent `BaseTemplate 101` : listes
personnalisées, calendriers et listes de tâches n'étaient ni migrés, ni inventoriés, **ni
signalés**. Le silence était le vrai défaut — « migration terminée » ne laisse pas soupçonner qu'un
calendrier d'équipe est resté en arrière. Ils figurent désormais dans le résultat et dans le journal.

**Et la description du module dit maintenant ce qu'elle peut soutenir.** Elle promettait
« historique de versions et authorship préservés ». L'authorship est mesuré, par relecture, sur 63
éléments. L'historique des versions ne l'est pas : il repose sur le contrat de l'API, et les
fichiers de cette migration n'avaient qu'une version. La distinction est désormais écrite dans le
manifeste et dans le README, avec la commande qui permet de la lever sur son propre tenant.

285 tests (10 neufs), 0 échec, couverture 66,8 %.

### La preuve de fidélité entre dans le module

La seule comparaison réelle entre source et destination vivait dans un script hors module, et
présentait trois trous qui lui retiraient l'essentiel de sa valeur : elle n'échantillonnait que cinq
éléments par bibliothèque, ne contrôlait **que des fichiers** — jamais les dossiers, alors que leur
ré-estampille est le défaut le plus courant — et ne parcourait jamais la destination, donc ne voyait
aucun élément surnuméraire. Elle concluait pourtant « FIDELITE CONFIRMEE ».

`Test-SPMigrationFidelity` reprend la comparaison dans le module : 100 % des éléments par défaut,
l'échantillonnage devenant une option explicite ; dossiers inclus ; éléments présents à destination
et absents de la source rapportés — c'est ainsi que 63 éléments source étaient devenus 180 sans
qu'aucun contrôle ne s'en aperçoive.

Le verdict ne dit jamais « fidélité confirmée ». Il dit « aucun écart détecté **sur le périmètre
contrôlé** », suivi de l'impression systématique de ce qui n'a **pas** été contrôlé. Zéro
comparaison n'est pas un succès mais une absence de mesure, et « Versions OK (1) » est annoté
comme ne prouvant rien — un fichier sans historique ne peut pas en perdre.

Appelée en fin de `Invoke-SPMigration` quand `options.verify` est vrai.

275 tests (8 neufs), 0 échec, couverture 59,3 %.

## [Non publié]

### Les permissions, branchées — et d'abord rendues sûres

`Copy-SPMigrationPermission` n'était appelée que depuis le menu, et
`options.preservePermissions` n'était lue nulle part sauf pour émettre un avertissement : l'option
n'avait **aucun effet**. Mais le danger n'était pas l'absence de câblage. La commande cherchait
l'élément homologue **par nom de feuille seul**, dans une requête `Scope='RecursiveAll'` : sur dix
« Rapport.docx », le premier trouvé gagnait, avec un simple avertissement. La brancher telle quelle
aurait donné des droits au mauvais document.

**Désigner l'élément, ou refuser.** Le dossier parent de la source est transposé vers la
destination (`/sites/A/Documents/Equipe` → `/sites/B/Cible/Equipe`) et sert à lever l'ambiguïté.
`Get-SPMListItemByPath` ne rend plus « le premier » quand plusieurs éléments répondent : il refuse,
et `-AllowAmbiguous` rétablit l'ancien comportement pour qui le veut. Un homologue introuvable ou
ambigu est un **échec** de l'élément, pas un avertissement.

**Rompre l'héritage, comme la source.** Ces éléments-là avaient des permissions propres ; les
ajouter sans rompre l'héritage donnait les droits du parent **plus** ceux de la source. L'héritage
est donc rompu et les attributions remises à plat. `-BreakInheritance` devient sans effet : ce
n'était pas une option, c'était la définition de « reporter les permissions ».

**Relire et dénoncer le surplus.** Après application, les droits de destination sont comparés à
ceux de la source. Tout principal ou rôle en trop est rapporté comme **erreur** : une destination
plus permissive que l'original est le seul résultat pire qu'une permission manquante, et le seul
qui ne se voit pas.

Un défaut trouvé en écrivant les tests : `Get-SPMUnmappedIdentity` rend un scalaire quand une seule
identité n'est pas mappée, et `.Count` échoue alors en mode strict — le bilan tombait exactement
dans le cas où il avait le plus à dire.

267 tests (9 neufs), 0 échec, couverture 58,7 %.

### Rétention, enregistrements, modération : bloquer ou reporter, jamais détruire en silence

`_ComplianceTag`, `_IsRecord`, `_ModerationStatus` figuraient dans la liste des champs qu'on ne
copie jamais **et** dans celle que le vérificateur ignore. La perte n'apparaissait donc dans aucun
rapport : un document sous étiquette « Conserver 7 ans » arrivait à destination sans étiquette,
donc supprimable ; un document « En attente d'approbation » arrivait dans une bibliothèque sans
modération, visible de tous. Rien ne le disait — et c'est le genre de perte qu'un audit révèle deux
ans plus tard.

**Compté avant de partir.** Le pré-vol inventorie les éléments étiquetés, les enregistrements et
les documents en modération, et **bloque** tant que la perte possible n'a pas été acceptée par
`validation.acceptLabelLoss = true`. Une fois la destination peuplée, une étiquette ne se rattrape
pas à l'aveugle : c'est la seule occasion de décider en connaissance de cause.

**Réappliqué après copie.** L'étiquette de rétention est reposée par `Set-PnPListItem -Label`,
l'état de modération réécrit par `SystemUpdate` — la réplique des réglages de bibliothèque, livrée
plus tôt, est ce qui rend cette écriture possible.

**Nommé quand c'est impossible.** Déclarer un enregistrement est une opération de gestion
documentaire, pas une écriture de champ : aucune copie ne le restaure. Le statut apparaît donc dans
« Non migré, par décision » avec le nombre d'éléments à redéclarer, plutôt que de disparaître.

Le vérificateur de fidélité leur donne une colonne **dédiée**, et un écart y est une erreur, pas un
avertissement : une étiquette perdue rend un document supprimable, ce qui n'est pas de même nature
qu'une colonne métier absente.

258 tests (12 neufs), 0 échec.

### Ce que le tenant autorise, mesuré avant de partir

**Le pré-vol ne disait rien de la destination.** Il énumérait la source, vérifiait noms, tailles et
longueurs d'URL — et n'écrivait rien. Il ne pouvait donc pas dire si la copie serveur fonctionne
sur ce tenant, ni si le compte peut y créer une bibliothèque. Toute une session a été perdue à
confondre un bug d'appel client avec un refus du service, faute de cette mesure.

`Test-SPMTenantCapability` la rend, en deux étages que rien ne mélange. En lecture seule : les
connexions, les droits effectifs à destination (`ManageLists`, `ManageWeb`), la présence de la
bibliothèque cible. Sur `-ProbeCopy` seulement : un dossier temporaire, une copie du plus petit
fichier, une suppression. Les trois opérations sont jugées séparément — les confondre faisait lire
« Accès refusé » comme un bridage de l'API alors que le refus portait sur la création du dossier.

Un droit illisible reste **inconnu**, jamais « refusé » : conclure l'inverse ferait renoncer à une
migration possible. Un échec de copie qui n'est pas un refus reste **non concluant** : le dire
« refusée » condamnerait à tort la préservation des versions.

`Test-SPMigrationPlan -Online` s'en sert pour trancher au lieu de deviner. Copie refusée et repli
désactivé : **erreur bloquante** — la migration ne transférerait rien. Copie refusée et repli
accepté : avertissement, l'historique sera perdu. Sonde non exécutée : le pré-vol le dit, plutôt
que de supposer.

**Le scénario d'intégration existait en neuf étapes de README, à dérouler à la main.**
`Tests/Integration/Migration.Integration.Tests.ps1` en fait des assertions : le moteur doit être
apte, la copie serveur doit être autorisée, le pré-vol doit **échouer** sur les cas limites, la
migration doit rendre `Failed = 0` et `Submitted = 0`, la fidélité doit comparer plus de zéro
fichier et conclure `Ok`, la reprise doit tout ignorer, le rapport ne doit poser aucune réserve.

Sans `SPM_TEST_SITE`, chaque test s'annonce ignoré au lieu de tomber en panne : le fichier n'est
plus exclu de la CI, il s'y découvre et s'y exécute. Un travail `integration` distinct le lance à
la demande et chaque nuit ; sans bac à sable configuré il le **dit**, parce que des tests qui
s'ignorent en silence se lisent comme des tests qui passent. Et la couverture conditionne enfin
quelque chose : plancher à 50 %, sous la mesure du jour — il n'exige pas de progresser, il interdit
de reculer.

246 tests (11 neufs, 8 d'intégration ignorés hors bac à sable), 0 échec, couverture 55,3 %.

### Vague 2 — mesurer le bon périmètre, et ne pas le dire de travers

Quatre chantiers d'un même registre : l'outil mesurait autre chose que ce qu'il transférait, ou
présentait une absence de mesure comme une mesure.

**L'inventaire portait sur le mauvais périmètre.** Le chemin d'une bibliothèque était construit
depuis un `RootFolder` non chargé — le piège que le dépôt documente lui-même — et retombait sur la
racine du site : on énumérait les dossiers système du site entier au lieu du contenu de la
bibliothèque. Volumes, profondeur et URL la plus longue, donc l'estimation de durée et l'alerte des
400 caractères, ne valaient rien. `New-SPSiteInventory` emprunte désormais la même sélection que la
migration, résout la racine par les deux voies, et **refuse d'inventorier** une bibliothèque dont
la racine se confond avec celle du site plutôt que de la compter de travers. Les fichiers extraits,
déjà relevés par l'énumération, sont enfin remontés.

**Les réglages de bibliothèque se réduisaient au versionnage.** Et seulement quand la source
l'avait actif : une bibliothèque volontairement non versionnée se retrouvait versionnée à
destination, par défaut du service. Les sept réglages — versionnage majeur et mineur, limites,
visibilité des brouillons, extraction obligatoire, modération — sont posés explicitement, **y
compris quand la valeur est fausse**, puis relus. Un réglage refusé en silence par le service ne
passe plus pour appliqué. Une propriété non chargée vaut « inconnue », jamais « fausse ».

**`Retry-After` était plafonné par notre propre limite de backoff.** L'en-tête du serveur était
ramené à 120 s : l'outil rejouait avant l'heure autorisée, ce qui aggrave un throttling sévère au
lieu de l'absorber. Le plafond ne borne plus que le délai que nous calculons ; celui que le serveur
dicte est respecté, avec une borne de sûreté haute contre un en-tête aberrant.

**Un jeton expiré condamnait toute la suite.** Une migration dure des heures, un jeton interactif
environ une ; l'expiration se présente en 401, classé définitivement non reprenable. Toutes les
unités restantes échouaient — des milliers, pour une connexion à rouvrir. L'expiration est
distinguée d'un refus de droit, les connexions sont rouvertes depuis les paramètres du plan, et
l'unité est rejouée.

**Le rapport présentait « rien » comme « zéro ».** « Durée moyenne : 0,0 s » quand rien n'avait été
chronométré ; carte « Échecs » verte dès `Failed = 0`, y compris sur zéro unité terminée. Le
rapport rend maintenant `non mesuré` plutôt que 0, compte les unités **soumises et non confirmées**
à part, et ouvre sur un bandeau de réserves : rien n'a été transféré, exécution interrompue, aucune
durée relevée.

26 tests neufs (234 au total, 0 échec), 43 fichiers sans diagnostic, manifeste conforme.

### Première migration vérifiée de bout en bout

63 éléments — 48 fichiers, 15 dossiers — de `MTLSite01` vers `MTLSite01backup`, mesurés par
`Verify-MTLSite01.ps1` après coup :

```
Admin              63 → 63   OK
MetadataApplied    63        MetadataFailed  0
Created OK   Modified OK   Author OK   Editor OK   TypeContenu OK   Meta OK
Fichiers ayant perdu l'authorship : 0
```

Chaque champ d'authorship est écrit, **relu et comparé** avant d'être déclaré appliqué. Les
compteurs du bilan sont des mesures, plus des suppositions.

Ce qui reste **non prouvé** et doit le rester tant qu'on ne l'a pas mesuré : la préservation de
l'historique des versions. Tous les fichiers de ce jeu n'avaient qu'une version.

### Vérifié contre un tenant réel

`Tests/Integration/Test-EngineReadiness.ps1` — huit contrôles en lecture seule, exécutés sur un
tenant de production. Résultat : **APTE**, zéro échec.

Le point qui pesait sur tout le projet est tranché : **l'API de travaux de copie serveur-à-serveur
est autorisée**, sonde à l'appui. Le diagnostic initial — « refusée en contexte délégué » — était
faux. La cause réelle était la forme de l'appel : `-TargetUrl` recevait le chemin du fichier au
lieu du dossier, ce qui produit une `SPMigrationQosException` qu'on lit comme un refus d'API.

L'historique des versions est donc récupérable sur ce tenant, sans consentement administrateur ni
outil tiers.

Sont également vérifiés : décodage des chemins accentués, énumération de la source, exclusion des
dossiers système, résolution de la bibliothèque de destination, versionnage, pré-vol en ligne.
`Copy-SPSiteSchema` a créé sept bibliothèques et leurs colonnes à sa première exécution.

### Corrigé — le chemin d'exécution du moteur

Sept défauts qui, cumulés, rendaient toute migration impossible ou faussement réussie. Aucun
n'était couvert par un test : c'est pourquoi ils coexistaient avec une suite verte.

- **Chemins percent-encodés.** `Get-SPMServerRelativePath` dérivait de `[Uri]::AbsolutePath`, qui
  renvoie `/sites/RH/Documents%20partages`. PnP travaille en clair : `Get-PnPFolderItem` ne lève
  rien sur un chemin encodé et retourne **zéro élément**. Le pré-vol concluait « 0 erreur » sur une
  énumération vide. Sur un tenant francophone, cela concernait la quasi-totalité des chemins.
- **`-Recurse` hors de son jeu de paramètres.** `Copy-PnPFolder` ne l'accepte qu'avec `-LocalPath`.
  Comme `options.recurse` valait vrai par défaut, **toute** copie de dossier entre deux sites
  échouait en « Parameter set cannot be resolved ». Défaut trouvé par les nouveaux tests.
- **`-Force` absent.** Les cmdlets de copie ne déclarent pas `SupportsShouldProcess` : leur
  confirmation passe par `ShouldContinue`, que `-Confirm:$false` ne neutralise pas. Une migration
  de N éléments exigeait N validations au clavier, et échouait au premier en hôte non interactif.
- **Connexion de soumission.** Seule la destination était connectée, puis chargée de soumettre le
  travail — soit demander au site cible d'exporter un contenu qu'il n'a pas. Les deux connexions
  sont désormais ouvertes, et le travail part de la source.
- **Dossier de destination non préparé.** `Copy-PnPFolder` échoue si la cible n'existe pas.
  `Resolve-SPMTargetFolder` la crée, en chemin site-relatif, avec cache des racines de web.
- **Soumission comptée comme réussite.** En mode asynchrone, l'unité passait `Completed` dès
  l'acceptation du travail : un tenant rejetant tout affichait « 100 % de réussite » sur une
  destination vide. Nouvel état `Submitted`, compté à part, et `async` à **faux** par défaut.
- **Échecs d'énumération avalés.** Un dossier illisible et un dossier vide donnaient le même
  résultat, et des sous-arbres entiers disparaissaient du pré-vol sans un constat. Chaque échec
  produit maintenant une erreur, et un pré-vol ne conclut plus `Ok` sur un inventaire tronqué ni
  sur zéro élément inspecté.

### Ajouté — ce que le moteur ne savait pas faire

Quatre briques éprouvées sur le terrain, jusque-là présentes seulement dans des scripts hors dépôt.

- **`Copy-SPSiteSchema`** (nouvelle commande publique) — crée les bibliothèques et recopie leurs
  colonnes une par une, par schéma XML. Voie de secours indispensable : `Invoke-PnPSiteTemplate`
  tente des opérations de niveau locataire et échoue en « Access denied » sur un compte pourtant
  administrateur des deux sites. `Copy-SPSiteStructure -Method Auto` y bascule automatiquement.
  `-MatchUrl` recrée la bibliothèque à l'URL de la source : « Admin » peut vivre à
  `/Documents partages`, et sans cela les liens directs ne suivent pas.
- **Application de la métadonnée** (`options.applyMetadata`, vrai par défaut) — colonnes métier,
  type de contenu, dates et auteurs sont désormais **écrits**, plus supposés préservés. Écriture
  idempotente en `SystemUpdate`, avec **repli champ par champ** : un principal irrésolvable ne fait
  plus échouer les dates qui, elles, seraient passées.
- **Ordre dossier-après-contenu** — déposer un fichier dans un dossier met à jour le `Modified` et
  le « Modifié par » de ce dossier. La métadonnée s'applique donc dans une passe séparée, parcourue
  **à l'envers**, du plus profond au plus haut.
- **Classification des principaux** (`Get-SPMPrincipalClass`) — User / Group / **System**.
  « Application SharePoint », `app@sharepoint` et le compte de flux de travail sont générés par le
  service dans leur tenant : ils sont signalés non restaurables au lieu de partir à l'écriture et
  d'emporter les trois autres champs d'authorship avec eux.
- **Une unité de travail par élément** (`options.granularity`, `item` par défaut) — `-Resume`
  reprend enfin partiellement, le mode incrémental a une signature à comparer, et l'avancement
  devient visible. `root` conserve l'ancien comportement, plus rapide mais tout-ou-rien.
- **Repli à deux niveaux** (`options.allowLocalFallback`, faux par défaut) — bascule
  téléchargement/téléversement **par élément**, jamais pour toute l'exécution : un fichier
  verrouillé ne doit pas faire perdre l'historique de tous les autres. La perte de versions est
  journalisée par élément et comptée dans le bilan.

### Ajouté — tests du chemin d'exécution

89 tests neufs, aucun ne touchant un tenant (190 au total, contre 101).

- `Tests/Contract/PnPSignature.Tests.ps1` — les règles d'appel de PnP deviennent des assertions
  exécutables : absence de `SupportsShouldProcess`, présence de `-Force`, `-Recurse` réservé aux
  dossiers, `SystemUpdate` disponible. Elles échoueront le jour où une version de PnP change la donne.
- `Tests/Transfer.Tests.ps1` — vérifie les **paramètres effectivement transmis** aux cmdlets, les
  deux jeux de `Copy-PnPFolder`, la préparation de la cible et la distinction dossier vide /
  dossier illisible.
- `Tests/WorkUnit.Tests.ps1` — décodage des chemins (espaces, accents, apostrophes), éclatement en
  unités (la cible d'un fichier est son dossier parent, les parents précèdent leurs enfants) et
  valeurs par défaut du plan qui engagent le résultat.
- `Tests/Metadata.Tests.ps1` — classification des principaux, conversion des valeurs de champ, et
  le repli champ par champ vérifié sur le cas exact du terrain : deux dates survivent à un auteur
  irrésolvable.

### Ajouté

- **`Start-SPMigrator.ps1`** — menu interactif couvrant les douze actions du moteur. Il
  n'implémente aucune logique de migration : chaque entrée appelle une fonction publique du
  module. La simulation précède l'exécution réelle dans la liste et en est une entrée
  distincte ; aucune action d'exécution ne démarre sans plan chargé ; aucune erreur
  n'interrompt la session.
- **Lot de migrations en CSV** — `examples/example-migration-batch.csv` et sa conversion en
  plans. Un plan par ligne, produit par `New-SPMigrationPlan`, donc soumis aux mêmes règles
  qu'un plan écrit à la main. Les booléens ambigus sont refusés, jamais devinés.

### Supprimé

- **Chaîne V1 « Folder Creator »** : `SharePoint-CreateFolders-FromCSV-V2.ps1`, `SPM.Common.psm1`,
  les utilitaires d'exploration (`Explore-TermStore`, `List-AllTerms`, `List-ContentTypes`,
  `List-LibraryFields`, `Get-LibraryContentTypes`, `Get-LibraryMetadataFields`),
  `Diagnostic-SharePointEnvironment.ps1` et `Validate-ClassificationCodes.ps1`. Le module
  `SPMigrator` couvre leur socle ; les conserver entretenait deux générations en parallèle.
- **`legacy/`** (12 fichiers) et son régime dérogatoire de lint. L'historique git les conserve.
- **Dix guides markdown de la génération V1** dont le contenu était redondant avec le README
  ou attaché à des scripts supprimés. L'enregistrement de l'application Entra ID, seule partie
  encore nécessaire, était déjà documentée dans le README.

### Modifié

- `tools/Invoke-Lint.ps1` : périmètre unique, exigence unique. La tolérance de style pour
  `legacy/` disparaît avec le dossier.
- `README.md` : section « Outils complémentaires » retirée ; deux limites ajoutées, la couche de
  transfert n'ayant jamais été validée contre un tenant réel et n'offrant aucun repli.

## [0.1.0] — 2026-08-12

Première version publiable. Refonte complète d'un ensemble de scripts internes en un module
testé, documenté et exécutable sans surveillance.

### Ajouté

- **Module `SPMigrator`** avec manifeste, séparation `Public/` `Private/` et chargeur explicite.
- **Moteur de transfert serveur-à-serveur** (`Copy-PnPFolder` / `Copy-PnPFile`) : l'historique
  des versions, les dates et les auteurs sont préservés par le service ; le contenu ne transite
  plus par le poste d'exécution.
- **Résilience au throttling** (`Invoke-SPMWithRetry`) : HTTP 429 / 502 / 503 / 504, respect
  strict de l'en-tête `Retry-After`, backoff exponentiel avec jitter, erreurs définitives
  (400/401/403/404/409) jamais retentées.
- **Pool de connexions** (`Connect-SPMSite`) : une authentification par site et par exécution,
  connexion passée explicitement via `-Connection`.
- **Validation pré-vol** (`Test-SPMigrationPlan`) : longueur d'URL projetée, caractères interdits,
  noms réservés, segments trop longs, fichiers vides ou hors limite, extensions bloquées,
  seuil d'affichage de liste.
- **Plan déclaratif** (`New-SPMigrationPlan`) en JSON ou YAML, avec substitution `${VARIABLE}`
  depuis l'environnement — aucun secret dans le fichier versionné.
- **État persistant NDJSON** : `-Resume` après échec, `-Incremental` fondé sur une signature
  taille + date de modification (et non sur la seule existence de la cible).
- **`-WhatIf`** sur toutes les opérations d'écriture.
- **Authentification non surveillée** : certificat et identité managée, en plus de l'interactif
  et du device login.
- **Inventaire d'évaluation** (`New-SPSiteInventory`) : volume, profondeur, chemin le plus long,
  plus gros fichier, bibliothèques au-delà du seuil.
- **Permissions** (`Copy-SPMigrationPermission`) : relit les attributions de rôles uniques à la
  source et les rejoue à destination. Les travaux de copie ne les transportent pas.
- **Correspondance d'identités** entre tenants, pilotée par un CSV `SourceLogin,TargetLogin`.
  Normalise les revendications SharePoint (`i:0#.f|membership|...`), gère les exclusions
  volontaires, et **rapporte systématiquement les identités non résolues** au lieu de les ignorer.
- **Structure de site** (`Copy-SPSiteStructure`) : colonnes, types de contenu, listes, vues et
  navigation, via le moteur de provisionnement PnP, à appliquer avant le transfert de contenu.
- **Rapport** (`Get-SPMigrationReport`) : objet PowerShell et page HTML autonome, calculés depuis
  l'état structuré.
- **Journalisation NDJSON** : une ligne = un objet JSON interrogeable.
- 86 tests Pester, exécutables sans tenant SharePoint.
- Intégration continue GitHub Actions : PSScriptAnalyzer, tests, validation du manifeste,
  détection d'identifiants réels.

### Corrigé

- **Perte systématique de `Created` / `Modified` / `Author` / `Editor`.** Ces champs étaient
  explicitement retirés avant l'écriture : tout fichier migré portait la date du jour et
  l'identité du compte de migration.
- **Colonnes personnalisées perdues.** Les métadonnées étaient lues depuis une liste de noms
  devinée en dur ; le schéma réel de la bibliothèque est désormais interrogé.
- **Recherche d'élément en O(n).** `Get-PnPListItem | Where-Object` téléchargeait l'intégralité
  d'une bibliothèque pour retrouver un seul élément, à chaque ligne de CSV. Remplacé par une
  requête CAML sur `FileLeafRef` / `FileDirRef`.
- **Repli d'authentification mort.** `Connect-PnPOnline -UseWebLogin` servait de secours alors que
  ce paramètre a été retiré de PnP.PowerShell 2.x : le `catch` levait une
  `ParameterBindingException` au lieu de rattraper l'erreur. Remplacé par `-DeviceLogin`.
- **Chemins codés en dur `/sites/<code>`.** Échouaient sur les sites racine et sur le chemin géré
  `/teams/`. L'URL serveur-relative du web est désormais lue.
- **Fonction définie deux fois dans le même fichier.** `Get-DocumentSetContentType` existait en
  deux versions de signatures différentes ; PowerShell ne retenait que la seconde, la première
  (une centaine de lignes) était du code mort.
- **Deux scripts ne compilaient pas.** `SharePointMigration-FINAL.ps1` contenait une référence de
  variable invalide (`$Var:` interprété comme un espace de noms) ; `SharePointMigration.ps1`
  avait un bloc `try` sans `catch` et n'a donc jamais pu s'exécuter.
- **Variables de télémétrie obsolètes.** `PNPPOWERSHELL_TELEMETRY_DISABLED` n'est plus lue par
  PnP 3.x, qui attend `PNP_DISABLETELEMETRY`.
- **Temporisation fixe de 2 secondes** après chaque création de Document Set, remplacée par une
  nouvelle tentative à intervalle croissant.
- **Confusion entre « ignoré » et « existe déjà »** dans les compteurs de fin d'exécution.

### Modifié

- Configuration par plan déclaratif et paramètres au lieu d'une succession de `Read-Host` :
  l'exécution planifiée devient possible (`-NonInteractive`).
- Verbes PowerShell approuvés partout ; suppression du préfixe `PnP` usurpé sur une fonction locale.
- `exit` remplacé par `throw` dans les scripts (un `exit` termine la session hôte si le script
  est sourcé).
- Compteurs de fin d'exécution calculés depuis l'état structuré et non par recherche de
  sous-chaînes dans le journal.

### Sécurité

- Identifiants, nom de tenant et noms de sites réels retirés de tout le code publiable.
- `.gitignore` couvrant journaux, états, CSV de production et certificats.
- Contrôle d'intégration continue échouant sur toute empreinte, tout secret ou tout ClientId réel.
