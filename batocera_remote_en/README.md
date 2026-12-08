# Foclabroc Remote 🎮

**Android remote control for Batocera Linux**
- FOR BATOCERA V43+. Some features, such as video capture, may not work on older versions

[![Watch the demo](https://img.youtube.com/vi/OkYvSxjOg3c/maxresdefault.jpg)](https://youtu.be/4veWFNOn-VU)

> *Click the image to watch the presentation video*

---

## 📥 Download

[![Download APK](https://img.shields.io/badge/Download-APK-red?style=for-the-badge&logo=android)](https://github.com/foclabroc/foclabroc-remote/releases)

English and French versions available

---

## 🆕 What's new (v3.28 → v3.31)

- **New look**: every tab redesigned (shared headers, thin-border cards, colour-coded tiles, button selectors)
- **Offline library**: a copy kept on the phone, browsable without a connection, refreshed on every connection
- **Screenshot gallery** in the Capture tab (full screen, zoom, share to the phone gallery, delete) + direct access to the video folder
- **Library**: Favorites / Achievements / Collections filters, search without collection duplicates, clearer game counts
- **History**: games of the last 7 days, total play time, most played system
- **Pinned games**: the game already running is marked "Running" and is no longer relaunched
- **Clickable achievements**: opens the achievement page on RetroAchievements
- **"What's new?" message** at startup with a "Don't show again" option

Full history: [CHANGELOG.md](../CHANGELOG.md) (French)

---

## ✨ Features

### 🔗 SSH connection
- Wi-Fi connection to your Batocera machine over SSH (IP addresses can be named)
- **Auto-connect** to the last IP at startup, silent reconnection if the connection drops
- Status card: machine, IP, Batocera version, CPU temperature, disk usage
- **Pinned games** (up to 4) launched in one tap, "RUNNING" badge on the game already running
- Recent hosts as horizontal cards (long press to rename or delete)
- **Pending scraps detection** at connection with an offer to finalize them

### 🕹️ Virtual pad
- Emulates a **real Xbox controller** through `uinput` on Batocera (recognised natively by ES and the emulators)
- D-pad, A / B / X / Y (Xbox colours), L1 / R1, Start, Select, Hotkey
- **Virtual QWERTY keyboard** with Shift / Ctrl / Alt toggles, arrows, F1, Tab, Esc
- **Screen mode**: live mirror of the Batocera screen instead of the keyboard, the controller stays at the bottom to navigate

### 🎮 Running game
- Showcase with the game image and logo, info chips (genre, players, rating, emulator / core)
- Live session timer, auto refresh every 5 seconds
- 6 actions: **Achievements**, **Manual**, **Save states**, **Cheats**, **Shaders**, **Stop**
- RetroAchievements progress, tap an achievement to open its page
- Live CPU temperature / CPU / RAM bars
- **In-game auto scrape**: 30 s video or screenshot saved to the system media folder (deferred gamelist write so ES never overwrites it)

### 📚 Game library
- Grid of all your systems with logos, tinted tiles, game count on every tile, total in the header
- **Global search** across all systems (collections excluded, no duplicates)
- Quick filters: All / Favorites / Achievements / Collections
- **Offline library**: browse systems, games, info and stats without a connection
- Detailed game page: media, info, **Launch**, metadata editor (12 fields), media editor, manual / map / video viewers, play time, online media search

### 🕒 History
- Recent games grouped by period, filter by system, direct launch
- Games of the last 7 days, total play time, most played system (tap "Play time" or "Top" for rankings)
- **Retro recap** (✨ icon): play time, number 1 game, top 5, favourite systems and genres, records, per period, shareable as an image
- Available offline

### 📸 Capture
- Instant screenshot, **screenshot gallery** (share, delete)
- Video recording with quality / audio selectors, 30 s auto stop, big record button
- "Open the recordings folder" button

### 💻 SSH terminal
- Built-in terminal with persistent command history
- Quick commands as chips (disk space, temperature, IP, system info, version…), confirmation for sensitive ones
- Selectable / copyable output

### 📁 File manager
- Browse `/userdata/` with breadcrumb and shortcuts (roms, bios, saves, screenshots, recordings, music, themes, system)
- Built-in viewers (images, PDF, video, audio) and text editor
- Upload / download of files and whole folders with progress and cancel (rollback)
- Multi-select: copy, cut, paste, rename, download, delete

### ⚙️ System
- Volume, refresh ES, reboot, shut down, quit / kill the running game
- Power mode selector (shows the mode actually in use)
- EmulationStation theme picker and installer
- Shareable `stderr` / `stdout` logs, clear the app cache
- Automatic update check at startup

### 🍷 Wine Tools
- .PC Converter, Decompressor, Compressor
- Runner downloads (GE-Custom, Vanilla, TKG-Staging, GE-Proton…) and runner manager
- Wine Bottle Manager, Winetricks

### 🔧 Foclabroc Tools
- NES3D, Kodi pack, Music pack, 21 free Windows fangames & remakes, YouTube TV, Foclabroc Toolbox → Ports, RGSX

### 🔗 Useful links
- App version and GitHub releases, Batocera wiki and Discord, French community, foclabroc's YouTube and GitHub

### 🎲 Mini games
- **Retro Quiz**, **Breakout** and **Retro Jump** (daily run and online leaderboard), with your best score on each card

---

## 📋 Requirements

- Android 8.0+
- Batocera Linux V43+ on the same Wi-Fi network
- SSH enabled on Batocera (enabled by default)
- Python 3 on Batocera (included by default)

**Default Batocera SSH credentials:**
```
IP     : local address of your machine (e.g. 192.168.1.xxx)
Port   : 22
User   : root
Pass   : linux
```

---

## 🚀 Installation

1. Download the APK using the button above
2. On your Android phone: **Settings → Security → Unknown sources** → Allow
3. Install the APK
4. Launch the app — auto-connects if previously used

---

## 🛠️ Build from source

```bash
# Requirement: Flutter SDK
git clone https://github.com/foclabroc/foclabroc-remote.git
cd foclabroc-remote/batocera_remote_en
flutter pub get
flutter run
```

```bash
# Build a release APK
flutter build apk --release
```

The APKs (FR + EN) can also be built on GitHub: **Actions → APK Android → Run workflow**.

---

## 📦 Tech stack

| Package | Usage |
|---|---|
| **Flutter** | UI framework |
| **dartssh2** | Native Dart SSH / SFTP |
| **Provider** | State management |
| **video_player** | Video player |
| **flutter_pdfview** | PDF viewer |
| **flutter_svg** | SVG system logos |
| **crypto** | Image cache (MD5), signatures (SHA-256) |
| **path_provider** | Local file system |
| **permission_handler** | Android runtime permissions |
| **open_filex** | Open files natively |
| **share_plus** | Share logs, scores and screenshots |
| **url_launcher** | External links |
| **wakelock_plus** | Keep the screen on |
| **shared_preferences** | Preferences and mini-game progress |

---

## 👨‍💻 Author

**foclabroc** — Batocera contributor
🔗 [GitHub](https://github.com/foclabroc)

---

## 📄 License

MIT License — free to use, modify and distribute.

---

*Made with ❤️ for the Batocera community*
