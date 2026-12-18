# Changelog — Foclabroc Remote 🎮

Historique complet des versions depuis la création du projet.

---

## v3.63.0+93 — Décembre 2026

### 🐛 Capture vidéo sous Batocera 44 : encodeur Vulkan
- Sur certaines machines, le script `batocera-record` de Batocera 44 choisit l'**encodeur Vulkan**, mais wf-recorder échoue aussitôt (« hwupload : A hardware device reference is required… Failed to parse graph filter ») : c'est un bug du script de Batocera (il ne donne pas à wf-recorder le périphérique Vulkan), qui touche aussi l'enregistrement lancé depuis le menu de Batocera
- Dans ce cas, l'appli **relance automatiquement** l'enregistrement en masquant la prise en charge Vulkan (pour cet enregistrement seulement, rien n'est modifié sur la Batocera) : le script prend alors l'encodeur suivant (V4L2 ou logiciel libx264)

## v3.62.0+92 — Décembre 2026

### 🐛 Capture vidéo sous Batocera 44
- **Cause** : Batocera 44 enregistre l'écran avec **wf-recorder** (Wayland / labwc), qui doit savoir sur quel écran Wayland se brancher. Le script `batocera-record` ne le renseigne pas (contrairement à `batocera-screenshot`), et cette information n'existe pas dans une session SSH : lancé depuis l'appli, l'enregistrement ne démarrait pas
- L'appli retrouve maintenant l'écran Wayland **comme le fait Batocera** (`getLocalWaylandDisplay`, sinon le socket `wayland-N`) avant de lancer l'enregistrement. Sans effet sous X11 et sur les versions précédentes
- L'appli **vérifie que l'enregistrement a bien démarré** (Batocera 44+) ; sinon elle affiche un message avec la fin du journal `recording.log`, au lieu d'un compteur qui tourne pour rien

## v3.61.0+91 — Décembre 2026

### ↩️ Connexion : cadre « Informations système » de retour
- Le cadre des **informations système de la Batocera**, affiché en bas de l'écran Connexion une fois connecté, avait disparu lors de la refonte visuelle (v3.30, remplacé par les seules pastilles Version / CPU / Disque). Il revient, sous les récents : **nom, adresse IP, allumée depuis, version de Batocera, température CPU, disque /userdata**, valeurs sélectionnables

## v3.60.0+90 — Décembre 2026

### 🔗 Rester connecté en arrière-plan
- **Cause des déconnexions** : dès que l'appli passe en arrière-plan, Android la **gèle** et coupe son réseau ; le maintien de la connexion SSH s'arrête et la liaison finit par tomber (reconnexion au retour)
- Nouvelle option **Paramètres → Application → « Rester connecté en arrière-plan »** (activée par défaut) : tant que l'appli est connectée, un **service Android** avec une notification discrète « Connecté à Batocera » la garde active, et la connexion SSH reste ouverte
- Service de type « appareil connecté » (pas de limite de durée) ; il reste actif pendant les reconnexions automatiques et s'arrête à la déconnexion volontaire, si l'option est désactivée ou quand l'appli est fermée
- La mise en cache des médias partage ce service (sa notification de progression remplace temporairement celle de la connexion)
- Sur Android 13+, l'appli demande l'autorisation d'afficher la notification (le maintien fonctionne même si elle est refusée)

## v3.59.0+89 — Décembre 2026

### 🏷️ Scraper : média déjà présent ou nouveau
- Dans la liste des médias d'un résultat, chaque média porte un badge : **« Remplace »** (orange) si le jeu a déjà ce média — il sera remplacé au même endroit — ou **« Nouveau »** (vert) s'il sera ajouté
- Seuls les médias dont le **fichier existe vraiment** sur la Batocera comptent comme présents (un chemin dans le gamelist vers un fichier disparu = « Nouveau ») ; pour le logo, `wheel` et `marquee` sont pris en compte

## v3.58.0+88 — Décembre 2026

### ✨ Scraper : variantes, réduction des images, quota, médias manquants
- **Choix de la variante** de chaque média : bouton « n variantes » sous un média pour voir toutes les versions proposées par ScreenScraper (régions EU / US / JP / monde, boîte 2D ou 3D, mix, logo HD / acier / carbone, bezel 16:9 ou 4:3…) et choisir la bonne
- **Réduction des images** comme le scraper de Batocera : capture, jaquette, logo et écran titre demandés à ScreenScraper en **640 px** max (réglage « ScraperResizeWidth » de Batocera), désactivable dans la fiche du résultat. Images plus légères, menus plus rapides
- **Quota ScreenScraper** : requêtes du jour / maximum affichés dans le scraper, et détail (niveau, requêtes, jeux non trouvés, requêtes par minute, simultanées) dans **Paramètres → Scraper → Mon quota ScreenScraper**
- **Médias manquants d'un système** : nouveau bouton 🖼🔍 en haut de la liste des jeux d'un système → jeux **sans jaquette, image, logo ou vidéo** (filtres avec compteurs), un appui ouvre le scraper pour ce jeu ; la liste se met à jour après chaque scrap

## v3.57.0+87 — Décembre 2026

### 🗂️ Scraper : médias rangés comme ceux déjà présents
- Un média qui **existe déjà pour ce jeu** est remplacé **au même endroit, sous le même nom** (seule l'extension change si besoin, l'ancien fichier est alors supprimé)
- Sinon, le média suit **le dossier et le nommage les plus utilisés par les autres jeux du système** (ex. `./media/box2dfront/<rom>.png` pour un système scrapé avec Skraper)
- Le dossier par défaut du scraper de Batocera (`images/<rom>-image.png`…) n'est utilisé que si le système n'a encore aucun média de ce type

## v3.56.0+86 — Décembre 2026

### ✨ Scraper un jeu avec ScreenScraper depuis le téléphone
- Nouveau bouton **« Scraper (ScreenScraper) »** sur la fiche d'un jeu : recherche du jeu, **résultats affichés sur le téléphone** (jaquette, système, année, éditeur), puis **choix du bon jeu et des médias**
- Recherche **comme Batocera** : d'abord par l'**empreinte du fichier** (md5 / crc / taille calculés sur la Batocera, plateforme du système) → badge « Correspondance exacte », puis par **nom** (modifiable)
- Fiche du résultat : nom, description, genre, date, développeur, éditeur, joueurs, note ; textes et médias dans la **langue / région de la Batocera** ; médias en aperçu à cocher (capture, jaquette, logo, vidéo, fanart, dos de boîte, manuel, carte, écran titre, bezel), **pré-cochés selon les réglages du scraper de Batocera**
- Application : médias **téléchargés directement par la Batocera** avec les noms et dossiers du scraper d'ES (`images/<rom>-image.png`, `-thumb`, `-marquee`, `videos/<rom>-video.mp4`, `manuals/…`), puis écriture du `gamelist.xml` (backup, jeu fermé si besoin, rechargement d'ES) ; la fiche se met à jour aussitôt
- **Identifiants** : l'appli a **son propre identifiant développeur ScreenScraper**, intégré à la compilation (secrets GitHub, jamais dans le code source) : **rien à saisir** pour l'utilisateur. Le **compte ScreenScraper** perso est lu dans la configuration de Batocera (ou saisi dans l'appli, Paramètres → Scraper). Un identifiant développeur perso reste possible en option
- Messages clairs pour les erreurs ScreenScraper (identifiants refusés, API fermée, quota du jour atteint, trop de requêtes…)

## v3.55.0+85 — Décembre 2026

### ℹ️ Options avancées : visibles dans les menus d'ES après redémarrage
- EmulationStation **ne lit `batocera.conf` qu'à son démarrage** (il garde les réglages en mémoire) : une option changée depuis l'appli est bien enregistrée et **utilisée au prochain lancement du jeu**, mais les menus d'ES continuaient d'afficher l'ancienne valeur, même après une actualisation de la liste des jeux
- Dès qu'une option est modifiée, un **bandeau** l'explique avec un bouton **« Redémarrer ES »** (confirmation, refusé si un jeu est en cours) : après le redémarrage, les menus d'ES affichent les nouvelles valeurs
- Aucun risque d'écrasement : à l'enregistrement, ES ne réécrit que les réglages modifiés dans ses propres menus

### 🐛 Succès RetroAchievements
- Le faux succès **« Warning: Unknown Emulator »** (0 point) n'apparaît plus dans la liste. C'est un avertissement que le serveur RetroAchievements ajoute quand il ne reconnaît pas le logiciel qui fait la demande ; RetroArch et EmulationStation ne l'affichent pas
- Il faussait aussi le **compteur** et le **pourcentage** (ex. 16 / 17 · 94 % au lieu de 16 / 16 · 100 %). Tous les avertissements de ce type (ID 101000001 et suivants) sont ignorés

## v3.54.0+84 — Décembre 2026

### ✨ Options avancées du système entier
- Nouveau bouton **⚙ (réglages)** en haut de la liste des jeux d'un système : le même écran que les options avancées d'un jeu, mais pour **tous les jeux du système**, comme « Réglages avancés du système » de Batocera
- Émulateur / cœur par défaut du système, puis les options de l'émulateur et du cœur choisis, en catégories dépliantes ; « Auto » affiche la valeur des **réglages globaux** de Batocera
- Écrit dans `batocera.conf` sous la forme `système.option=valeur` ; un **réglage propre à un jeu reste prioritaire**. « Tout remettre en Auto » ne touche pas aux réglages des jeux
- Pas de bouton pour les collections (elles ne sont pas de vrais systèmes)

## v3.53.0+83 — Décembre 2026

### ⚡ Plus de temps d'attente sur un système juste après la connexion
- **Cause** : juste après la connexion, la liaison SSH est très occupée (bibliothèque complète de plusieurs Mo, logos des systèmes, démarrage du serveur d'images). Ouvrir un système attendait la réponse de l'API d'EmulationStation, qui pouvait mettre ~2 s à passer
- La liste des jeux s'affiche maintenant **tout de suite** depuis la bibliothèque déjà sur le téléphone, puis est **actualisée en direct** en arrière-plan (les icônes manuel / map arrivent juste après)
- Les **logos des systèmes** déjà connus ne sont plus retéléchargés ni reconvertis (SVG → image) à chaque connexion : moins de trafic et moins de travail pour le téléphone au démarrage. Le bouton Actualiser les recharge toujours

## v3.52.0+82 — Décembre 2026

### 🎨 Options avancées du jeu
- Le bouton **« Tout remettre en Auto »** est **toujours visible** en bas de la liste : grisé tant qu'aucune option n'est modifiée, orange avec le nombre d'options modifiées sinon (avant, il n'apparaissait qu'après une modification)
- Les options d'une catégorie dépliée ont un **fond plus sombre** que l'en-tête de la catégorie, pour bien distinguer les deux

## v3.51.0+81 — Décembre 2026

### ✨ Options avancées du jeu : catégories dépliantes
- Chaque catégorie d'options (Général, Décorations, Réduction de latence, options du cœur…) est un **menu dépliant** : un appui sur l'en-tête l'ouvre ou la referme, avec une petite animation
- L'en-tête indique le **nombre d'options** et combien sont **modifiées** pour ce jeu (en couleur d'accent), pour repérer d'un coup d'œil ce qui a été changé
- Toutes les catégories sont repliées à l'ouverture ; l'émulateur / cœur reste toujours visible en haut

## v3.50.0+80 — Décembre 2026

### 🐛 Options avancées du jeu : la même liste que Batocera
- La liste d'options était **trop longue** : elle ajoutait les **réglages globaux** (ceux de « Réglages des jeux » valables pour tout), qu'EmulationStation ne montre pas dans les options d'un jeu. Un jeu 3DS sous Azahar affichait par exemple rembobinage, run-ahead, service IA…
- L'appli reprend maintenant **la logique d'EmulationStation** : uniquement les options de **l'émulateur et du cœur utilisés** (et celles propres au système), les options standard (ratio, lissage, shaders, mise à l'échelle entière, décorations, réduction de latence, résolution interne…) **seulement si l'émulateur les déclare**, les options cachées et celles réservées à un matériel absent (batterie, TDP…) masquées, et l'ordre de Batocera
- **Traductions corrigées** : elles sont lues dans les fichiers de langue d'EmulationStation (`es-features.po`, `emulationstation2.po`) selon la langue de la Batocera
- Une valeur « auto » écrite par EmulationStation est bien affichée comme Auto
- Le bas de la liste (et de la liste des choix) n'est plus caché par la **barre de navigation Android**

## v3.49.0+79 — Décembre 2026

### 🐛 Connexion SSH coupée (« Transport is closed »)
- **Cause trouvée** : le serveur SSH de Batocera (Dropbear) **coupe toute la connexion** quand une commande dépasse ~9 Ko (« String too long »). Les options avancées du jeu envoyaient leur script dans la commande (~11,6 Ko) → connexion perdue
- Le script part maintenant par **l'entrée standard** : plus de limite de taille, la connexion reste ouverte
- Même correction préventive pour l'**édition des métadonnées** (une longue description pouvait dépasser la limite), la **file des scraps en attente** et les scripts du **jeu en cours** : écriture des fichiers par **SFTP**
- Vérifié sur un vrai serveur Dropbear : l'ancienne méthode coupe bien la connexion au-delà de 9 000 caractères, la nouvelle lit et écrit les options sans coupure

## v3.48.0+78 — Décembre 2026

### 🐛 Options avancées du jeu
- **Corrigé : « Impossible de lire les options de ce jeu »** sur la Batocera. La session SSH n'a pas de langue UTF-8, donc les libellés traduits avec accents (« Ratio écran de jeu »…) faisaient planter la lecture. Les données sont maintenant échangées en ASCII pur, et les noms de jeux avec accents sont bien gérés aussi pour l'enregistrement
- En cas d'erreur, la **cause exacte** s'affiche sous le message (texte sélectionnable) pour un diagnostic rapide

## v3.47.0+77 — Décembre 2026

### ✨ Options avancées du jeu
- Nouveau bouton **« Options avancées du jeu »** sur la fiche d'un jeu : les mêmes réglages que « Options avancées du jeu » de Batocera, **pour ce jeu uniquement**
- **Émulateur / cœur** au choix (Auto = celui du système), puis toutes les options **propres à l'émulateur et au cœur utilisés** : ratio, shaders, décorations, rembobinage, réduction de latence, options du cœur (overclock, résolution interne…), etc. — la liste est lue dans `es_features.cfg` de la Batocera, elle suit donc sa version
- Libellés et choix **traduits comme dans Batocera** (traductions d'EmulationStation lues sur la machine), rangés par rubrique ; « Auto » affiche la valeur héritée du système ou du réglage global
- Écrit dans `batocera.conf` (`système["fichier"].option=valeur`, retiré en repassant sur Auto), pris en compte au **prochain lancement** ; bouton **« Tout remettre en Auto »**
- Changer d'émulateur ou de cœur recharge aussitôt la liste des options

## v3.46.0+76 — Décembre 2026

### ✨ Trouver sa Batocera automatiquement
- **Connexion → « Rechercher »** (à côté de « Paramètres SSH ») et, tant qu'aucune machine n'est enregistrée, une carte **« Trouver ma Batocera automatiquement »** : l'appli parcourt le Wi-Fi du téléphone (machines avec SSH ouvert, 64 à la fois, quelques secondes), récupère le **nom réseau** de chacune (nom Samba/NetBIOS — Batocera répond « BATOCERA » ou le nom que tu lui as donné — sinon le nom donné par la box) et met les **Batocera en tête**, en vert ; les autres appareils SSH sont listés en dessous (Batocera renommée)
- Un appui remplit l'adresse (et le nom s'il est vide) et se connecte. Aucun identifiant n'est essayé sur les machines trouvées

### ✨ Paramètres → Couleur d'accent
- 8 couleurs au choix (rouge d'origine, orange, jaune, vert, turquoise, bleu, violet, rose) pour les boutons, l'onglet actif, les liens… dans **toute l'appli**, appliquées **instantanément** et mémorisées

### 🔄 Fiche d'un jeu
- **Paramètres → Taille du texte** (ex-« Taille des descriptions ») agrandit aussi la **ligne d'infos** sous le titre (genre, développeur, éditeur, année, nombre de parties, temps de jeu), avec un texte plus clair à partir de « Grand » ; l'aperçu montre les deux
- **Bandeau du haut** : logo du système plus grand (84 × 48 au lieu de 60 de large), logo du jeu un peu moins haut pour mieux respirer

---

## v3.45.0+75 — Décembre 2026

### ✨ Paramètres → Taille des descriptions
- Nouveau réglage **Normal / Grand / Très grand / Énorme** pour le texte de présentation sur la fiche d'un jeu (12 → 14 → 16 → 18), avec **aperçu en direct** ; à partir de « Grand », le texte est aussi un peu plus clair pour une meilleure lisibilité

---

## v3.44.0+74 — Décembre 2026

### ✨ Nouvel onglet « Paramètres » (menu de gauche, section Plus)
- **Affichage** — chaque option s'active / se coupe d'un appui, appliquée tout de suite et mémorisée :
  - **Fond ambiance** : image du jeu floutée derrière la fiche d'un jeu et Jeu en cours (coupé → fond uni comme avant)
  - **Contour aux couleurs du jeu** : halo lumineux autour du jeu dans Jeu en cours
  - **Balayer pour changer de jeu** : gauche / droite sur la fiche = jeu suivant / précédent
  - **Chargements animés** : reflet lumineux sur les formes grises (coupé → formes grises fixes)
- **Application** (déplacé depuis Système) : Transferts rapides, Mettre en cache tous les médias, Vider le cache
- Toutes les options sont activées par défaut (comportement actuel)

---

## v3.43.0+73 — Décembre 2026

### ✨ RetroAchievements : jeux pas encore indexés dans la gamelist
- Si la gamelist n'a pas encore le numéro RetroAchievements d'un jeu (set ajouté récemment, gamelist pas mise à jour), le bouton devient **« Chercher les succès RetroAchievements »** au lieu d'être grisé : l'appli calcule l'**empreinte de la ROM** sur Batocera (mêmes règles que RetroAchievements : en-têtes NES / SNES / Atari 7800 / Lynx / PC Engine retirés, ROM dans un .zip lue directement, nom de fichier pour l'arcade) et demande à RetroAchievements le jeu correspondant ; s'il existe, la fenêtre des succès s'ouvre
- Jeu non reconnu (pas de succès, autre version de ROM) ou système sur disque (PS1, Saturn…) : message avec un bouton **« Site RA »** qui lance la recherche du jeu sur retroachievements.org

### 🔄 Changement
- **Fiche d'un jeu : flèches gauche / droite retirées** (elles masquaient une partie du texte) ; le balayage gauche / droite pour passer au jeu suivant / précédent reste

---

## v3.42.0+72 — Décembre 2026

### ✨ Fiche d'un jeu : jeu suivant / précédent
- **Balayer vers la gauche / la droite** sur la fiche passe au jeu suivant / précédent **de la liste d'où tu viens** (liste d'un système, résultats de recherche, Historique, classement par temps de jeu), avec une animation de glissement
- Petites **flèches discrètes** à gauche et à droite (appuyer fait la même chose) ; masquées en début / fin de liste et pour un jeu tiré au hasard ou le jeu en cours

### ✨ Chargements plus animés
- Les formes grises sont maintenant traversées par un **reflet lumineux** qui balaie l'écran en continu (au lieu d'une simple pulsation). Toujours une seule animation commune, dessinée en dégradé : aucun coût supplémentaire

