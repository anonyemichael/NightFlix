<div align="center">

# NightFlix

**Discover. Watch. Save.**

A multi-platform media discovery and playback project with a native Android app, web client, Windows desktop shell, and supporting backend services.

[**⬇ Download Android APK**](https://github.com/anonyemichael/NightFlix/releases/download/nightflix-latest/NightFlix.apk) · [Latest release](https://github.com/anonyemichael/NightFlix/releases/tag/nightflix-latest) · [Source code](https://github.com/anonyemichael/NightFlix)

![Platform](https://img.shields.io/badge/platform-Android%20%7C%20Web%20%7C%20Windows-2563eb)
![Android](https://img.shields.io/badge/Android-Flutter-02569B?logo=flutter&logoColor=white)
![Web](https://img.shields.io/badge/Web-React%20%2B%20Vite-61DAFB?logo=react&logoColor=black)
![Desktop](https://img.shields.io/badge/Desktop-Electron-47848F?logo=electron&logoColor=white)

</div>

---

## Contents

[Screenshots](#screenshots) · [Install](#install-on-android) · [Features](#features) · [Architecture](#architecture) · [Tech stack](#technology-stack) · [Project layout](#repository-layout) · [Development](#development) · [Configuration](#configuration) · [Limitations](#limitations) · [Contributing](#contributing)

## Screenshots

<p align="center">
  <img src="assets/screenshots/home.jpg" alt="NightFlix Home screen" width="32%">
  <img src="assets/screenshots/explore.jpg" alt="NightFlix Explore screen" width="32%">
  <img src="assets/screenshots/anime.jpg" alt="NightFlix Anime screen" width="32%">
  <br>
  <sub>Home &nbsp;·&nbsp; Explore &nbsp;·&nbsp; Anime</sub>
</p>

<p align="center">
  <img src="assets/screenshots/details.jpg" alt="NightFlix Title details screen" width="32%">
  <img src="assets/screenshots/downloads.jpg" alt="NightFlix Downloads screen" width="32%">
  <img src="assets/screenshots/settings.jpg" alt="NightFlix Settings screen" width="32%">
  <br>
  <sub>Title details &nbsp;·&nbsp; Downloads &nbsp;·&nbsp; Settings</sub>
</p>

---

## Install on Android

1. On your phone, download [`NightFlix.apk`](https://github.com/anonyemichael/NightFlix/releases/download/nightflix-latest/NightFlix.apk).
2. Open the file and follow the prompts. If asked, allow installation from your browser or file manager.
3. Launch NightFlix.

> Android may warn you about apps installed from outside the Play Store. Only install APKs from a source you trust.

---

## Features

**Android (Flutter)**

- Home, Explore, Anime, My List and Downloads tabs
- Title pages with trailer previews (YouTube embed, with an external-app fallback)
- Native playback built on `media_kit` / libmpv
- On-device download manager for HTTP-range and HLS transfers
- OmniSave: save, search and organise links, with optional Supabase sync

**Web and Windows** – a React + Vite interface with a video player, library and OmniSave view, also packaged as an Electron desktop app.

**Backend** – a Python FastAPI service for the web client, covering catalogue metadata and saved-link storage.

**Download engine** – a reusable Dart package for transfers, HLS, checkpoints, source resolution and torrent components.

---

## Architecture

```mermaid
flowchart TD
    A[Flutter Android app] --> B[Flutter local Dart backend]
    A --> C[Native media_kit player]
    A --> D[Local download manager]
    D --> E[Dart download engine]
    A --> F[Optional Supabase services]

    G[React web interface] --> H[FastAPI backend]
    I[Electron desktop shell] --> G
    H --> J[Provider and metadata modules]
    H --> K[Saved-link storage]
    E --> L[HTTP range and HLS modules]
    E --> M[Source and torrent modules]
    F --> N[OmniSave cloud data]
    F --> O[Optional cloud-seedbox function]
```

The Android app and the web client use separate backends.

## Technology stack

| Area | Technologies |
|---|---|
| Android UI | Flutter, Dart, Material |
| Android playback | `media_kit`, `media_kit_video`, bundled media libraries |
| Android persistence | `shared_preferences` |
| Android networking and links | Dart `http`, `url_launcher`, `webview_flutter` |
| Cloud integration | `supabase_flutter`, Supabase Auth/Edge Functions/Postgres (optional) |
| Web UI | React 19, React DOM, Vite |
| Web playback | Vidstack and WebTorrent dependencies |
| Desktop packaging | Electron, electron-builder |
| API | Python, FastAPI (see backend requirements file) |
| Download engine | Dart |
| Automation | GitHub Actions workflows |

---

## Repository layout

The main application source is nested under `OneDrive/Desktop/movie_bot/`:

```text
NightFlix/
├── .github/
│   └── workflows/                 # Android build and project quality workflows
├── OneDrive/Desktop/movie_bot/
│   ├── movie_bot.py               # Python terminal application
│   ├── *.bat                      # Windows launch/install helpers
│   ├── movie_app_android/
│   │   ├── lib/
│   │   │   ├── backend/           # Local API, providers, transfer and cloud clients
│   │   │   ├── player/            # Native player and playback state
│   │   │   ├── screens/           # Home, Explore, Anime, Details, Downloads, etc.
│   │   │   ├── widgets/           # Shared UI and trailer widgets
│   │   │   ├── main.dart
│   │   │   └── native_home.dart
│   │   └── android/               # Android manifest, Gradle and Kotlin services
│   ├── movie_download_engine/
│   │   ├── lib/
│   │   │   ├── anime/
│   │   │   ├── engine/
│   │   │   ├── sources/
│   │   │   └── torrent/
│   │   ├── test/
│   │   └── pubspec.yaml
│   └── web/
│       ├── backend/                # FastAPI service and tests
│       ├── backend_firebase/       # Optional Firebase Functions project
│       └── frontend/
│           ├── electron/           # Electron main/preload files
│           └── src/                # React pages, player, API client and styles
├── docs/                           # Project phase notes
├── movie_download_engine/          # Additional root-level engine copy
├── scripts/                        # Branding and project scripts
├── supabase/
│   └── omnisave_schema.sql
├── NIGHTFLIX_IMPLEMENTATION_AUDIT.md
├── NIGHTFLIX_OMNISAVE_SUPABASE_SETUP.md
└── README.md
```

---

## Development

You need Flutter and the Android SDK (mobile), Node.js (web and desktop) and Python (backend). All commands are PowerShell, run from the repository root.

**Android**

```powershell
cd .\OneDrive\Desktop\movie_bot\movie_app_android
flutter pub get
flutter run                  # or: flutter build apk --release
```

The app depends on `../movie_download_engine`, so keep the two folders side by side.

**Web and desktop**

```powershell
cd .\OneDrive\Desktop\movie_bot\web\frontend
npm install
npm run dev                  # web
npm run electron:dev         # desktop
npm run electron:build       # Windows portable build, output in dist-electron
```

**Backend**

```powershell
cd .\OneDrive\Desktop\movie_bot
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r .\web\backend\requirements.txt
python .\web\backend\api.py
```

**Checks** (each line starts from `OneDrive\Desktop\movie_bot`)

```powershell
cd movie_app_android;      flutter analyze; flutter test
cd movie_download_engine;  dart pub get; dart test
cd web\frontend;           npm run lint; npm run build
python -m pytest .\web\backend\tests
```

---

## Configuration

- **OmniSave sync (optional):** apply [`supabase/omnisave_schema.sql`](supabase/omnisave_schema.sql) and follow the [setup guide](NIGHTFLIX_OMNISAVE_SUPABASE_SETUP.md).
- **Cloud seedbox (optional):** requires a separately deployed Supabase Edge Function named `cloud-seedbox` and a signed-in user.
- Never put service-role keys in the mobile app or browser bundle.

## Limitations

- Playback and downloads depend on the media format and the source server; pause and resume can differ between HLS and HTTP-range transfers.
- Catalogue results depend on upstream services and may change.
- A provider appearing in metadata does not mean its content can be played or downloaded.

## Responsible use

Use NightFlix only with media and links you own or are authorised to access, and follow the relevant terms of service and copyright laws. Never commit secrets or signing files.

## Contributing

Create a feature branch, keep the change focused, update tests and docs, and say in your pull request what you tested.

## Author

**Anonye Michael Ayinterima**

- GitHub: [@anonyemichael](https://github.com/anonyemichael)
- LinkedIn: [Anonye Michael](https://www.linkedin.com/in/anonye-michael-39112437b)

---

*NightFlix — Stories after dark.*
