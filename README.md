# Foclabroc Remote 🎮

**Télécommande Android pour Batocera Linux**
- POUR BATOCERA V43+. Certaines fonctionnalités comme la capture vidéo peuvent ne pas fonctionner avec les versions précédentes

[![Voir la démo](https://img.youtube.com/vi/OkYvSxjOg3c/maxresdefault.jpg)](https://youtu.be/4veWFNOn-VU)

> *Cliquez sur l'image pour voir la vidéo de présentation*

---

## 📥 Télécharger

[![Download APK](https://img.shields.io/badge/Download-APK-red?style=for-the-badge&logo=android)](https://github.com/foclabroc/foclabroc-remote/releases)

Version Française disponible
English version available

---

## 🆕 Nouveautés (v3.28 → v3.31)

- **Nouveau look** : tous les onglets redessinés (en-têtes communs, cartes à bordure fine, tuiles colorées par fonction, sélecteurs à boutons)
- **Bibliothèque hors ligne** : copie gardée sur le téléphone, consultable sans connexion, actualisée à chaque connexion
- **🆕 Plusieurs Batocera** : données gardées séparément pour chaque machine, choix de la machine à afficher hors ligne
- **Galerie des screenshots** dans l'onglet Capture (plein écran, zoom, partage vers la galerie du téléphone, suppression) + accès direct au dossier des vidéos
- **Bibliothèque** : filtres Favoris / Succès / Collections, recherche sans doublons des collections, nombre de jeux plus lisible
- **Historique** : jeux des 7 derniers jours, temps de jeu total, système le plus joué
- **Jeux épinglés** : le jeu déjà lancé est marqué « En cours » et n'est plus relancé
- **Succès cliquables** : ouvre la page du succès sur RetroAchievements
- **Message « Quoi de neuf ? »** au démarrage avec option « Ne plus afficher »

Historique complet : [CHANGELOG.md](CHANGELOG.md)

---

## ✨ Fonctionnalités

### 🔗 Connexion SSH
- Connexion WiFi via SSH à ta machine Batocera (possibilité de nommer les IP)
- **Connexion automatique** à la dernière IP utilisée au démarrage
- Reconnexion silencieuse automatique si la connexion est perdue
- **Vérification instantanée** de la connexion au retour au premier plan
- Indicateur "Reconnexion..." visible sur tous les onglets
- **🆕 Bannière « Connexion perdue »** placée sous le contenu (ne masque plus les boutons), masquée dans les mini-jeux et pendant la saisie clavier, fermable d'une croix
- Historique des 3 dernières adresses IP (effaçable)
- **🆕 Carte d'état** : machine, IP, version de Batocera, température CPU et espace disque
- **🆕 Jeux épinglés** (4 max) en vignettes colorées : lancement en un geste, pastille « EN COURS » sur le jeu déjà lancé (il n'est plus relancé)
- **Détection automatique des scraps en attente** à la connexion avec proposition de finalisation
- **🆕 Fiche d'un jeu : balayer à gauche / à droite** (ou petites flèches) pour passer au jeu suivant / précédent de la liste
- **🆕 Recherche automatique des Batocera sur le Wi-Fi** (nom réseau détecté, Batocera en tête) : plus besoin de taper l'adresse
- **🆕 Transferts rapides** : images, vidéos (en streaming), manuels et fichiers passent par un petit serveur web temporaire en lecture seule lancé sur Batocera (jeton aléatoire, arrêté à la déconnexion) ; repli automatique sur SSH s'il est injoignable

### 🕹️ Pad virtuel
- Émule un **vrai contrôleur Xbox** via `uinput` Python côté Batocera (vendor/product Xbox 360, reconnu nativement par ES et les émulateurs)
- Périphérique nommé `Foclabroc-VPad` — persistant tant que la session SSH est active
- **D-pad** (haut/bas/gauche/droite via `EV_ABS HAT0X/HAT0Y`)
- **8 boutons** : A, B, X, Y, L1, R1, Start, Select
- **Hotkey** (BTN_MODE) pour les combos d'émulateurs
- **Clavier AZERTY virtuel** (`FoclabrocVkb`) sur la même page :
  - 3 rangées de touches (AZERTY), Espace, Entrée, Backspace, Tab, Échap
  - Modificateurs toggle : Shift, Ctrl, Alt
  - Touches spéciales : flèches, F1, Pipe (`AltGr + <`)
- Les deux périphériques (pad + clavier) démarrent/stoppent indépendamment
- **🆕 Mode Écran** : miroir de l'écran de Batocera à la place du clavier, la manette reste en bas pour naviguer
- **🆕 Look manette** : ABXY aux couleurs Xbox, croix en relief, Hotkey rouge, état Actif / Inactif et bouton de connexion dans l'en-tête
- Script Python embarqué en clair (pas de fichier externe requis), déployé au démarrage de l'onglet via SFTP puis exécuté via SSH

### 🎮 Jeu en cours
- **🆕 Fond ambiance** (image du jeu floutée, contour aux couleurs du jeu) et bouton **« Voir la fiche du jeu »**
- Affichage du jeu en cours : wheel/marquee (fallback automatique), jaquette, screenshot
- Chronomètre de session en temps réel
- Infos : système, émulateur, core, développeur, genre
- Stats CPU/RAM en temps réel (température, usage, mémoire)
- **🆕 Vitrine** : image du jeu en grand avec le logo, infos en pastilles
- **🆕 Grille de 6 actions** : Succès, Manuel, Sauvegardes d'état, Codes de triche, Shaders, Arrêter
- **Succès RetroAchievements** : progression du jeu, **🆕 un succès touché ouvre sa page sur le site RA**
- Bouton stop (hotkeygen)
- Visionneuse PDF pour les manuels
- Auto-refresh toutes les 5 secondes
- **Scrap auto en jeu** :
  - **Vidéo auto 30s** — capture 30 secondes de gameplay et l'enregistre dans le dossier `media/videos` du système
  - **Screenshot auto** — capture un screenshot et l'enregistre comme `image` dans le dossier média du système
  - Détection auto de la convention de nommage du système (`media/videos` vs `videos`)
  - Si une vidéo/image existe déjà → propose de la remplacer en gardant le même chemin
  - **Flush playtime** avant chaque écriture gamelist (reload ES → écriture → reload ES)
  - Sauvegarde différée des balises XML (cf. système Pending ci-dessous)

### Système Pending Scrap (intelligent)
EmulationStation réécrit le `gamelist.xml` à la sortie de chaque jeu (pour mettre à jour playtime/lastplayed). Le système Pending contourne ce comportement :
- Le média (vidéo/screenshot) est sauvegardé immédiatement sur Batocera
- Les balises XML à insérer dans le gamelist sont stockées dans `/userdata/system/configs/foclabroc-remote/pending/`
- À la sortie du jeu (auto-détectée), les balises sont automatiquement injectées dans le gamelist + double `reloadgames` pour forcer ES à les charger en mémoire sans les écraser
- **Persistance au reboot** : les pending survivent aux redémarrages de l'app et de Batocera
- **Dialog au démarrage** : si des scraps sont en attente, l'app propose de les finaliser à la connexion avec liste détaillée (nom du jeu, système, type de média)
- Détection des relaunches via flag `isLaunchingGame` pour éviter d'interrompre un nouveau lancement

### 📚 Bibliothèque de jeux
- Grille de tous tes systèmes avec logos, **🆕 tuiles teintées** à la couleur du système
- **Nombre de jeux** lisible dans un bandeau en bas de chaque tuile
- **Total de jeux et de systèmes** dans l'en-tête (collections non comptées)
- **Recherche globale instantanée** dans tous les jeux de tous les systèmes, sans doublons (les collections sont exclues), **🆕 sans accents ni majuscules, lettres trouvées surlignées**
- **🆕 Filtres rapides** : Tous / Favoris / Succès / Collections
- **🆕 Bibliothèque hors ligne** : systèmes, jeux, infos et stats gardés sur le téléphone et actualisés à chaque connexion ; sans connexion, tout reste consultable (lancement et édition grisés)
- Liste des jeux par système avec indicateurs : ⭐ favori, 🏆 achievements, 📖 manuel, 🗺️ map
- **Snackbar "Fermeture du jeu en cours…"** quand un jeu tourne déjà avant de lancer un autre
- **Fiche détaillée** par jeu :
  - Wheel / marquee, jaquette et screenshot côte à côte (cliquables pour agrandir)
  - Infos : genre, développeur, éditeur, année, description
  - Bouton **Lancer** (quitte le jeu en cours automatiquement avec notification)
  - **Éditer métadonnées** — 12 champs éditables (genre, langue, région, note, date, favori...)
  - **Éditer médias** — upload/suppression Logo, Jaquette, Image avec preview + undo
  - **Scraper (ScreenScraper)** — recherche par empreinte puis par nom, résultats et choix des médias sur le téléphone, téléchargement direct sur la Batocera avec les noms de fichiers d'ES (compte ScreenScraper lu dans Batocera, rien d'autre à saisir)
    - variantes de chaque média (régions, boîte 2D/3D, logo HD…), réduction des images à 640 px comme Batocera, quota du compte affiché
  - **Médias manquants** (bouton de la liste des jeux d'un système) — jeux sans jaquette / image / logo / vidéo, à scraper un par un
  - **Options avancées du jeu** — émulateur / cœur et options propres au système, à l'émulateur et au cœur (ratio, shaders, décorations, latence, options du cœur…), pour ce jeu uniquement
  - **Options avancées du système** (bouton ⚙ de la liste des jeux d'un système) — mêmes réglages pour tous les jeux du système
  - Bouton **🔄 Refresh** (invalide le cache local + reload)
  - Visionneuse **Manuel** (PDF ou image)
  - Visionneuse **Map** (PDF ou image, zoomable)
  - Lecteur **Vidéo** intégré
  - Lien **RetroAchievements**
  - Chip ⏱️ **temps de jeu**
  - **Recherche en ligne des médias** (loupe 🔍 → Google Images ciblé logo / box art / screenshot)
  - Boutons Manuel / Map / Vidéo / RA toujours visibles, **grisés si le fichier n'existe pas** (vérification réelle côté Batocera, collections incluses)
- Icônes 📖 manuel / 🗺️ map dans la liste **uniquement si le fichier existe**

### 🕒 Historique
- Parties récentes groupées par période (aujourd'hui, hier, cette semaine…)
- **🆕 3 chiffres** : jeux des 7 derniers jours, temps de jeu total, système le plus joué (touche « Temps de jeu » ou « Top » pour les classements)
- **🆕 Bilan rétro** (icône ✨) : temps de jeu, jeu n°1, top 5, systèmes et genres préférés, records, par période, partageable en image
- Consultable hors ligne
- Filtre par système, lancement direct, accès à la fiche du jeu

### 📸 Capture
- **🆕 Galerie des screenshots** : aperçu des dernières captures, grille, plein écran avec zoom, **partage** (enregistrer dans la galerie du téléphone…) et suppression
- **🆕 Bouton « Voir le dossier des captures »** (ouvre `/userdata/recordings` dans Fichiers)
- Screenshot instantané
- Capture vidéo avec chronomètre
- Mode **Auto 30 secondes** avec UI optimiste (le compteur disparaît dès la fin pour ne pas bloquer l'UI pendant le post-traitement)
- Réglages qualité et audio en sélecteurs, gros bouton rond d'enregistrement sous les réglages
- Stop fiable de la capture (kill ffmpeg + nettoyage des fichiers temporaires)

### 💻 Terminal SSH
- Terminal intégré avec historique des commandes
- **Commandes rapides** en pastilles : espace disque, température, IP, `batocera-info`, version, `/boot` en écriture, sauvegarde overlay — **confirmation** avant les commandes sensibles
- **Historique** (bouton à côté de la saisie) : 20 dernières commandes sans doublon, **historique persistant** après fermeture de l'appli
- Commandes avec apostrophes (`awk '{…}'`, `echo 'texte'`) gérées
- Texte sélectionnable et copiable
- Streaming line-by-line de la sortie

### 📁 Gestionnaire de fichiers
- Navigation dans `/userdata/` avec fil d'Ariane
- **🆕 Raccourcis** : roms, bios, saves, screenshots, recordings, music, themes, system
- **Bouton retour Android** pour remonter dans l'arborescence
- Visionneuse intégrée : images (zoomable), PDF, vidéos
- **Lecteur audio in-app** pour `.mp3`, `.wav`, `.ogg`, `.flac`, `.m4a`, `.opus`, `.aac` (plein écran avec seek, ±10s, play/pause)
- Éditeur de texte intégré pour `.cfg`, `.conf`, `.ini`, `.sh`, `.log`, `.xml`, `.json`, `.yaml`, `.yml`, `.md`, `.txt`
- **Picker de fichiers in-app** (sans intent système, évite la duplication MIUI) avec :
  - 12 raccourcis (Stockage interne, Pictures, DCIM, Downloads, Documents, Movies, Music, Podcasts, Ringtones, Notifications, Alarms, Android/media)
  - **Détection automatique des cartes SD**
  - Permissions Android runtime (photos/vidéos/audio API 33+, storage < 33)
  - Miniatures images dans la grille
  - Multi-sélection via long-press
- Upload depuis le téléphone avec barre de progression
- **Retry automatique** sur upload échoué (reconnexion silencieuse)
- **Envoi et téléchargement de dossiers complets** — récap (nb fichiers + taille), progression, bouton **Annuler** avec rollback complet
- **🆕 Transferts parallèles** (6 simultanés) avec barre globale unique, contre-pression mémoire pour les gros fichiers (ISO)
- Mode **sélection de dossier** dans le picker in-app
- Éditeur de texte : écriture directe SFTP (octets à l'identique, droits préservés)
- Noms de fichiers avec apostrophe gérés (`Link's Awakening`…)
- Sélection multiple : copier, couper, coller, renommer, supprimer

### ⚙️ Système
- Contrôle du volume en temps réel
- **Gestion émulateur** : quitter proprement (hotkeygen) ou forcer l'arrêt
- Mode d'alimentation (Performance / Équilibré / Économie) en sélecteur, **🆕 affiche le mode réellement actif**
- Thème d'EmulationStation (choix et installation)
- Redémarrage EmulationStation, reboot, arrêt
- Logs `stderr` et `stdout` partageables
- **Vérification automatique des mises à jour** au démarrage (lien vers la page release GitHub)

### 🎛️ Paramètres 🆕
- **Couleur d'accent** au choix (8 couleurs), appliquée à toute l'appli
- **Affichage** : fond ambiance (image du jeu floutée), contour aux couleurs du jeu, balayer pour changer de jeu, chargements animés — chaque option activable / désactivable ; **taille du texte** de la fiche d'un jeu, description et infos (4 tailles, aperçu en direct)
- **Transferts rapides** : état du serveur temporaire (ON / SSH), relance d'un appui
- **Mettre en cache tous les médias** (screenshots, boîtiers, logos) pour le hors ligne, en **original** ou **compressé** (1080 px max, JPEG), lu directement sur le disque de Batocera et envoyé d'un seul flux ; continue en arrière-plan
- **Vider le cache** images et vidéos de l'application

### 🍷 Wine Tools
- **.PC Converter** — convertit un dossier `.pc` en `.wine` avec compression optionnelle
- **Decompressor** — décompresse `.wtgz` / `.wsquashfs` → `.wine`
- **Compressor** — compresse `.wine` → `.wtgz` ou `.wsquashfs`
- **Téléchargement Runner** — télécharge et installe des runners Wine depuis GitHub :
  - Wine GE-Custom, Wine Vanilla, Wine TKG-Staging, GE-Proton, GE-Custom V40
  - **Runner Manager** — liste et supprime les runners installés
- **Wine Bottle Manager** — liste et supprime les bouteilles Wine
- **Winetricks** — installe des dépendances Windows (VC++, DirectX...) dans une bouteille

### 🔧 Foclabroc Tools
- **NES3D** — installe le pack NES 3D (détection automatique de la version Batocera V40/41/42/43+)
- **Pack Kodi** — installe la configuration Kodi de Foclabroc (Vstream, IPTV...) avec remplacement complet du dossier `.kodi`
- **Pack Music** — ajoute 39 musiques OST dans `/userdata/music` pour la lecture aléatoire dans EmulationStation
- **Jeux Windows** — installe 21 fangames & remakes gratuits directement depuis GitHub :
  - Celeste 64, Celeste pico8, Crash Bandicoot bit, Donkey Kong Advanced, TMNT Rescue Palooza
  - Spelunky, Sonic Triple Trouble, Pokemon Uranium, MiniDoom 2, AM2R, Megaman X II
  - Super Tux Kart, Streets of Rage R 5.2, Megaman 2.5D, Sonic Smackdown, Maldita Castilla
  - Super Smash Crusade, Rayman Redemption, Power Bomberman, Mushroom Kingdom Fusion, Dr. Robotnik's Racers
- **YouTube TV** — installe YouTube TV dans le menu Ports (Batocera x86_64 uniquement)
- **Foclabroc Toolbox → Ports** — installe la Toolbox dans le menu Ports pour y accéder depuis Batocera (x86_64)
- **RGSX** — télécharge et installe RetroGameSets game downloader dans 'Ports'

### 🔗 Liens utiles
- Version de l'appli et lien vers les versions GitHub
- Wiki et Discord Batocera, communauté FR (Facebook, Discord), YouTube et GitHub de foclabroc

### 🎲 Onglet Mini jeux
- **🆕 Grandes affiches** colorées avec le **record** de chaque jeu
- **Quiz Rétro**, **Casse-briques** et **Rétro Jump** regroupés dans un onglet dédié (retour Android = retour à la liste)
- **🆕 Sons chiptune générés** côté Android (`SoundPool`, faible latence) et **musique de fond** `.ogg` (`MediaPlayer`)
- Musique en pause quand on change d'onglet ou que l'appli passe en arrière-plan

### 🕹️ Quiz Rétro
- Un screenshot s'affiche → trouve le jeu parmi 4 propositions
- 10 questions, 20 secondes par question
- Score = 10 pts + bonus temps
- Séries de bonnes réponses = bonus 🔥
- Meilleur score sauvegardé

### 🧱 Casse-briques Rétro
- Logos de consoles rétro comme briques (35 systèmes)
- Briques adaptées dynamiquement à la largeur de l'écran
- Niveaux infinis — densité et vitesse augmentent
- Briques résistantes (2 coups) à partir du niveau 2
- **5 power-ups** à collecter :
  - 🟢 **Batocera** → agrandit la raquette (+30px)
  - 🔴 **Recalbox** → réduit la raquette ET **−500 pts** si attrapé !
  - 🐢 **Balle lente** → ralentit la balle 5 secondes
  - ⚪ **Multiball** → 2 balles supplémentaires (max 4 balles)
  - 🔫 **Light Gun** → tire des balles depuis la raquette pendant 3 secondes
- Score pop animé (+pts) au-dessus de chaque brique détruite
- Particules d'explosion colorées à la destruction
- Pulse de la raquette à chaque power-up collecté
- Barre de progression sous la raquette (balle lente / pistolet)
- Système de combo 🔥 avec bonus croissants
- Bouton **Pause** dédié
- Écran de fin avec 6 stats détaillées (score, niveau, vies, briques, power-ups, combo max)
- **Partage du score** : capture d'écran des résultats partageable
- Meilleur score avec nom du joueur et niveau atteint
- Mode portrait forcé
- **🆕 Musique de fond** + bouton musique, règles repliables, accueil et résultats compactés

### 🦘 Rétro Jump 🆕
Jeu de saut vertical rétro façon « doodle jump » :
- **Contrôles** : tactile (gauche/droite) ou **inclinaison du téléphone** (option), passage d'un bord à l'autre
- **Cartouches** normales, mobiles, fissurées, ressorts ; turbo invincible, bouclier, bugs à écraser
- **Décors de tour en briques** qui changent tous les 400 pts (Château, Donjon, Temple, Glace, Volcan, Cyber, Espace), ligne du record dans le parcours
- **À ramasser** : pièces, sacs de 15 pièces, logos de consoles, bonus en partie (🧲 aimant, ×2 pièces, ⏫ super saut, ⏳ ralenti)
- **Combo** : pièces ×2 à ×5 en enchaînant les cartouches
- **Continuer** après une chute pour 20 pièces (1 fois par partie)
- **12 héros** à débloquer, animés, chacun avec un **petit pouvoir**
- **8 thèmes** : Classique, Néon, Pocket, Sépia, CRT, Synthwave, Rouge, **Disco**
- **3 musiques** (1 offerte, 2 à débloquer) + muet
- **Bonus de départ** achetables et cumulables (départ à 500 / 1 000 pts, bouclier, turbo)
- **Roue de la fortune** : 1 tour gratuit par jour (la roue s'ouvre d'elle-même tant qu'il n'est pas joué), puis 25 pièces
- **Défis par séries** renouvelables et **collection par albums** de 16 logos (500 pièces par album complété)
- **Statistiques à vie** (parties, points, sauts, combo, pièces, temps de jeu…)
- **Codes secrets** (stockés en empreinte SHA-256 salée)
- **Sauvegarde / chargement / reset** de la progression (fichier JSON signé, emplacement au choix)
- Accueil « console » : tuiles Partie du jour / Classement, héros à personnaliser, barre Boutique / Défis / Collection / Roue / Réglages, vibrations, partage du score

#### 📅 Partie du jour 🆕
- **Même parcours pour tous les joueurs**, nouveau chaque jour à minuit, **rejouable à volonté** (seul le meilleur score compte)
- Sans bonus de départ, sans continue et **sans pièces** : que du skill
- Page dédiée : règles, ton meilleur score et ton rang du jour, choix **Héros / Décor / Musique** (parmi ceux débloqués), scores du jour

#### 🌍 Classement en ligne 🆕
- Classements **Aujourd'hui** et **Tous temps** (top 50, médailles, héros de chaque joueur, ton rang)
- **Sans compte** : pseudo demandé une fois, **unique** (pas de doublon possible), modifiable à tout moment
- **Lignes des autres joueurs dans le parcours** (or / argent / bronze) avec bannière « TU DÉPASSES … ! »
- Ton rang affiché à la fin de chaque partie ; scores mis en attente hors ligne et envoyés plus tard
- Serveur Supabase : envoi signé et contrôle de cohérence des scores

---

## 📋 Prérequis

- Android 8.0+ (permission « Accès à tous les fichiers » demandée pour l'envoi de fichiers hors médias)
- Batocera Linux V43+ sur le même réseau WiFi
- SSH activé sur Batocera (activé par défaut)
- Python 3.9+ sur Batocera (présent par défaut, requis pour les manipulations XML du gamelist)

**Identifiants SSH par défaut Batocera :**
```
IP     : adresse locale de ta machine (ex: 192.168.1.xxx)
Port   : 22
User   : root
Pass   : linux
```

---

## 🚀 Installation

1. Télécharge l'APK via le bouton ci-dessus
2. Sur ton téléphone Android : **Paramètres → Sécurité → Sources inconnues** → Autoriser
3. Installe l'APK
4. Lance l'app — connexion automatique si déjà utilisée

---

## 🛠️ Compiler depuis les sources

```bash
# Prérequis : Flutter SDK >= 3.0
git clone https://github.com/foclabroc/foclabroc-remote.git
cd foclabroc-remote
flutter pub get
dart run flutter_launcher_icons
flutter run
```

```bash
# Compiler un APK release
flutter build apk --release
```

---

## 📦 Stack technique

| Package | Usage |
|---|---|
| **Flutter** | Framework UI |
| **dartssh2** | SSH / SFTP natif Dart |
| **Provider** | Gestion d'état |
| **video_player** | Lecteur vidéo |
| **flutter_pdfview** | Visionneuse PDF |
| **flutter_svg** | Logos de systèmes en SVG |
| **crypto** | Cache images (MD5), codes secrets et signature des sauvegardes (SHA-256) |
| **path_provider** | Système de fichiers local |
| **permission_handler** | Permissions Android runtime |
| **open_filex** | Ouverture fichiers natifs |
| **share_plus** | Partage de logs et scores |
| **url_launcher** | Liens externes (RetroAchievements) |
| **wakelock_plus** | Écran allumé en permanence |
| **shared_preferences** | Sauvegarde préférences et progression des mini-jeux |
| **sensors_plus** | Inclinaison du téléphone (Rétro Jump) |
| **Supabase** (API REST) | Classement en ligne Rétro Jump (aucun package, `dart:io`) |

---

## 🏗️ Architecture

```
lib/
├── main.dart                    # Splash + bootstrap
├── models/
│   └── app_state.dart           # ChangeNotifier global (SSH, connexion, launching)
├── services/
│   ├── ssh_service.dart         # Wrapper dartssh2 (execute, SFTP, tunnels)
│   ├── metadata_service.dart    # Lecture/écriture gamelist.xml (Python via base64)
│   ├── media_service.dart       # Détection dossiers médias + paths
│   ├── pending_scrap_service.dart  # Sauvegarde/finalisation des scraps différés
│   ├── leaderboard_service.dart # Classement en ligne Rétro Jump (Supabase REST)
│   ├── quiz_audio_service.dart  # Sons chiptune + musique des mini-jeux (canal natif)
│   └── update_check_service.dart   # Vérification nouvelle version GitHub
├── widgets/
│   ├── ui_kit.dart              # Briques visuelles communes (en-têtes, cartes, tuiles, sélecteurs)
│   ├── whats_new_dialog.dart    # Message « Quoi de neuf ? » (Ne plus afficher)
│   ├── quick_access.dart        # Jeux épinglés + thème EmulationStation
│   ├── running_extras.dart      # Succès RA, sauvegardes d'état, triche, shaders
│   ├── screen_mirror.dart       # Miroir de l'écran de Batocera
│   ├── back_handler.dart        # Interception bouton retour Android
│   ├── status_bar.dart          # Barre d'état en bas
│   ├── status_badge.dart        # Badge indicateur
│   ├── in_app_file_picker.dart  # Picker fichiers in-app (permissions runtime + SD)
│   ├── media_editor_dialog.dart # Édition médias (3 cadres : logo/jaquette/image)
│   ├── metadata_editor_dialog.dart # Édition métadonnées (12 champs)
│   ├── pending_scraps_dialog.dart  # Dialog de proposition de finalisation
│   └── update_dialog.dart       # Dialog mise à jour
└── screens/
    ├── connect_screen.dart       # Saisie IP + historique + connexion auto
    ├── virtual_pad_screen.dart   # Pad Xbox uinput + clavier AZERTY virtuels via SSH
    ├── running_game_screen.dart  # Jeu en cours + scrap auto + finalize pending
    ├── games_screen.dart         # Bibliothèque (grille systèmes + liste jeux)
    ├── game_detail_screen.dart   # Fiche jeu détaillée + visionneuses
    ├── history_screen.dart       # Historique des parties + chiffres
    ├── capture_screen.dart       # Capture manuelle screenshot/vidéo
    ├── screenshot_gallery_screen.dart # Galerie des screenshots
    ├── ssh_terminal_screen.dart  # Terminal SSH interactif avec historique
    ├── file_manager_screen.dart  # Navigation /userdata + éditeur intégré
    ├── system_screen.dart        # Volume, alimentation, reboot, logs
    ├── wine_tools_screen.dart    # Conversion/compression .wine + runners
    ├── foclabroc_tools_screen.dart # Packs (NES3D, Kodi, Music, fangames…)
    ├── mini_games_screen.dart    # Onglet Mini jeux (3 cartes)
    ├── quiz_screen.dart          # Quiz rétro 10 questions
    ├── breakout_screen.dart      # Casse-briques avec power-ups
    ├── jump_screen.dart          # Rétro Jump (héros, thèmes, roue, défis, albums)
    ├── links_screen.dart         # Liens utiles (forum, wiki, releases…)
    └── home_screen.dart          # Drawer 13 onglets + listener pending scraps + bannière connexion

android/app/src/main/kotlin/…/MainActivity.kt  # Canal audio natif (ChipSynth + SoundPool + MediaPlayer)
assets/game/game_music*.ogg                     # Musiques des mini-jeux
check_fr_en.py                                  # Contrôle de symétrie FR / EN
supabase_retro_jump.sql                         # Table + fonctions du classement (Supabase)
```

**Endpoints API EmulationStation utilisés** (`http://127.0.0.1:1234/`) :
- `runningGame` — infos du jeu en cours
- `launch` — lance un jeu (POST avec path en body)
- `emukill` — quitte le jeu en cours (équivalent hotkeygen)
- `reloadgames` — relit les gamelist.xml depuis le disque
- `systems` — liste des systèmes

---

## 👨‍💻 Auteur

**foclabroc** — Contributeur Batocera
🔗 [GitHub](https://github.com/foclabroc)

---

## 📄 Licence

MIT License — libre d'utilisation, de modification et de distribution.

---

*Fait avec le ❤️ pour la communauté Batocera*