### ⚡ Historique beaucoup plus rapide
- **Affichage immédiat** : la dernière copie gardée sur le téléphone s'affiche tout de suite (même connecté), puis la version à jour la remplace dès qu'elle arrive (bouton Actualiser animé pendant ce temps). Les formes grises n'apparaissent plus que s'il n'y a encore rien à montrer
- **Lecture côté Batocera 3× plus rapide** : 3 systèmes interrogés à la fois au lieu d'un par un, et seuls les jeux déjà lancés sont gardés en mémoire
- **Logos des systèmes** par le serveur temporaire (avant : une commande SSH par logo)
- Si l'actualisation échoue, la liste affichée reste (au lieu d'un message d'erreur)

---

## v3.41.0+71 — Décembre 2026

### 🐛 Corrections
- **Changement de Batocera** : l'ancien serveur temporaire est oublié dès la nouvelle connexion (avant, pendant ~2 s, des images pouvaient venir de la machine précédente et être mises en cache pour la nouvelle)
- **Connexion automatique qui tournait indéfiniment** au démarrage : délai maximal sur l'authentification SSH (10 s) et sur l'identification de la machine (8 s), qui ne peut plus bloquer la connexion ; le serveur temporaire est lancé 2 s après la connexion (script envoyé par SFTP au lieu d'une commande SSH de 20 Ko)
- **Lenteurs / appli qui ne répond plus** :
  - fond « ambiance » sans filtre de flou (il était recalculé à chaque image affichée pendant le défilement) : image minuscule agrandie avec lissage, même rendu
  - serveur temporaire : jusqu'à 3 requêtes à la fois vers EmulationStation (au lieu d'une seule) et vérification « image à jour ? » sans attendre le contenu ; délais plus courts avant de repasser par SSH si le serveur ne répond pas
  - compression des médias en priorité basse sur Batocera, avec un cœur laissé libre (Batocera reste réactif pendant la mise en cache)

### 🔄 Changements
- **Compression uniquement pour « Mettre en cache tous les médias »** : en naviguant dans la Bibliothèque, les images sont de nouveau affichées en qualité d'origine
- **Chargements « fantômes » animés partout**, sans ralentir : une seule pulsation douce commune à toute l'appli (active seulement tant qu'un fantôme est affiché), au lieu d'un reflet animé par élément. Ajoutés aussi au Gestionnaire de fichiers (dossier en cours de lecture), au sélecteur de fichiers, aux vignettes de la galerie de captures, au Pad virtuel (démarrage de l'écran) et aux listes de jeux épinglables

### ✨ Nouveauté
- **Système → Transferts rapides** : indique si le serveur temporaire est actif (ON, avec son port) ou si les transferts passent par SSH ; un appui relance le serveur et dit s'il est joignable depuis le téléphone

---

## v3.40.0+70 — Décembre 2026

### ✨ Chargements « fantômes » plus visibles
- Formes grises animées aussi sur les **tuiles des systèmes** (logo et nombre de jeux pendant leur chargement), sur le **total de « Tous les jeux »** et sur la **fiche d'un jeu** (logo, jaquette et screenshot en cours de chargement). Avant, elles n'apparaissaient que quand la liste entière était vide, donc presque jamais grâce à la copie gardée sur le téléphone
- **Vidéos, manuels et plans** : pendant le téléchargement, un aperçu fantôme remplace le rond de chargement (cadre vidéo 16:9 avec bouton lecture, ou page de document avec lignes de texte), puis dans le lecteur vidéo et la visionneuse PDF tant qu'ils s'ouvrent. Fiche d'un jeu, Jeu en cours (manuel) et Fichiers

### ⚡ Fluidité
- **Défilement des systèmes saccadé** les premières secondes : les logos SVG sont maintenant convertis une seule fois en image (au lieu d'être redessinés à chaque apparition d'une tuile), les logos arrivent par lots (un rafraîchissement de la grille par lot au lieu d'un par logo), les logos PNG sont décodés à la taille d'affichage, et le petit rond animé « nombre de jeux » de chaque tuile est remplacé par une forme grise

### ✨ Transferts rapides : serveur HTTP temporaire sur Batocera
- Les **fichiers** ne passent plus par SSH (déchiffré en Dart, lent et qui pouvait figer l'appli) mais par un **petit serveur web temporaire** lancé par l'appli sur Batocera à la connexion : le réseau natif d'Android va à la vitesse du Wi-Fi. SSH reste utilisé pour les commandes et les envois vers Batocera
- **Vidéos en streaming** : lecture quasi immédiate, sans téléchargement préalable, avec avance/recul (fiche d'un jeu, Fichiers)
- **Images, manuels, plans, captures, téléchargements de Fichiers** : beaucoup plus rapides ; la vérification « image à jour ? » du cache est une simple requête au lieu d'une commande SSH
- Sécurité : **lecture seule**, limité à `/userdata` et `/usr/share/emulationstation`, **jeton aléatoire** à chaque connexion, arrêt à la déconnexion (ou tout seul après 30 min sans requête). Les fichiers transitent en clair sur le réseau local (jaquettes, vidéos, manuels : aucun mot de passe)
- Serveur injoignable (réseau invité, pare-feu…) → l'appli repasse automatiquement par SSH, comme avant

### ✨ « Mettre en cache tous les médias » refait (Système → Application)
- Passe par le serveur temporaire : Batocera **lit les images directement sur le disque** (via les gamelist, sans solliciter EmulationStation image par image) et envoie tout **d'un seul flux** ; réception dans un isolate (interface fluide, Annuler immédiat)
- **Compressé (équilibré)** ou **Original**, avec le poids de chacun. La compression tourne en parallèle sur tous les cœurs de Batocera et les versions compressées sont **gardées sur Batocera** (`/userdata/system/.cache/foclabroc-remote/img`) : les fois suivantes, seules les nouvelles images sont recompressées
- Continue en **arrière-plan** (service Android au premier plan avec notification de progression), reprend là où il s'était arrêté s'il est interrompu
- Test sur 1 200 images : 1 s en original, 51 s en compressé sur 2 cœurs la première fois, 0,6 s ensuite (cache Batocera)

---

## v3.39.0+69 — Décembre 2026

### 🐛 Correction
- **Appli figée puis plantage pendant la mise en cache des médias** (Annuler inutilisable, compteur bloqué alors que les données arrivaient) : le déchiffrement SSH, fait en Dart, de centaines de Mo occupait entièrement l'interface. Le transfert tourne maintenant dans un **isolate séparé, sur sa propre connexion SSH** : l'interface reste fluide, la progression s'affiche en continu et Annuler répond tout de suite. Les fichiers sont écrits directement par cet isolate

---

## v3.38.0+68 — Décembre 2026

### 🐛 Corrections
- **Mise en cache des médias figée vers 3 Mo** (vraie cause trouvée) : pendant l'écriture d'un fichier sur le téléphone, la réception SSH était mise en pause ; la bibliothèque SSH (dartssh2) ne relance alors plus l'envoi si sa « fenêtre » de 2 Mo est pleine, et Batocera attendait indéfiniment. La réception n'est plus jamais mise en pause (file d'attente locale). Les gros médias sont aussi assemblés sans recopies successives
- **Clavier qui se rouvre tout seul** en revenant d'un système (ou d'une fiche) vers la Bibliothèque : le clavier est fermé avant d'ouvrir un écran, le champ de recherche ne reprend plus le focus au retour

---

## v3.37.0+67 — Décembre 2026

### 🐛 Correction
- **Mise en cache compressée bloquée** (ex. 37 / 29 296) : les images étaient demandées à EmulationStation plusieurs à la fois, ce qu'il gère mal. Les téléchargements se font de nouveau un par un ; seule la compression (ffmpeg, 1 cœur chacun) tourne en parallèle
- Si Batocera / EmulationStation ne répond plus pendant la mise en cache, elle s'arrête d'elle-même avec un message (au lieu de rester figée) ; relancer reprend là où ça s'est arrêté. Un média simplement absent ne compte pas comme un blocage

---

## v3.36.0+66 — Décembre 2026

### ✨ Nouveauté
- **Médias compressés** : « Mettre en cache tous les médias » propose **Compressé (équilibré)** ou **Original**, avec le poids de chacun (le compressé est estimé en compressant un échantillon de ta bibliothèque) et le pourcentage gagné. Compression faite sur Batocera avec ffmpeg avant l'envoi (transfert plus court) : image ramenée à 1080 px maximum, JPEG qualité ~80 ; les images avec transparence (logos, boîtiers 3D) restent en PNG redimensionné ; l'original est gardé quand la compression ne gagne rien. Plusieurs images traitées en parallèle. Les originaux sur Batocera ne sont jamais modifiés
- Le réglage choisi s'applique aussi à l'affichage une fois connecté : les nouvelles images téléchargées en naviguant sont elles aussi compressées. Relancer la mise en cache en mode compressé remplace les images déjà en cache en version légère
- Message « Quoi de neuf ? » mis à jour

### 🐛 Correction
- **Clavier ouvert : zone vide sous la recherche** (Bibliothèque et tous les onglets). La hauteur du clavier était retirée deux fois de l'écran : la liste des résultats existait mais n'avait plus de place, elle n'apparaissait qu'une fois le clavier fermé. La recherche s'affiche maintenant en direct pendant la frappe

---

## v3.35.0+65 — Décembre 2026

### ✨ Nouveauté
- **Bilan rétro** (Historique → icône ✨) façon « Wrapped » : temps de jeu total, jeux joués, parties lancées, systèmes ; ton jeu n°1 ; top 5 par temps de jeu ; systèmes préférés (part du temps) ; genres préférés ; records (le plus lancé, marathon = plus longue partie moyenne, partie moyenne, jeux testés une seule fois). Période : depuis toujours / année en cours / 30 derniers jours (date de dernière partie). **Partage en image** (PNG). Fonctionne aussi hors ligne avec l'historique enregistré
- **Plusieurs Batocera : données séparées par machine**. Chaque Batocera reçoit un identifiant (fichier `/userdata/system/.foclabroc_remote_id`, indépendant de l'IP) ; cache d'images, bibliothèque et historique hors ligne, jeux épinglés et compte RA sont rangés à part pour chaque machine (plus de mélange en passant de l'une à l'autre). Les données existantes sont attribuées à la première machine connectée
- **Choix de la machine hors ligne** : puce « machine » dans le bandeau Hors ligne de la Bibliothèque et de l'Historique (et sur l'écran « Non connecté ») → liste des machines connues (nom, IP, dernière connexion, place occupée) pour afficher les données de celle de ton choix. Connecté, c'est toujours la machine connectée qui est affichée
- **Fond « ambiance »** : dans Jeu en cours et sur la fiche d'un jeu, l'image du jeu floutée en fond ; dans Jeu en cours, la vitrine prend un contour lumineux de la couleur dominante de l'image
- **Jeu en cours → « Voir la fiche du jeu »** : ouvre la fiche complète du jeu lancé (médias, infos, édition…). Le logo du système s'affiche aussi désormais sur la fiche d'un jeu tiré au hasard
- **Chargements « fantômes »** : formes grises animées à la place des ronds de chargement (systèmes, tous les jeux, liste d'un système, historique, captures, succès, sauvegardes, triches, shaders, image du jeu en cours)
- **Recherche instantanée** : la liste des jeux est prise tout de suite dans la copie gardée sur le téléphone (avant, il fallait attendre le chargement complet depuis Batocera avant de voir des résultats), puis mise à jour en direct. Recherche sans majuscules ni accents (« pokemon » trouve « Pokémon ») et lettres trouvées surlignées
- Message « Quoi de neuf ? » mis à jour

### 🐛 Corrections (audit complet)
- **Capture vidéo** : le ré-indexage du MKV après l'arrêt (pour pouvoir avancer/reculer dans la vidéo) ne s'exécutait jamais (commande cassée par des apostrophes imbriquées)
- **Bibliothèque → Rafraîchir** n'efface plus tout le cache d'images (il supprimait aussi les médias de « Mettre en cache tous les médias ») : seuls les logos des systèmes sont rechargés
- **Déconnexion volontaire** : l'appli ne se reconnecte plus toute seule au retour au premier plan
- **Changement de machine** : la session SSH précédente est bien fermée avant de se connecter à une autre Batocera
- **Quiz** : la liste des jeux n'était jamais mise à jour (fichier figé, commun à toutes les machines) ; elle est maintenant gardée par machine et renouvelée chaque jour
- **Gestionnaire de bouteilles Wine** : les bouteilles compressées (.wsquashfs, .wtgz) n'apparaissaient pas dans la liste
- Sorties SSH décodées de façon tolérante : un nom de fichier mal encodé ne fait plus échouer tout l'affichage (Fichiers, Bibliothèque…)
- Jeux épinglés : petite erreur au démarrage de la section corrigée

---

## v3.34.0+64 — Décembre 2026

### ✨ Nouveautés
- **Système → « Mettre en cache tous les médias »** (au-dessus de « Vider le cache ») : télécharge les screenshots, boîtiers et logos de toute la bibliothèque (sans les collections ; pas de vidéos, maps ni manuels) pour qu'ils restent visibles hors ligne. Avertissement sur la place utilisée, poids actuel des médias calculé sur Batocera (et ce qui est déjà en cache), confirmation Oui / Non, puis progression annulable. Les médias déjà en cache ne sont pas re-téléchargés ; tout passe en un seul flux SSH
- **Succès RetroAchievements hors ligne** (sans Batocera) : le bouton Succès de la fiche reste actif. Le compte RA lu sur Batocera est mémorisé sur le téléphone, la liste est demandée directement au site RA via internet ; sans internet, la dernière liste enregistrée du jeu s'affiche avec sa date
- **Cache d'images dans le stockage interne de l'appli** (au lieu du dossier temporaire qu'Android peut vider tout seul) : les images restent disponibles hors ligne jusqu'à « Vider le cache » ou la désinstallation. Les images déjà en cache sont déplacées automatiquement au premier lancement
- **Historique hors ligne** : l'historique (et les logos des systèmes) est gardé sur le téléphone à chaque chargement ; sans connexion il reste consultable avec un bandeau « Hors ligne » et la date de la copie (lancement grisé)

### 🛠️ Textes coupés
- Historique : nom du jeu sur 2 lignes, système et date / temps de jeu sur des lignes séparées (le temps de jeu n'est plus coupé dans le classement par temps de jeu)
- Bibliothèque (recherche, Tous les jeux, liste d'un système) : nom du jeu sur 2 lignes ; le nom du système ne peut plus déborder
- Jeux épinglés, Fichiers, titres des listes (outils, liens, logs) : 2 lignes au lieu d'une ; Jeu en cours : système · développeur sur 2 lignes

---

## v3.33.0+63 — Décembre 2026

### ✨ Nouveautés
- **Historique** : touche « Temps de jeu » → jeux classés par temps de jeu (re-toucher pour revenir au classement par date) ; touche « Top » → systèmes classés par temps de jeu (barre de progression, nombre de jeux), un appui filtre sur ce système. Le « Top » est désormais le système avec le plus de temps de jeu
- **Succès** : bouton œil pour masquer les succès déjà débloqués (choix mémorisé)
- **Menu** : « Jeu en cours » grisé tant qu'aucun jeu n'est lancé
- **Système** : Quitter / Tuer grisés tant qu'aucun jeu n'est lancé

### 🛠️ Améliorations
- Historique : chiffres en police plus petite, réduits automatiquement au lieu d'être coupés (« 1333 h … »)
- Message « Quoi de neuf ? » mis à jour

### 🐛 Corrigé
- **Bibliothèque hors ligne invisible** : le décodage en arrière-plan échouait (v3.32) et la copie n'était jamais enregistrée → corrigé (il faut se connecter une fois pour créer la copie)
- Liste des jeux d'un système : titre et bouton retour masqués par le bouton menu

---

## v3.32.0+62 — Décembre 2026

### ✨ Nouveauté
- **Bibliothèque : tuile « Tous les jeux »** sur toute la largeur en haut de la grille, avec le total bien visible (hors collections et doublons) ; un appui ouvre la liste complète des jeux (retour aux systèmes par la pastille « Systèmes »). Le total de l'en-tête utilise le même calcul
- Message « Quoi de neuf ? » mis à jour (réapparaît une fois avec la tuile « Tous les jeux »)

### ⚡ Fluidité
- **Bibliothèque** : le décodage de la liste complète des jeux (plusieurs Mo) se fait hors du fil de l'interface (isolate), au chargement comme à la lecture de la copie hors ligne ; plus de ré-encodage JSON pour la copie hors ligne (la sortie brute est gardée) ; chargement lancé 1,5 s après la connexion
- Recherche globale : liste sans doublons mise en cache au lieu d'être recalculée à chaque lettre
- **Jeux épinglés** : l'état « en cours » n'est vérifié que quand l'onglet Connexion est affiché
- **Capture** : l'aperçu des screenshots ne se charge que quand l'onglet est ouvert

### 🐛 Corrigé
- Le message « Screenshot enregistré » (bouton « Voir ») se ferme tout seul après 4 s au lieu de rester affiché jusqu'à ce qu'on le glisse

---

## v3.31.0+61 — Décembre 2026

### ✨ Nouveauté
- **Message « Quoi de neuf ? »** au démarrage : liste des derniers ajouts (nouveau look, bibliothèque hors ligne, galerie des screenshots, filtres de la Bibliothèque, chiffres de l'Historique, jeux épinglés, succès cliquables). Case **« Ne plus afficher »** : le message ne revient plus jusqu'à la prochaine liste de nouveautés. Affiché avant la vérification de mise à jour

### 📝 Documentation
- README mis à jour (FR et EN) avec toutes les nouveautés v3.28 → v3.31

---

## v3.30.0+60 — Décembre 2026

### 🎨 Refonte visuelle de tous les onglets (cosmétique)
- **Commun** : même en-tête partout (titre, sous-titre, actions en boutons carrés), titres de section en petites majuscules, cartes à bordure fine, tuiles colorées par fonction, sélecteurs à boutons à la place des menus déroulants
- **Connexion** : carte d'état (machine, IP, version, température CPU, disque), jeux épinglés en vignettes colorées avec pastille « EN COURS », récents en cartes horizontales, formulaire SSH compacté
- **Pad virtuel** : pastille Actif / Inactif et bouton de connexion dans l'en-tête, sélecteur Clavier / Écran, manette toujours visible en bas (ABXY aux couleurs Xbox, gâchettes, Hotkey rouge), touches du clavier arrondies
- **Jeu en cours** : vitrine avec image et logo du jeu, infos en pastilles, grille de 6 actions (Succès, Manuel, Sauvegardes, Triche, Shaders, Arrêter), CPU / RAM en barres, scrap vidéo et screenshot en 2 boutons
- **Bibliothèque** : total dans l'en-tête, tuiles teintées par système avec le nombre de jeux dans un bandeau, filtres rapides (Tous, Favoris, Succès, Collections)
- **Historique** : 3 chiffres en haut (jeux des 7 derniers jours, temps de jeu, système le plus joué), parties groupées par période dans des cartes
- **Capture** : aperçu des derniers screenshots, gros bouton rond d'enregistrement sous ses réglages, qualité et audio en sélecteurs, bouton « Voir le dossier des captures » (ouvre /userdata/recordings)
- **Terminal** : commandes rapides en pastilles, invite verte, barre de saisie avec historique et envoi
- **Fichiers** : raccourcis vers les dossiers courants, fil d'Ariane dans une barre, icônes colorées par type, barre de sélection flottante
- **Système** : volume en grande carte, petites tuiles Alimentation et Jeu en cours, mode Performance en sélecteur (affiche le mode réel), logs en liste
- **Wine Tools / Foclabroc Tools** : outils rangés par groupes / grille 2 colonnes avec bouton Installer
- **Liens utiles** : carte de version en tête, liens groupés (Batocera, Communauté FR, Foclabroc avec YouTube et GitHub)
- **Mini jeux** : grandes affiches colorées avec le record de chaque jeu

---

## v3.29.0+59 — Décembre 2026

### ✨ Nouveauté
- **Bibliothèque hors ligne** : une copie de la bibliothèque (systèmes, jeux, infos, stats, logos) est gardée sur le téléphone et actualisée à chaque (re)connexion à Batocera, en une seule commande. Sans connexion, la Bibliothèque reste consultable (recherche, jeu au hasard, fiches avec temps de jeu, nombre de parties…) avec un bandeau « Hors ligne » et la date de la copie ; lancer, éditer, manuel, map, vidéo et succès sont grisés. Les jaquettes déjà vues restent affichées. Au retour de la connexion, tout repasse en direct

### 🛠️ Améliorations
- **Succès RetroAchievements** : toucher un succès ouvre directement sa page sur le site RA (la page du jeu si son identifiant n'est pas connu)

### 🐛 Corrigé
- **Jeux épinglés** : le jeu déjà lancé n'est plus fermé puis relancé. Sa tuile est grisée et marquée « En cours » (vérifié toutes les 5 s), et le lancement par chemin ignore un jeu qui tourne déjà

---

## v3.28.0+58 — Décembre 2026

### ✨ Nouveauté
- **Galerie des screenshots** (onglet Capture, bouton « Voir les screenshots », ou « Voir » juste après une capture) : les captures de `/userdata/screenshots` en grille, de la plus récente à la plus ancienne (miniatures générées sur Batocera pour aller vite). Plein écran avec balayage et zoom au doigt, partage (enregistrer dans la galerie du téléphone, envoyer…) et suppression sur Batocera

### 🛠️ Améliorations (Bibliothèque)
- Nombre de jeux par système plus gros et plus lisible
- Total des jeux dans une couleur plus douce (bleu clair au lieu du rouge)
- Recherche globale : les collections sont exclues, chaque jeu n'apparaît plus qu'une fois. Le total et le jeu au hasard ne comptent plus les collections non plus

### 🗑️ Retiré
- **Mes fichiers 1fichier** (Foclabroc Tools), ajouté en v3.27.0

---

## v3.27.0+57 — Décembre 2026

### ✨ Nouveauté
- **Mes fichiers 1fichier** (Foclabroc Tools) : liste ton dossier partagé 1fichier (recherche, sélection multiple, tailles), puis Batocera télécharge directement les fichiers choisis dans `/userdata/roms/<système>/` (système proposé d'après l'extension). File d'attente avec progression, arrêt possible, fichiers déjà présents ignorés, liste d'ES rafraîchie à la fin. Lien du dossier et clé API (compte Premium) enregistrés uniquement sur le téléphone

---

## v3.26.0+56 — Décembre 2026

### ✨ Nouveauté
- **Miroir de l'écran** (onglet Pad virtuel, bouton « Écran » à la place du clavier) : l'écran de Batocera s'affiche sur le téléphone en direct (1 à 8 images/s, qualité réglable, zoom au doigt), avec la manette virtuelle juste en dessous pour piloter ce qui s'affiche. Capture sans le flash de la capture d'écran (grim sous Wayland, ffmpeg sous Xorg, fbdump sinon) ; le flux s'arrête quand on quitte l'onglet

---

## v3.25.0+55 — Décembre 2026

### ✨ Nouveautés (Jeu en cours, jeux RetroArch)
- **Codes de triche** : liste des codes du jeu, chacun activable / désactivable en direct. Si le jeu n'a pas encore de codes, l'appli cherche dans la base `/userdata/cheats/cht`, prépare le fichier du jeu (tous les codes désactivés) et propose de relancer le jeu pour le charger. Refusé en mode hardcore
- **Shaders** : liste des shaders Batocera et perso compatibles avec le pilote vidéo, recherche, application immédiate pour la partie en cours, bouton activer / couper
- Les deux passent par les commandes réseau de RetroArch (bouton « Activer » si besoin, comme pour les sauvegardes d'état)

---

## v3.24.0+54 — Décembre 2026

### ✨ Nouveauté
- **Jeu en cours** : le bouton Arrêter propose aussi « Arrêter et éteindre Batocera » : le jeu est fermé proprement (sortie normale, puis arrêt forcé si besoin), puis Batocera s'éteint comme avec le bouton Éteindre de l'onglet Système

### 🐛 Corrections
- **Jeu en cours** : le bouton Manuel n'est allumé que si le fichier du manuel existe vraiment (avant : allumé dès que la balise était remplie, même fichier supprimé)
- **Médias (Jeu en cours et fiche du jeu)** : vérification commune et plus stricte (statut HTTP 200 + taille > 0, ou fichier non vide) pour manuel, carte et vidéo
- **Logos et images** : si le fichier d'une balise manque, la suivante est essayée (wheel → marquee, image → thumbnail) ; une page d'erreur « 404 » n'est plus prise pour une image dans Jeu en cours

---

## v3.23.0+53 — Décembre 2026

### ✨ Amélioration
- **Thème EmulationStation** : deux onglets
  - **Installés** : aperçus tirés du catalogue Batocera (le même que l'installateur de thèmes d'ES), l'aperçu local à défaut ; toucher un thème l'applique
  - **Catalogue** : les thèmes du catalogue Batocera avec capture et auteur ; fiche avec Installer / Réinstaller / Appliquer / Supprimer. L'installation se fait comme dans ES (archive GitHub de la branche par défaut, dans `/userdata/themes`), sur Batocera en arrière-plan, avec progression ; seuls les thèmes de `/userdata/themes` peuvent être supprimés, jamais le thème actuel
- **Historique des parties** : devient un onglet du menu latéral (section Jeux & médias, entre Bibliothèque et Capture) au lieu d'un bouton dans la Bibliothèque ; il se charge à chaque connexion

---

## v3.22.0+52 — Décembre 2026

### ✨ Amélioration
- **Jeux épinglés** : jusqu'à 4 jeux épinglés depuis leur fiche (icône punaise), lançables en un geste depuis l'écran Connexion (ferme le jeu en cours si besoin) ; appui long pour désépingler
- **Thème EmulationStation** (onglet Système) : liste des thèmes installés (avec aperçu quand le thème en fournit un) et application en un geste ; ES redémarre avec le nouveau thème (refusé pendant une partie)
- **Historique des parties** (bouton « Historique » dans la Bibliothèque) : derniers jeux lancés, tous systèmes confondus, regroupés par période (aujourd'hui, hier, cette semaine…), avec la date, le nombre de parties et le temps de jeu ; filtre par système, temps total, relance en un geste ou ouverture de la fiche du jeu
- **Succès RetroAchievements dans la Bibliothèque** : depuis la fiche d'un jeu, même non lancé, la progression et la liste des succès s'affichent dans l'appli (avant : ouvrait seulement le site)
- **Sauvegardes d'état** : chargement depuis l'appli aussi sur Batocera 43/44 (jeux RetroArch), de deux façons :
  - **relance sur la sauvegarde**, comme le menu de Batocera : la sauvegarde choisie est copiée en sauvegarde auto (l'ancienne gardée en `.bak`), le chargement auto est activé pour ce jeu le temps du lancement, puis le jeu est relancé dessus ;
  - **chargement instantané** sans relance, si les commandes réseau de RetroArch sont activées (bouton « Activer », effectif au prochain lancement d'un jeu).
  Refusé en mode hardcore ; émulateurs non RetroArch : lecture seule

---

## v3.21.0+51 — Décembre 2026

### ✨ Amélioration
- **Succès RetroAchievements** : plus besoin de saisir de clé API. L'appli utilise le compte déjà connecté sur Batocera (jeton de `batocera.conf`) ; la clé API web ne sert qu'en dernier recours

---

## v3.20.0+50 — Décembre 2026

### ✨ Nouveautés
- **Succès RetroAchievements dans « Jeu en cours »** : progression (débloqués / total, points, mode hardcore) et liste des succès avec leurs badges, directement dans l'appli. Source : EmulationStation s'il les fournit (versions récentes), sinon l'API web RetroAchievements avec ta clé API perso (à saisir une fois)
- **Sauvegardes d'état du jeu en cours** : slots et sauvegarde auto avec leur capture. Toucher un slot recharge le jeu depuis cette sauvegarde si EmulationStation le permet (versions récentes) ; sinon affichage en lecture seule
- **Mise à jour intégrée** : bouton « Installer » qui télécharge l'APK (avec progression) et ouvre l'installateur Android, sans passer par GitHub

### 🐛 Corrections (relecture complète du code)
- **Fichiers** : copier / couper-coller fonctionne enfin d'un dossier à l'autre (le presse-papiers restait bloqué dans le dossier d'origine)
- **Fichiers** : coller sur un élément du même nom demande confirmation ; renommer vers un nom existant est refusé (avant : écrasement silencieux)
- **Fichiers** : le message « collé(s) » n'annonce plus un succès quand la copie a échoué
- **Fichiers** : noms avec plusieurs espaces de suite correctement gérés ; un raccourci vers un fichier n'est plus pris pour un dossier
- **Wine Tools** : la conversion Wine → PC ne supprime plus la bouteille si la copie a échoué (risque de perte des sauvegardes)
- **Wine Tools** : décompression vérifiée par le code de retour (un disque plein passait pour un succès) ; confirmation avant d'écraser un dossier .wine existant
- **Wine Tools / Foclabroc Tools** : les noms avec accents (« Pokémon.pc ») ne sont plus déformés, les actions dessus fonctionnent
- **Médias** : logos et images trouvés pour les jeux avec « & » dans le nom
- **Métadonnées / scraps** : le bon jeu est modifié quand deux jeux de sous-dossiers différents ont le même nom de fichier
- **Scraps en attente** : plus supprimés après un échec ponctuel (réessayés, abandonnés après 3 jours)
- **Connexion** : canaux SSH de téléchargement correctement fermés (ils s'accumulaient à chaque image chargée)
- **Connexion** : la reconnexion automatique continue d'essayer (5 s, 10 s, 20 s puis 40 s) au lieu d'abandonner après un échec ; coupure réseau silencieuse détectée en 10 s
- **Jeu en cours** : temps de jeu et stats CPU/RAM mesurés seulement quand l'onglet est affiché (avant : jusqu'à 10 commandes SSH par seconde en arrière-plan)
- **RetroAchievements** : même règle qu'EmulationStation partout (Bibliothèque, fiche du jeu, Jeu en cours) : allumé seulement si l'identifiant RA est > 0 (avant : « 0 » allumait le bouton dans la fiche et Jeu en cours)

---

## v3.19.0+49 — Décembre 2026

### 🎨 Nouveau look
- Palette modernisée et **centralisée** (`lib/theme/app_theme.dart`) : fond noir bleuté plus profond, cartes à bordure fine, rouge plus vif, couleurs d'état harmonisées (succès / alerte / erreur)
- **Menu latéral** repensé : en-tête avec pastille de connexion, onglets groupés par section (Contrôle, Jeux & médias, Outils, Plus), indicateur d'onglet actif
- **Bannière de connexion** flottante, bouton menu redessiné, splash avec halos flous
- Thème global pour les dialogues, snackbars, champs de saisie (focus accentué), boutons, interrupteurs, menus, feuilles du bas, transitions de page

### 🐛 Corrections
- Infos système (hostname / IP / uptime / version) jamais affichées sur l'écran Connexion : la commande était cassée par une apostrophe
- Lancement d'un jeu dont le chemin contient `$`, `"` ou `` ` `` : chemin désormais correctement protégé
- Version EN : le pourcentage de téléchargement du gestionnaire de fichiers affichait le code au lieu de la valeur
- Plusieurs plantages possibles si on quittait un écran pendant une opération (garde `mounted` ajoutée sur 12 points)
- Retrait du listener de connexion fiabilisé à la fermeture de l'écran principal

### 🧹 Code
- API dépréciées migrées (`withOpacity` → `withValues`, `WillPopScope` → `PopScope`, `RadioGroup`, `activeThumbColor`…)
- Code mort supprimé (méthodes et variables jamais utilisées, un appel SSH inutile à l'ouverture d'un fichier)
- ~500 corrections de style automatiques (`const`, accolades…) : `flutter analyze` passe de 1841 à ~110 remarques, 0 erreur

---

## v3.18.0+48 — Octobre 2026

> Script Supabase **v13 à jour** requis (participation quotidienne) — relancer le script complet si ce n'est pas déjà fait.

### 🎨 Rétro Jump : style des pages
- 2 styles pour l'interface du jeu : **Futuriste** (étoiles, anneaux HUD, sol quadrillé qui défile, accent cyan) et **Disco** (boule à facettes, faisceaux colorés, piste de danse lumineuse, accent rose)
- Fond animé sur l'accueil et dans tous les panneaux (Boutique, Classements, Stats, Réglages), cartes et fenêtres aux couleurs du style
- Nouvelle section **Style des pages** dans la Boutique, **3 000 pièces** chacun (Classique reste gratuit)

### ✨ Rétro Jump : héros dorés
- Version **en or avec étincelles** de chaque héros, **15 000 pièces** (Boutique, sous la grille des héros)
- Visible par tous : classements, chat, fiche joueur, fantôme du défi, podium
- Interrupteur pour activer / désactiver la version dorée ; le pouvoir du héros ne change pas

### 🎡 Rétro Jump : roue de la fortune
- Roue **redessinée** : couronne dorée, ampoules qui clignotent, icônes des lots, pointeur et moyeu en relief
- Après **Récupérer**, la roue **reste ouverte** : le lot s'affiche et on peut retenter sa chance (payant) directement
- Nouveau bouton **Fermer**

### 🕹️ Rétro Jump : jeu
- **Plateformes verticales** qui montent et descendent
- **Son** au déclenchement du turbo (nouveau son natif `boost` dans `MainActivity.kt`)
- Le bouton principal devient **Jouer Solo**

### 🏅 Rétro Jump : classements
- **Médaille de participation chaque jour** à tous les joueurs du défi hors podium (remise à minuit), comptée dans le **Défi semaine** et cumulée dans le **Défi général**
- **Onglets, pseudo, compte à rebours et « Ton rang » fixes** en haut, seule la liste défile
- **Fiche joueur** réorganisée : section *Défi du jour* (jour, semaine 🥇🥈🥉✅, général 🏆, défis gagnés / joués, meilleur défi) et section *Solo* (record et semaine)

### 🧑 Rétro Jump : avatars
- Beaucoup plus de modèles : peau (16), visage (8), coiffure (28), couleur des cheveux (24), yeux (18), bouche (18), accessoire (22), fond (24)
- Rendu **en relief** (ombres et reflets)

### 🛠️ Rétro Jump : corrections et confort
- Le réglage **son / muet** est désormais conservé au relancement
- La pointe de la fusée de l'écran de démarrage n'est plus coupée
- Fenêtre **Nouveautés** au lancement (avec « Ne plus afficher ») à la place de l'explication des classements

### 📦 Rétro Jump autonome (v1.0.7 → v1.0.8)
- Mêmes nouveautés, plus les **notifications Android de classement** (un joueur te dépasse au Solo ou au Défi du jour) propres à l'appli autonome

---

## v3.17.0+47 — Octobre 2026

> ⚠️ Script Supabase **v13** à relancer.

### 🏆 Rétro Jump : classements
- **4 onglets** :
  - **Défi du jour** : chaque jour, **médailles** d'or, d'argent et de bronze aux 3 premiers (remises à minuit)
  - **Défi semaine** : classement aux médailles de la semaine ; chaque lundi à minuit, **coupes** d'or, d'argent et de bronze aux 3 premiers et **médaille de participation** aux autres joueurs
  - **Défi général** : toutes les récompenses depuis le début (coupes, puis médailles du jour, puis participation)
  - **Solo** : meilleur score des parties normales — la partie du jour n'y compte plus
- Coupes affichées à côté du pseudo, palmarès complet sur la fiche joueur
- **Compte à rebours** de fin du défi du jour et de la semaine dans le classement
- Accueil : **Record Solo** (synchronisé avec le serveur)
- Au lancement, **explication des nouveaux classements** (case « Ne plus afficher »)
- Partie du jour : le record affiché en jeu est ton meilleur score **du jour**

### 🎡 Rétro Jump : roue de la fortune
- Lots revus : **20 à 500 pièces**, **jackpot 1 000 pièces**, bouclier, turbo, départ 1000, rejouer offert et **objet surprise 🎁** (un héros, thème, musique ou traînée encore verrouillé, ou 1 000 pièces si tout est débloqué)
- Tour supplémentaire : **75 pièces**

### 🗄️ Serveur (Supabase) — v13
- Médailles du jour, coupes de la semaine, participation et classement général

### 📦 Rétro Jump autonome (v1.0.4)
- Mêmes nouveautés

---

## v3.16.0+46 — Octobre 2026

> ⚠️ Script Supabase **v12** à relancer.

### 🧑 Rétro Jump : avatars façon Mii
- **Créer son avatar** (Réglages → Avatar) : 8 catégories — peau (12), visage (6), coiffure (20), couleur des cheveux (16), yeux (12), bouche (12), accessoire (14), fond (16) — avec miniatures et bouton 🎲 Aléatoire
- Affiché dans le **classement**, le **chat**, la **fiche joueur** et le **podium** de l'écran de démarrage
- Le **héros utilisé pour le record** reste visible à côté du score

### 🎨 Rétro Jump : nouveaux contenus
- **4 thèmes réalistes** : Jungle, Plage, Ville la nuit, Canyon (950 à 1 100 pièces)
  - Jungle : singes qui se balancent de liane en liane, guirlandes et lianes pendantes
  - Ville la nuit : avion, montgolfières, hélicoptère avec projecteur, dirigeable à bandeau LED
- **4 héros avec pouvoir** (600 à 800 pièces) : Manette (bug écrasé = 6 pièces), Portable (logos comptés double), Fantôme (2ᵉ chance gratuite, hors partie du jour), Casque (+25 % d'XP)
- **4 musiques** : RPG Battle, 8-bit Console, Byte Blast, Game On (1 100 à 1 500 pièces)
- **16 nouveaux trophées** (68 au total) — l'avancement % tient compte des nouveaux objets

### 🌍 Rétro Jump : classement
- **Jusqu'à 500 joueurs** (« Voir plus ») et bouton **« Ma position »**
- **Heure de la dernière partie** de chaque joueur (classement et fiche)
- **Record battu** : au lancement, liste des joueurs qui t'ont dépassé depuis ta dernière visite

### ⚙️ Rétro Jump : réglages et confort
- **Intensité des vibrations** : Faible / Normal / Fort
- Nouveau record : le nom n'est plus demandé si un pseudo est déjà choisi
- Codes secrets utilisables **3 fois** chacun, résultat affiché dans une fenêtre

### 🗄️ Serveur (Supabase)
- v10 : heure de la dernière partie · v11 : « record battu » · v12 : avatars

---

## v3.15.0+45 — Octobre 2026

### 🛡️ Rétro Jump : jeu
- **Bouclier de 2 s en sortie de turbo** (bonus ou propulsion de départ) : bulle qui clignote, insensible aux bugs
- **Bouclier en réserve** — ramasser un bouclier alors qu'un autre est actif le met en réserve (1 au maximum) : bulle cyan en bas de l'écran, un appui l'active ; conservé en cas de Continue
- **Option Fantôme** (Réglages → Options) : afficher ou non le fantôme du n°1 dans la partie du jour
- **Sensibilité réglable** : **tactile** 70 à 130 % et **inclinaison** 50 à 200 % — incluses dans la sauvegarde

### 🎨 Rétro Jump : interface
- **Écran de démarrage** : ciel de nuit étoilé, titre « RÉTRO JUMP », « by foclabroc », héros qui rebondit sur une cartouche et **podium des 3 meilleurs scores**
- **Barre du bas** :
  - **Quêtes** (remplace Défis) : 3 onglets **Défis / Trophées / Collection**
  - **Messages** (remplace Collection) : le chat, avec pastille **NEW** ou **@** — le Classement revient à 3 onglets
- **Compte à rebours** sur la tuile Défis du jour jusqu'à minuit
- Titre de l'accueil remonté avec la signature **« by foclabroc »**

### 📦 Rétro Jump autonome (v1.0.2 / v1.0.3)
- Mêmes nouveautés, plus la **mise à jour intégrée** (APK téléchargé et installé depuis l'appli)

---

## v3.14.0+44 — Octobre 2026

### 🏆 Rétro Jump : progression
- **Niveau joueur (XP)** — chaque partie rapporte de l'XP : 1 XP pour 10 pts, +10 par partie, +25 par défi réussi, +30 pour la partie du jour
  - Niveaux 1 à 99 (courbe 50·L·(L−1)), **rang tous les 10 niveaux** : Débutant → Bronze → Argent → Or → Platine → Diamant → Maître → Légende
  - **Pièces offertes à chaque niveau** (20 × le niveau atteint)
  - Barre de niveau sur l'accueil (touche = page « Gagner de l'XP » + liste des rangs), encadré « +XP / Niveau X atteint ! » dans les résultats
  - Joueurs existants : XP de départ calculée d'après les stats à vie (points ÷ 10 + 10 par partie), sans pièces rétroactives
  - XP incluse dans la sauvegarde
- **52 trophées permanents** (bronze / argent / or) — parties, record, points cumulés, bugs, sauts, turbos, combo, pièces, sacs, logos, temps de jeu, niveau, albums, collection complète (héros, thèmes, musiques, traînées), séries de défis, **jours d'affilée**, parties du jour, **podium / 1ʳᵉ place du défi du jour**, premier message dans le chat, chutes
  - Récompense : **25 / 75 / 200 pièces** selon la médaille
  - Bouton **🏆 Trophées** dans l'en-tête de l'accueil (nombre débloqué), page avec progression de chaque trophée (débloqués en premier)
  - Trophées gagnés listés dans les résultats ; ceux gagnés hors partie (achat, chat) annoncés par une notification
  - Joueurs existants : trophées déjà mérités débloqués d'office, sans pièces
  - Nouvelles stats suivies : parties du jour, série de jours joués, podium / victoire du défi du jour, messages envoyés

### 🌍 Rétro Jump : en ligne
- **Chat** (4ᵉ onglet du Classement) — 200 derniers messages gardés, rafraîchi toutes les 8 s tant que l'onglet est ouvert, pastille « nouveau message » sur la tuile Classement
  - Filtre FR/EN côté serveur : gros mots (même déguisés : c0nn4rd, majuscules, lettres doublées), liens et numéros de téléphone masqués ; 120 caractères, 1 message / 10 s
  - **Appui long = signaler** : message masqué pour soi tout de suite, pour tous au 3ᵉ signalement ; bannissement d'un appareil depuis Supabase (requêtes de modération en fin de fichier SQL)
  - Liste des mots filtrés dans la table `jump_chat_words`, modifiable sans mettre l'appli à jour
- **Mentions @pseudo** — suggestions de pseudos en tapant `@`, mentions colorées (la sienne en doré), message qui te cite encadré, notification « 💬 X t'a mentionné dans le chat » au lancement
- **Fiche joueur** — touche un joueur (classement, page de la partie du jour, chat) : héros, niveau et rang, pièces, avancement, record et rangs (général, semaine, jour), défis joués / gagnés / meilleur défi, toutes les stats de jeu, collection et trophées, date d'inscription ; bouton « Mentionner » depuis le chat
- **Avancement %** de chaque joueur dans le classement (📦) : **40 % boutique + 30 % albums + 30 % trophées**
- **Pastille de niveau** devant chaque pseudo (classement, chat, fiche)

### 🎨 Rétro Jump : interface
- **Accueil fixe**, sans défilement : la scène du héros s'adapte à la place disponible
- Bouton **Jouer** fixé au-dessus de la barre du bas (plus jamais masqué)
- En-tête : **Pièces · Trophées · Stats · Son**, avec leur nom sous chaque bouton
- **Règles du jeu** complétées (météo, partie du jour, fantôme, classements, niveau, trophées, avancement, chat, sauvegarde)
- Correctif : une feuille ouverte depuis une autre (ex. Défis → Trophées) perdait son contexte à la fermeture de la première

### 🗄️ Serveur (Supabase) — `supabase_retro_jump.sql` (v9) à relancer
- v5 : colonne `progress` + fonction `set_jump_profile` (pièces + avancement)
- v6 : tables `jump_chat`, `jump_chat_reports`, `jump_chat_bans`, `jump_chat_words` + fonctions `send_jump_chat` / `report_jump_chat` / `jump_chat_filter`
- v7 : colonne `stats` + fonctions `set_jump_stats` / `jump_player_card` (fiche joueur), index sur `pid`
- v8 : colonne `level` (joueurs, scores, chat)
- v9 : clés `trophies` / `trophies_n` dans les stats publiques

### 📦 Rétro Jump autonome (v1.0.1)
- Mêmes nouveautés ; version affichée dans les Réglages + bouton « Vérifier les mises à jour » ; nouvelle icône (thème Nuit, titre « RÉTRO JUMP »)

---

## v3.13.0+43 — Octobre 2026

### 🌦️ Rétro Jump : gameplay
- **Météo dynamique** — un événement vers 1 100, 2 100, 3 100… pts, pendant 18 s, annoncé par une bannière et affiché sous le score :
  - 💨 **Vent** : pousse le héros à gauche ou à droite par rafales
  - 🌧️ **Pluie** : sol glissant (accélération et freinage réduits)
  - ⛈️ **Orage** : ciel sombre, éclairs avec flash, 3 pièces qui tombent du ciel à chaque éclair (partie normale)
  - 🌫️ **Brouillard** : visibilité réduite autour du héros
  - En partie du jour, même suite de météos pour tous (générateur à graine dédié, parcours inchangé)
- **Fantôme du n°1** (partie du jour) — le meilleur joueur du jour grimpe en même temps que toi (héros translucide + pseudo). Trajet enregistré tous les 0,1 s et envoyé seulement en cas de nouveau meilleur score du jour ; le serveur ne garde que le trajet du meilleur score

### 🎨 Rétro Jump : personnalisation
- **5 nouveaux thèmes** :
  - 🌙 **Nuit** : étoiles qui scintillent, lune, étoile filante, teinte bleutée
  - 🔄 **Négatif** : couleurs inversées
  - 💚 **Matrix** : vert phosphore + pluie de code
  - 🌄 **Réaliste** : décor entièrement redessiné — ciel qui change avec l'altitude (jour → coucher de soleil → espace étoilé), soleil et rayons, montagnes enneigées, nuages en parallaxe, prairie ; planches de bois, poutres d'acier, bois pourri, ressorts chromés, ombres portées, pièces en or
  - ❄️ **Tour gelée** : tour de château en pierres taillées, neige posée sur les pierres, meurtrières éclairées, corniches avec congères et stalactites, dalles enneigées, blocs de glace, neige qui tombe sur 3 plans
- **Thème « Rouge » retiré** — numérotation des thèmes migrée automatiquement (thèmes débloqués et sélection conservés), **350 pièces remboursées** aux joueurs qui l'avaient acheté
- **Traînées de saut** (nouvelle section de la Boutique) : Arc-en-ciel, Étincelles, Pixels, Flammes, Bulles (150 à 350 pièces)
- **4 nouvelles musiques** à débloquer : 8-bit Retro (600), Mountain (700), Video Game (800), Pixel Fight (1 000) — 7 morceaux au total, section Musique sur 2 lignes
- **Boutique** : nom des objets toujours affiché, même verrouillés (grisé, avec le prix en dessous)

### 🌍 Classement en ligne
- **Classement de la semaine** — 3 onglets **Défi journalier / Semaine / Général** ; remise à zéro chaque lundi (« fin dans X j ») ; alimenté côté serveur par chaque partie normale (anciennes versions comprises)
- **Pièces des joueurs** affichées sous chaque pseudo dans le classement
- **Sauvegarde = identité en ligne** — le fichier de sauvegarde emporte aussi l'identifiant en ligne : en le chargeant (autre téléphone, réinstallation, ou application Rétro Jump autonome), on retrouve son pseudo et ses scores
- Accueil : tuiles réduites à leur titre, **« Défis du jour »** et **« Classement »**

### 🗄️ Serveur (Supabase) — `supabase_retro_jump.sql` à relancer
- Mode `week` (contrainte + rang hebdomadaire), colonne `coins` + fonction `set_jump_coins`, table `jump_ghosts` + fonctions `submit_jump_ghost` / `jump_top_ghost`

### 📦 Fichiers
- Nouveaux assets : `assets/game/game_music_4.ogg` à `game_music_7.ogg`
- `MainActivity.kt` : liste des musiques étendue (index 3 à 6)
- Application **Rétro Jump autonome** (projet séparé `retro_jump`, APK bilingue FR/EN selon la langue du téléphone, même classement)

---

## v3.12.0+42 — Octobre 2026

### 🌍 Rétro Jump : classement en ligne
- **Classement en ligne** via Supabase (nouveau `lib/services/leaderboard_service.dart`, API REST sans dépendance supplémentaire) : onglets **Aujourd'hui** / **Tous temps**, top 50 avec médailles et héros, rang du joueur mis en évidence
- **Sans compte** : identifiant secret généré par téléphone, pseudo automatique (`Joueur-XXXX`) modifiable ; le nom saisi au record devient le pseudo
- **Pseudos uniques** (majuscules / espaces ignorés) : pseudo déjà pris refusé, suffixe automatique (`Mario2`) pour un nouveau joueur ; table `jump_players`
- **Sécurité côté serveur** (`supabase_retro_jump.sql`) : écriture uniquement via fonctions signées (SHA-256 salé), contrôle de cohérence score / durée de partie, identifiant du téléphone jamais exposé (colonnes publiques limitées), accès réservé au rôle `anon`
- **Hors ligne** : scores mis en file d'attente et renvoyés automatiquement ; rang affiché sur l'écran de résultats (et sur l'image partagée)
- **Lignes des autres joueurs dans le parcours** — top 20 (classement du jour en Partie du jour, tous temps en partie normale) : ligne épaisse lumineuse or / argent / bronze / bleu avec rang, pseudo et score ; bannière « TU DÉPASSES … ! » au passage

### 📅 Rétro Jump : Partie du jour
- **Même parcours pour tous** chaque jour (générateur à graine `SeededRandom` mulberry32, identique sur tous les téléphones), nouveau parcours à minuit, **rejouable à volonté** (seul le meilleur score compte)
- **Sans bonus de départ, sans continue, sans pièces** : ni pièces, ni sacs, ni pièces sur les bugs ; aimant et ×2 remplacés par super saut / ralenti
- **Page dédiée** : règles, meilleur score et rang du jour, choix **Héros / Décor / Musique** (menus limités aux éléments débloqués), bouton « Jouer la partie du jour », scores du jour
- Meilleur score et rang du jour mémorisés localement

### ✨ Rétro Jump : accueil
- **Tuiles « Partie du jour » et « Classement »** sous le record (même gabarit, rang mondial et du jour affichés), point rouge si la partie du jour n'a pas encore été jouée
- Bouton **✏️ Personnaliser** sur la scène du héros (ouvre la boutique)
- **La roue s'ouvre automatiquement** à l'ouverture du jeu si le tour gratuit du jour n'a pas été joué
- Accueil compacté (héros plus petit, bouton Jouer réduit) : tout tient sans défiler

### 📦 Fichiers
- Nouveau : `lib/services/leaderboard_service.dart`, `supabase_retro_jump.sql` (à exécuter dans Supabase → SQL Editor)

---

## v3.11.0+41 — Octobre 2026

### 🎮 Nouveau mini-jeu : Rétro Jump
Jeu de saut vertical façon « doodle jump » rétro, ajouté comme 3e carte de l'onglet **Mini jeux** (nouveau `jump_screen.dart`).

- **Gameplay** — déplacement tactile (gauche/droite de l'écran) ou **inclinaison du téléphone** (option, via `sensors_plus`, zone morte + lissage), passage d'un bord à l'autre. Cartouches normales, mobiles, fissurées (se cassent), ressorts, turbo invincible, bouclier, bugs à écraser
- **Décors** — mur de tour en briques qui change tous les 400 pts (Château, Donjon, Temple, Glace, Volcan, Cyber, Espace, en boucle) : parallaxe, corniches entre paliers, torches, lave, néons, planète… Ligne du record affichée dans le parcours
- **Objets à ramasser** — pièces, **sac de 15 pièces** (~tous les 250 pts), **logos de consoles** à collectionner, **bonus en partie** (~tous les 350 pts) : 🧲 aimant, ×2 pièces, ⏫ super saut (5 rebonds), ⏳ ralenti
- **Combo** — chaque cartouche plus haute que la précédente fait monter le combo : pièces ×2 dès 5 sauts, ×3 dès 10… jusqu'à ×5. Affichage en jeu + meilleur combo dans les résultats
- **Continuer** après une chute ou un bug pour 20 pièces (1 fois par partie), avec cartouche de secours et invulnérabilité
- **12 héros à débloquer** (Robot, Joystick, Borne, Jeton, Cartouche, Disquette, CD, Cassette, Télé, Souris, Chat, Fusée), animés, chacun avec un **petit pouvoir** (vitesse, continue moins cher, sacs plus riches, aimant permanent, bouclier au départ, saut plus haut, turbo plus long…)
- **8 thèmes visuels** — Classique, Néon, Pocket, Sépia, CRT (scanlines), Synthwave, Rouge, **Disco** (boule à facettes, faisceaux, reflets, cartouches qui changent de couleur)
- **3 musiques** (Disco Funk offerte, Shop, Good Morning) + muet ; musique dès l'ouverture du jeu, en pause hors de l'onglet et en arrière-plan
- **Bonus de départ achetables** (cumulables) : départ propulsé à 500 / 1 000 pts, bouclier, turbo
- **Roue de la fortune** — 1 tour gratuit par jour puis 25 pièces le tour ; gains : pièces, bonus de départ offerts, « rejouer » gratuit
- **Défis par séries** — 8 défis qui se renouvellent avec des objectifs et récompenses plus élevés, bonus de série
- **Collection par albums** — 16 logos par album (3 prises chacun, puis plus dans les albums suivants), 2 séries de logos en alternance, **cadeau de 500 pièces** par album complété
- **Statistiques à vie** — parties, points cumulés, moyenne, sauts, meilleur combo, pièces, sacs, bugs, turbos, logos, continues, chutes, temps de jeu
- **Codes secrets** (5 appuis sur le titre) — codes stockés uniquement sous forme d'empreinte SHA-256 salée, introuvables dans le source
- **Sauvegarde / chargement / reset** de la progression — fichier JSON signé (anti-modification), dossier et fichier choisis via le picker in-app, partage Android en secours
- **Accueil « console »** — héros animé sur une scène aux couleurs du thème, bonus et bouton Jouer, barre du bas (Boutique, Défis, Collection, Roue, Réglages) ouvrant des panneaux ; fiches de déblocage toujours consultables (bouton grisé si pas assez de pièces)
- Vibrations (option), écran de résultats compact, partage du score en image, saisie du nom au record

### 🔊 Sons et musique (mini-jeux)
- **Effets chiptune générés** côté Android (`MainActivity.kt`, objet `ChipSynth`) et joués via `SoundPool` (faible latence, plusieurs à la fois) : saut, ressort, pièce, bug écrasé, turbo, bouclier, coup encaissé, cartouche cassée, logo, palier, continue
- **Musique de fond** en boucle via `MediaPlayer` à partir de fichiers `.ogg` (`assets/game/game_music*.ogg`), pause automatique quand l'app passe en arrière-plan
- `QuizAudio` : nouvelles méthodes `sfx()`, `musicStart/Stop/Pause/Resume()`, réglage musique mémorisé ; couper le son coupe aussi la musique

### 🧱 Breakout
- Règles du jeu repliables, accueil compacté, écran de résultats compacté
- Musique de fond (Disco Funk) et bouton musique dans l'en-tête
- Bouton « Sauvegarder » du record qui passait sur deux lignes : corrigé

### ✨ Améliorations
- **Bannière « Connexion perdue »** placée sous le contenu (ne masque plus les boutons), masquée dans l'onglet Mini jeux et pendant la saisie au clavier, fermable avec une croix
- Musique des mini-jeux mise en pause quand on change d'onglet, reprise au retour
- **Script `check_fr_en.py`** — contrôle de symétrie FR/EN (fichiers présents des deux côtés, logique identique, textes français restés dans l'EN, cohérence des versions)

### 🐛 Correctifs
- **Strings FR résiduelles dans la version EN** — 13 textes traduits (connexion, capture, Foclabroc Tools, lancement de jeu, jeu inconnu, fichier vide…)
- Jeux : dessin qui débordait sous la barre d'état et sous la barre de navigation Android (`ClipRect` + marge système garantie) ; titre et score masqués par le bouton menu
- `game_detail_screen` EN aligné sur la structure FR (le contrôle FR/EN est désormais à 100 %)

### 📦 Dépendances / fichiers
- `sensors_plus` (inclinaison du téléphone)
- Nouveaux assets : `assets/game/game_music.ogg`, `game_music_2.ogg`, `game_music_3.ogg`

---

## v3.10.0+40 — Septembre 2026

### ✨ Nouvelles fonctionnalités
- **Transferts parallèles** — envoi ET téléchargement (dossiers comme fichiers simples) en **6 transferts simultanés**, chaque worker réutilisant son propre canal SFTP pour tous ses fichiers. Gain net sur les dossiers contenant beaucoup de petits fichiers. Si Batocera refuse un canal (limite `MaxSessions`), le transfert continue avec moins de workers
  - Dialog de progression simplifié : compteur « Terminés x/y », nom du fichier en cours et **barre globale unique** (progression en octets pour l'envoi)
  - Annulation : attente de l'arrêt de tous les workers avant le rollback, suppression groupée des fichiers partiels et déjà transférés
  - Tous les `mkdir -p` distants créés en amont, par lots de 50 en une seule commande
- **Envoi de fichiers simples = même moteur que l'envoi de dossier** — nouvelle méthode commune `_runUpload()` : même dialog, parallélisme, bouton Annuler avec rollback et raison du 1er échec. Remplace l'ancienne barre inline dans l'en-tête. En mode fichiers simples, aucun dossier n'est créé ni supprimé à l'annulation
- **Terminal SSH : menus Commandes / Historique**
  - Menu déroulant **Commandes** (gauche) : Espace disque, Température, Adresse IP, Infos système (`batocera-info`), Version Batocera, `/boot` en écriture (`mount -o remount,rw /boot`), Sauvegarder overlay (`batocera-save-overlay`)
  - **Confirmation** avant les commandes sensibles (remount `/boot`, save-overlay) avec avertissement + commande affichée ; icône orange dans le menu. Champ `warn` dans `_quickCmds`
  - Menu déroulant **Historique** (droite) : 20 dernières commandes, sans doublon, un choix remet la commande dans le champ. Entrée « Effacer l'historique »
  - **Historique persistant** via `SharedPreferences` (clé `ssh_terminal_history`, 50 commandes max) — conservé après fermeture de l'appli
- **Liste des jeux : icônes manuel/map uniquement si le fichier existe** — un script Python unique côté Batocera lit le(s) `gamelist.xml`, résout les chemins `<manual>`/`<map>` (`./`, `~/`) et ne garde que les fichiers présents (taille > 0). Gère les **collections** (mario, pokemon…) en lisant le gamelist du vrai système de chaque jeu (déduit de `/userdata/roms/<système>/`). Règle stricte : pas de fichier vérifié → pas d'icône
- **Onglet « Mini jeux »** — Quiz Rétro et Breakout regroupés dans un nouvel onglet placé en dernier dans le menu (nouveau `mini_games_screen.dart`). Deux cartes ouvrant chaque jeu dans le Navigator de l'onglet : le bouton retour Android (ou re-sélectionner « Mini jeux » dans le menu) ramène à la liste. Le menu passe de 13 à 12 entrées (Liens utiles en index 10, Mini jeux en 11)
- **Erreur explicite en fin d'envoi** — la notification indique la raison du 1er échec (ex. « lecture refusée par Android (activer « Accès à tous les fichiers ») »)

### 📱 Android
- **Permission `MANAGE_EXTERNAL_STORAGE`** (« Accès à tous les fichiers ») ajoutée au manifest et demandée une fois par lancement par le picker in-app. Sans elle, Android 11+ ne laisse lire que les médias : ROMs, sauvegardes, `.romfs`… échouaient en `Permission denied` à l'envoi

### 🐛 Correctifs
- **Éditeur de texte : fichiers corrompus à l'enregistrement** — le contenu passait par un heredoc shell dans `bash -l -c '…'` : les `$VAR` étaient remplacées, les `$(…)` **exécutés**, les `\\` réduits, et les chemins avec espaces cassés. Écriture désormais directe via SFTP (`writeFileBytes()`), octets à l'identique, droits du fichier préservés
- **Éditeur de texte : fichier vidé** — une lecture en échec (fichier non-UTF8…) ouvrait un éditeur vide qui effaçait le fichier à l'enregistrement. Lecture tolérante (`allowMalformed`) et éditeur non ouvert si la lecture échoue
- **Saturation mémoire sur les gros envois** — le fichier entier finissait en RAM (disque plus rapide que le réseau), risque de plantage sur les ISO, multiplié par le parallélisme. Contre-pression ajoutée : la lecture attend que le writer SFTP reprenne
- **Annulation d'envoi : suppression possible d'un dossier existant** — si la vérification d'existence du dossier distant échouait, il était considéré comme nouveau et supprimé (`rm -rf`) à l'annulation. Il est maintenant considéré existant sauf réponse explicite contraire
- **Boutons Manuel/Map/Vidéo grisés à tort (fiche jeu)** — la vérification de v3.8 passait des chemins entre apostrophes dans l'enveloppe `bash -l -c '…'` et échouait dès qu'un nom contenait un espace ou des parenthèses. Exécution directe via le client SSH
- **Gestionnaire de fichiers : noms avec apostrophe** (`Link's Awakening`…) — lister, renommer, déplacer, copier, supprimer et télécharger échouaient silencieusement. Nouvelle fonction `_shq()` d'échappement adaptée à l'enveloppe `bash -l -c`
- **Bouton retour du gestionnaire de fichiers enregistré sur le mauvais onglet** — `TabBackHandler.register(5, …)` pointait sur le Terminal SSH (index 5) au lieu de Fichiers (index 6), reste du décalage des index lors de l'ajout du Pad virtuel. Dans le Terminal, le retour remontait le dossier du gestionnaire en arrière-plan ; dans Fichiers, le retour ne désélectionnait pas. Corrigé en index 6
- **Nombre d'onglets codé en dur** (`List.generate(13, …)` pour les Navigators et la pile d'onglets `Offstage`) — remplacé par `_tabs.length`
- **Terminal : commandes contenant une apostrophe** (`awk '{…}'`, `echo 'texte'`) cassées par l'enveloppe `bash -c '…'` — échappement ajouté
- **Canal SFTP jamais fermé** — `uploadFileFromPath()` et `downloadFileToDisk()` laissaient un canal ouvert par fichier transféré. Fermeture systématique, fichiers local/distant fermés même en cas d'annulation ou d'erreur
- **Exception non gérée dans les logs** à l'envoi d'un fichier illisible (`openRead()`) — lecture via `RandomAccessFile`, erreur propre et plus de fichier vide créé côté Batocera
- **Téléchargement : taille lue via le canal SFTP du worker** au lieu d'une commande `stat` par fichier (évite de dépasser la limite de canaux SSH)
- **`app_state` : `catchError` sans valeur de retour** au passage en arrière-plan (avertissement `flutter analyze`)
- **Strings FR résiduelles dans le picker EN** — ~15 textes traduits (« Choisir ce dossier », « Stockage interne », messages de permission…). Titre « Choisir un dossier » en mode sélection de dossier (FR et EN)

---

## v3.9.0+39 — Septembre 2026

### ✨ Nouvelles fonctionnalités
- **Envoi de dossier complet** vers Batocera depuis le gestionnaire de fichiers — même logique que le téléchargement de dossier (v3.8), pour le sens inverse : listing récursif local (`FileSystemEntity.typeSync`, pas `entity is File` — évite le même piège symlink que pour le picker), confirmation avec récap (nb fichiers + taille totale estimée), double barre de progression (fichier + globale), `mkdir -p` créé à la volée côté distant, bouton **Annuler** avec **rollback complet côté Batocera** (suppression SSH des fichiers déjà envoyés + fichier partiel + dossiers distants créés)
- **Mode sélection de dossier dans le picker in-app** — nouveau paramètre `pickFolderMode` sur `InAppFilePicker` : navigation classique jusqu'au dossier voulu, fichiers visibles pour se repérer mais non sélectionnables, bouton "Choisir ce dossier" dans l'AppBar dès qu'on est entré dans un dossier. Nouvelle classe `InAppFolderPickerResult`

### 🧹 Nettoyage
- `_DownloadCancelledException` renommée en `_TransferCancelledException` (désormais partagée entre téléchargement et envoi de dossier)

---

## v3.8.0+38 — Septembre 2026

### 🐛 Correctifs
- **Boutons Manuel/Map/Vidéo allumés à tort** — l'API ES expose toujours une route pour ces médias même si le fichier n'existe pas côté Batocera, donc le bouton s'allumait puis échouait au clic ("Impossible de charger le fichier"). Branchement de `_checkMediaAvailability()` (déjà écrite côté FR mais jamais appelée) sur `hasManual`/`hasMap`/`hasVideo` ; portage complet de la méthode côté EN où elle était totalement absente

### ✨ Nouvelles fonctionnalités
- **Téléchargement de dossier complet** dans le gestionnaire de fichiers — sélection multiple fichiers + dossiers, listing récursif via `find -exec stat -c "%s %n"` (compatible BusyBox, `find -printf` non supporté), confirmation avec récap (nb fichiers + taille totale estimée), double barre de progression (fichier en cours + globale, largeur de dialog fixe pour éviter tout clignotement), bouton **Annuler** avec confirmation et **rollback complet** (fichier partiel + fichiers déjà téléchargés + dossiers vides créés supprimés, avec filet de sécurité sur les dossiers top-level fraîchement créés)
  - Sortie de la commande SSH encadrée par deux marqueurs uniques pour l'isoler de toute pollution (bannière système Batocera mélangée au stdout sur certaines configs)
  - Sélection automatiquement vidée en fin de transfert

---

## v3.7.0+37 — Septembre 2026

### ✨ Améliorations
- **Recherche en ligne des médias** — bouton loupe 🔍 par cadre dans Éditer médias. Ouvre Google Images dans le navigateur système avec une requête ciblée (nom du jeu + type : `logo` / `box art` / `screenshot`). L'utilisateur télécharge puis importe via le bouton upload

### 🐛 Correctifs
- **Édition médias/métadonnées depuis une collection** — les jeux ouverts depuis une collection (2 joueurs, favoris, collections thématiques…) affichaient "No image" et ne trouvaient pas leurs balises, faute de `gamelist.xml` propre à la collection. Nouvelle méthode `_resolveSystemName()` qui résout le vrai système : extraction depuis le `path` `/userdata/roms/<system>/...`, fallback sur `systemName` (API ES), puis `_systemName` (app). Utilisée dans `_editMedia()` et `_editMetadata()`

---

## v3.6.0+36 — Septembre 2026

### ✨ Améliorations
- **Boutons médias/RA toujours affichés** — Manuel, Map, Vidéo et RetroAchievements restent visibles dans la fiche jeu même quand la ressource est absente. Ils apparaissent grisés et affichent un message ("… non disponible") au tap au lieu de disparaître
- **Temps de jeu dans la fiche détail** — nouveau chip ⏱️ affichant le temps de jeu (`gametime`) formaté de façon lisible (`< 1 min`, `X min`, `Xh Ymin`). Masqué si le temps est nul

---

## v3.5.0+35 — Mai 2026

### ✨ Améliorations
- **Ajouts pad/clavier virtuel** — clavier et manette virtuel connectable dans onglet "pad virtuel"

---

## v3.3.0+34 — Mai 2026

### 🐛 Correctifs
- **Picker in-app : fichiers invisibles** — ajout des permissions Android runtime (`permission_handler ^11.3.0`). Demande `photos`/`videos`/`audio` sur API 33+ ou `storage` sur < 33. Écran dédié si permission refusée/permanente avec bouton "Ouvrir paramètres"
- **Picker in-app : permission toujours refusée** — fix du bug où `Permission.storage` retournait `permanentlyDenied` sur Android 13+ même si les permissions media étaient accordées (logique séparée API 33+ vs < 33)
- **Logo absent sur certains jeux (ex: Doom 3)** — ajout du parsing `marquee` depuis l'API ES + fallback automatique `wheel` → `marquee` dans `_reloadImages()`
- **Scrap screenshot : balise `<screenshot>` orpheline** — le scrap auto n'écrit plus que la balise `<image>` (fichier nommé `-image.png`). La confirmation ne se déclenche que si `<image>` existe, un `<screenshot>` orphelin n'est plus bloquant
- **Edit media/métadonnées : tags partiellement écrits** — `tagsJson` passé en base64 dans le script Python au lieu d'un argument shell (élimine les problèmes de quoting avec apostrophes, parenthèses, caractères spéciaux dans les noms de jeu)
- **Edit media/métadonnées : playtime écrasé** — séquence `reloadEs` (flush playtime mémoire → disque) → 1s pause → `writeMetadata` → `reloadEs` dans `_editMedia()` ET `_editMetadata()`
- **Téléchargement mise à jour en double/triple** — le bouton ouvre maintenant la page release GitHub au lieu du téléchargement direct APK
- **Lecteur audio dans Fichiers** — ajout de `_isAudio()` dans `_isOpenable()` + option "Lire l'audio" / "Play audio" dans le menu fichier
- **Fichiers .log : "Binary file — preview not available"** — skip du check `file | grep text` pour les extensions texte connues (BusyBox mal-identifie certains .log)
- **Picker in-app / vue texte / éditeur : contenu caché derrière navbar Android** — padding bottom dynamique via `MediaQuery.of(context).padding.bottom`
- **Strings FR résiduelles dans version EN** — correction de 6+ strings ("Erreur", "Remplacer", "Logo indisponible", "Image indisponible", "Erreur PDF", etc.)

### ✨ Améliorations
- **Picker in-app étendu** — 12 raccourcis (Stockage interne, Pictures, DCIM, Downloads, Documents, Movies, Music, Podcasts, Ringtones, Notifications, Alarms, Android/media) + détection dynamique des cartes SD + filtrage par existence
- **Suppression du dialog Source (Basique/Externe)** — ouverture directe du picker in-app dans Edit media et Fichiers
- **Tous les fichiers texte éditables** — `.log` ajouté à `_editableExts`
- **Menu fichier simplifié** — suppression de "Open on phone" / "Ouvrir sur le téléphone" (redondant avec Download), ajout "View content" pour tous les fichiers texte
- **AndroidManifest** — ajout `READ_MEDIA_AUDIO`

### 🗑️ Retraits
- Import et usage de `file_picker` supprimés (remplacé par le picker in-app)

---

## v3.3.0+33 — Mai 2026

### ✨ Nouvelles fonctionnalités
- **Édition des médias** — bouton "Éditer médias" dans game_detail_screen. Dialog avec 3 cadres (Logo / Jaquette / Image), preview existante, upload 📤, suppression 🗑️ avec confirmation, undo ↶. Logique majorité système pour wheel/marquee. Convention Batocera native pour les systèmes vierges
- **Lecteur audio in-app dans Fichiers** — détection auto .mp3/.wav/.ogg/.flac/.m4a/.opus/.aac, lecteur plein écran avec pochette, slider seek, ±10s, play/pause. Réutilise `VideoPlayerController`
- **Retry SSH automatique sur upload** — méthode `ensureConnected()` dans app_state.dart, 2 tentatives par fichier avec reconnexion silencieuse
- **Dialog "Source du fichier"** — choix entre picker Basique (in-app) et Externe (FilePicker système) pour contourner la duplication MIUI
- **Bouton refresh dans game_detail** — 🔄 dans l'AppBar, invalide le cache local MD5 + reload images
- **Service MediaService** — `findExistingMedia`, `detectMediaDir`, `detectLogoTag`, `ensureRemoteDir`, `deleteRemoteFile`

### 📦 Dépendances
- Ajout `permission_handler: ^11.3.0` (préparé mais pas encore utilisé)

---

## v3.2.0 — Avril/Mai 2026

### ✨ Nouvelles fonctionnalités
- **Édition des métadonnées** — bouton "Éditer métadonnées" dans game_detail_screen, 12 champs éditables (genre, langue multi-select, région radio, note, date, favori, développeur, éditeur, joueurs, description, nom)
- **Picker Genre** — 20 genres rétro alphabétiques + saisie manuelle, sortie séparée par virgules
- **Picker Langue** — CheckboxListTile multi-select avec mutex sur codes partagés (USA/UK = en, PT/BR = pt)
- **Picker Région** — RadioListTile single-select, 14 régions ScreenScraper
- **Service MetadataService** — lecture/écriture gamelist.xml via script Python embarqué

### 🐛 Correctifs
- `<favorite>false</favorite>` → suppression de la balise (Batocera/ES traite l'absence comme non-favori)
- Groupage pending + métadonnées : reload ES (flush) + delay 1s + applyPendingNoReload + writeMetadata + reload final

---

## v3.1.0+31 — Avril 2026

### ✨ Nouvelles fonctionnalités
- **Vérification automatique des mises à jour** — nouveau service `update_check_service.dart`, vérifie via API GitHub `releases/tags/release` au démarrage. Dialog modal si nouvelle version, silencieux si à jour
- **Pattern APK** : `foclabroc.remote.V<X.Y>.<FR|EN>.apk`

### 🧹 Nettoyage
- Code mort supprimé dans running_game_screen.dart : `_updateGamelistVideo`, `_reloadEsGamelist`, `_updateGamelistImages` (−99 lignes/variante)
- 32 strings UI traduites FR→EN dans running_game_screen.dart
- "Mo" → "MB" dans la version EN

---

## v2.9.0 — Avril 2026

### ✨ Nouvelles fonctionnalités
- **Scrap auto en jeu** :
  - **Vidéo auto 30s** — capture 30 secondes de gameplay, sauvegarde dans `media/videos` du système
  - **Screenshot auto** — capture et sauvegarde dans `media/screenshots`
  - Détection auto de la convention de nommage (`media/videos` vs `videos`)
  - Si vidéo/image existe déjà → proposition de remplacement
- **Système Pending Scrap** — sauvegarde différée des balises XML :
  - Médias sauvegardés immédiatement, balises stockées dans `/userdata/system/configs/foclabroc-remote/pending/`
  - Auto-finalisation à la sortie du jeu (double `reloadgames`)
  - Persistance au reboot
  - Dialog au démarrage si pending en attente
- **Stats CPU/RAM en temps réel** dans Jeu en cours (température, usage, mémoire)
- **Infos développeur et genre** dans Jeu en cours

---

## v2.7.0+27 — Mars/Avril 2026

### ✨ Nouvelles fonctionnalités
- **Wine Tools** (onglet complet) :
  - .PC Converter (.pc → .wine avec compression optionnelle)
  - Decompressor (.wtgz/.wsquashfs → .wine)
  - Compressor (.wine → .wtgz/.wsquashfs)
  - Téléchargement Runner (Wine GE-Custom, Vanilla, TKG-Staging, GE-Proton, GE-Custom V40)
  - Runner Manager (liste + suppression)
  - Wine Bottle Manager (liste + suppression)
  - Winetricks (VC++, DirectX...)
- **Foclabroc Tools** (onglet complet) :
  - NES3D (auto-détection V40/41/42/43+)
  - Pack Kodi (Vstream, IPTV)
  - Pack Music (39 OST)
  - 21 Jeux Windows (fangames & remakes gratuits depuis GitHub)
  - YouTube TV (x86_64)
  - Foclabroc Toolbox → Ports (x86_64)
  - RGSX
  - Eden Nightly
- **Quiz Rétro** — 10 questions, 20s/question, score avec bonus temps et séries 🔥
- **Casse-briques Rétro** — logos consoles comme briques, 5 power-ups, niveaux infinis, partage du score
- **Liens utiles** (onglet)
- **Ajout `flutter_svg ^2.0.0`** — logos systèmes en SVG (conversion rsvg-convert si >15KB)
- **12 onglets** via drawer latéral (était 7 avant)

### 🐛 Correctifs
- Ajout `video_player`, `crypto`, `wakelock_plus` au pubspec (manquants)
- Optimisation SSH : algorithmes rapides (x25519, aes128ctr), cache SFTP, TCP NoDelay

---

## v1.8.0 — Mars 2026

### 🏗️ Version initiale publiée
- **Connexion SSH** — WiFi via dartssh2, auto-connect, reconnexion silencieuse, historique 3 IP
- **Jeu en cours** — wheel, jaquette, screenshot, chronomètre, bouton stop, lien RetroAchievements, visionneuse PDF manuels
- **Bibliothèque** — grille systèmes avec logos, nombre de jeux, recherche globale, fiche détaillée (lancer, manuel, map, vidéo, RA)
- **Capture** — screenshot instantané, capture vidéo avec chronomètre, réglages qualité/audio
- **Terminal SSH** — historique commandes, texte sélectionnable
- **Gestionnaire de fichiers** — navigation /userdata/, visionneuse images/PDF/vidéos, éditeur texte, upload avec barre de progression, sélection multiple
- **Système** — volume, gestion émulateur, alimentation, reboot/arrêt, logs partageables, vider le cache
- **7 onglets** : Connexion, Jeu, Biblio, Capture, SSH, Fichiers, Système
