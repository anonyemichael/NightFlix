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

## Screenshots

<div align="center">

<table>
<tr>
<td align="center" width="33%">
<img src="assets/screenshots/home.jpg" alt="NightFlix Home screen" width="250"><br>
<b>Home</b><br>
<sub>Featured and trending titles</sub>
</td>
<td align="center" width="33%">
<img src="assets/screenshots/explore.jpg" alt="NightFlix Explore screen" width="250"><br>
<b>Explore</b><br>
<sub>Search and filter the catalogue</sub>
</td>
<td align="center" width="33%">
<img src="assets/screenshots/anime.jpg" alt="NightFlix Anime screen" width="250"><br>
<b>Anime</b><br>
<sub>Trending, popular and seasonal</sub>
</td>
</tr>
<tr>
<td align="center" width="33%">
<img src="assets/screenshots/details.jpg" alt="NightFlix Title details screen" width="250"><br>
<b>Title details</b><br>
<sub>Trailer, watch and download</sub>
</td>
<td align="center" width="33%">
<img src="assets/screenshots/downloads.jpg" alt="NightFlix Downloads screen" width="250"><br>
<b>Downloads</b><br>
<sub>Offline library and engine status</sub>
</td>
<td align="center" width="33%">
<img src="assets/screenshots/settings.jpg" alt="NightFlix Settings screen" width="250"><br>
<b>Settings</b><br>
<sub>Services and download controls</sub>
</td>
</tr>
</table>

</div>

---

## Get NightFlix for Android

<div align="center">

### [Download NightFlix.apk](https://github.com/anonyemichael/NightFlix/releases/download/nightflix-latest/NightFlix.apk)

**Current published release:** [NightFlix — Latest Android APK](https://github.com/anonyemichael/NightFlix/releases/tag/nightflix-latest)

</div>

1. Open the APK download link on your Android phone.
2. Download the `NightFlix.apk` file.
3. Open the downloaded file and follow Android's installation prompts. If Android asks, allow installation for the browser or file manager you used.
4. Launch NightFlix after installation.

> **Installation note:** Android may display a warning when installing an app from outside the Play Store. Only install APKs from a source you trust. Check the [release page](https://github.com/anonyemichael/NightFlix/releases/tag/nightflix-latest) for release information.

---

## At a glance

| | |
|---|---|
| **Android** | Native Flutter application with catalogue browsing, native playback, downloads, and OmniSave |
| **Web** | React and Vite interface |
| **Windows** | Electron desktop application |
| **Backend** | Python FastAPI service and supporting integrations |
| **Shared engine** | Dart package for transfer, HLS, source-resolution, and torrent-related components |

**Project status:** This README documents the implementation found in the repository. A feature being present in source code does not by itself mean that every provider, cloud service, device configuration, or media format has been verified in production.

## Navigate the README

- [Screenshots](#screenshots)
- [Download and install](#get-nightflix-for-android)
- [Project overview](#project-at-a-glance)
- [Applications and capabilities](#applications-and-capabilities)
- [Architecture and technology](#architecture)
- [Repository structure](#repository-layout)
- [Development setup](#requirements)
  - [Android](#run-the-android-application)
  - [Web](#run-the-web-application)
  - [Backend](#run-the-fastapi-backend)
  - [Windows desktop](#build-the-windows-desktop-application)
- [Download engine](#download-engine)
- [Cloud configuration](#configuration-and-cloud-services)
- [Testing](#testing-and-quality-checks)
- [Limitations and security](#implementation-notes-and-limitations)
- [Contributing](#contributing)
- [Author](#author)

---

## Project at a glance

| Component | Location | Purpose |
|---|---|---|
| Android application | `OneDrive/Desktop/movie_bot/movie_app_android` | Flutter mobile app, catalogue screens, downloads, OmniSave, and native playback |
| Web application | `OneDrive/Desktop/movie_bot/web/frontend` | React/Vite browser interface |
| Desktop application | `OneDrive/Desktop/movie_bot/web/frontend/electron` | Electron shell for the web interface |
| Python service | `OneDrive/Desktop/movie_bot/web/backend` | FastAPI endpoints and supporting provider/storage integrations |
| Dart download package | `OneDrive/Desktop/movie_bot/movie_download_engine` | Reusable transfer, HLS, source-resolution, and torrent-related modules |
| Supabase SQL | `supabase/omnisave_schema.sql` | Optional OmniSave table and row-level security policies |

The repository also contains a root-level `movie_download_engine/` directory. The Flutter app's declared local dependency resolves to the nested package at `OneDrive/Desktop/movie_bot/movie_download_engine`; keep that path in mind when editing or building the Android project.

## Applications and capabilities

### Android (Flutter)

The Android client is organized around five main destinations:

- **Home** — featured and recommended catalogue content, with routes into details and other sections.
- **Explore** — browse and search catalogue results.
- **Anime** — anime discovery and episode-oriented navigation.
- **My List** — locally persisted saved titles.
- **Downloads** — view and manage download tasks and local media.

Other implemented areas include:

- A native playback screen built with `media_kit` / libmpv libraries.
- Title detail pages and trailer previews. Trailer previews use YouTube embeds in a WebView and can fall back to opening YouTube externally.
- A download manager that coordinates the local Dart transfer engines and persists task information on-device.
- **OmniSave**, a saved-link manager with provider recognition, metadata preview, search/filtering, editing, and local persistence.
- Settings for download/storage preferences and export-folder selection.
- Optional Supabase-backed OmniSave synchronization and cloud-seedbox job controls.

### Web and Windows desktop

The React interface includes the catalogue experience, a custom video-player view, a downloads/library view, and an OmniSave saved-link interface. The same Vite frontend can run in a browser or be packaged in the Electron desktop shell.

The frontend package scripts include development, production build, lint, preview, Electron development, and Electron packaging commands.

### FastAPI service

The Python service in `web/backend` provides the API used by the web client and hosts supporting integrations for provider catalogue/metadata handling, saved-link storage, and the Senpwai integration layer. The API is a separate service from the Flutter app's in-process Dart backend.

### Dart download engine

The reusable Dart package is separated into modules for:

- HTTP range-transfer handling and progress models.
- HLS stream handling.
- Checkpoint and offset-writing support.
- Source resolver abstractions and provider-specific metadata/source adapters.
- Anime metadata/parsing helpers.
- Torrent protocol components and related tests.

The Android `DirectTransferManager` coordinates HTTP-range and HLS transfer engines for URLs supplied to it. It does not itself discover media sources.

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

The diagram is a logical overview. The Android app and web service have distinct backend paths; they are not one shared server process.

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

## Requirements

Install the tools required by the part of the project you intend to run:

- **Android:** Flutter SDK compatible with the Dart SDK constraint in `movie_app_android/pubspec.yaml`, Android SDK, and Android Studio or an equivalent Flutter toolchain.
- **Web:** Node.js and npm.
- **Backend:** Python version supported by the backend dependency file.
- **Desktop:** Node.js/npm plus the platform build prerequisites required by Electron.
- **Cloud features:** separately provisioned Supabase project credentials and deployed functions/schema, if those optional features are being used.

Check the package manifests before installing or upgrading dependencies. The Android app uses a local path dependency, so do not move the nested download-engine directory without updating `pubspec.yaml`.

## Run the Android application

From the repository root in PowerShell:

```powershell
cd .\OneDrive\Desktop\movie_bot\movie_app_android
flutter pub get
flutter run
```

To build a release APK:

```powershell
flutter build apk --release
```

The Android app's local engine dependency is declared as:

```yaml
movie_download_engine:
  path: ../movie_download_engine
```

This path is relative to the Android project directory and points to `OneDrive/Desktop/movie_bot/movie_download_engine`.

## Run the web application

Open a terminal at the frontend directory:

```powershell
cd .\OneDrive\Desktop\movie_bot\web\frontend
npm install
npm run dev
```

Create and preview a production build:

```powershell
npm run build
npm run preview
```

Run the frontend lint check:

```powershell
npm run lint
```

## Run the FastAPI backend

Open a separate terminal:

```powershell
cd .\OneDrive\Desktop\movie_bot
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r .\web\backend\requirements.txt
python .\web\backend\api.py
```

If the backend is started through a project launcher, inspect that launcher's configuration and environment assumptions first. Keep the backend running while using web features that depend on its API.

## Build the Windows desktop application

The Electron package is configured in the frontend's `package.json`. From the frontend directory:

```powershell
npm install
npm run electron:dev
```

Build the distributable:

```powershell
npm run electron:build
```

The current Electron Builder configuration targets a Windows portable package and writes output under `dist-electron`. The generated installer/package is a build artifact and is not committed as application source.

## Download engine

The package used by the Android app is:

`OneDrive/Desktop/movie_bot/movie_download_engine`

Its source is grouped by responsibility:

| Module | Responsibility |
|---|---|
| `lib/engine` | Transfer models, HTTP range handling, HLS handling, checkpoints, and stream extraction |
| `lib/sources` | Resolver interfaces and source/provider adapters |
| `lib/anime` | Anime metadata client and title/episode parsing helpers |
| `lib/torrent` | Torrent metadata, tracker, bencode, peer-wire, and engine components |
| `test` | Unit and behavior tests for engine components |

Run its tests from the package directory:

```powershell
cd .\OneDrive\Desktop\movie_bot\movie_download_engine
dart pub get
dart test
```

The engine is a component, not a guarantee that every remote host or stream is compatible. Availability, authentication, server behavior, network conditions, and the source URL's format can affect individual transfers.

---

## Configuration and cloud services

### OmniSave and Supabase

OmniSave is designed to save and organize URLs with provider/hostname recognition and optional metadata previews. The Android implementation stores saved links locally; optional cloud synchronization is implemented behind a Supabase client.

The SQL file at `supabase/omnisave_schema.sql` defines the `public.omnisave_links` table, per-user row-level security policies, and grants. It is a deployment script, **not evidence that the schema has already been applied**. The repository's setup guide explains the separate-project configuration:

- [OmniSave Supabase setup](NIGHTFLIX_OMNISAVE_SUPABASE_SETUP.md)
- [OmniSave SQL schema](supabase/omnisave_schema.sql)

Do not place service-role keys in a mobile app or browser bundle. Use only the appropriate public client configuration in client applications and enforce access through Supabase Auth and row-level security.

### Cloud seedbox

The Android source includes a cloud-seedbox client that invokes a Supabase Edge Function named `cloud-seedbox`. The client expects an authenticated user and structured job responses. This requires a separately deployed and configured function; the presence of the client code does not mean a cloud worker is already provisioned.

### Provider metadata

Provider recognition and metadata preview are distinct from playback or download support. A provider appearing in a catalogue or metadata registry does not necessarily mean that NightFlix can play or download content from that provider.

---

## Testing and quality checks

The repository includes:

- Flutter test dependencies and Android-focused test/configuration files.
- Dart download-engine tests for transfer, parsing, torrent metadata, and related behavior.
- Python backend tests under `web/backend/tests`.
- Frontend lint and production-build scripts.
- GitHub Actions workflows for Android builds and project quality checks.

Run the relevant checks locally before submitting changes:

```powershell
# Flutter analysis and tests
cd .\OneDrive\Desktop\movie_bot\movie_app_android
flutter analyze
flutter test

# Download-engine tests
cd ..\movie_download_engine
dart test

# Frontend checks
cd ..\web\frontend
npm run lint
npm run build

# Backend tests (from repository root, after installing backend requirements)
cd ..\..
python -m pytest .\OneDrive\Desktop\movie_bot\web\backend\tests
```

Some integrations require network access, credentials, or a physical Android device and cannot be fully validated by static checks alone.

## Implementation notes and limitations

- Android startup initializes the native media stack and starts its local Dart backend. Startup errors are surfaced in the app with a retry action.
- The native player is separate from the web player; playback compatibility and controls may differ by platform and media source.
- Trailer playback uses YouTube's supported embed flow and an external-app fallback. Some videos may disallow embedding or may have been removed.
- Download restoration and resume behavior depend on the transfer type and whether the source server supports the required requests. HLS and HTTP-range transfers do not necessarily have identical pause/resume behavior.
- OmniSave's provider metadata preview is explicitly metadata-only; it does not extract playback or download URLs.
- Cloud sync and cloud-seedbox functionality require external Supabase configuration and deployment.
- Search/catalogue results depend on their upstream services and may change or become unavailable.
- Passing automated checks does not replace testing on the target Android devices, desktop operating systems, and real network conditions.

For additional implementation context, see [NIGHTFLIX_IMPLEMENTATION_AUDIT.md](NIGHTFLIX_IMPLEMENTATION_AUDIT.md) and the project phase notes in `docs/`.

## Security and responsible use

- Treat API keys, passwords, service-role keys, signing files, and private deployment details as secrets. Never commit them.
- Keep cloud access protected by authentication and database row-level security.
- The transfer manager validates URL schemes and rejects private/local network destinations in its normal configuration. Do not remove these protections to work around a failed source.
- Use NightFlix with media and URLs you own or are authorized to access, and comply with the terms of the relevant services and applicable copyright laws.
- Do not publish private media, credentials, personal data, or internal service addresses in screenshots, logs, or issue reports.

## Contributing

1. Create a feature branch.
2. Keep changes scoped to the relevant client or shared module.
3. Update tests and documentation when behavior changes.
4. Run the checks for the affected component.
5. Describe what was changed and which devices/services were actually tested.

Avoid documenting a feature as verified unless it has been tested in the environment being described.

## Author

**Anonye Michael Ayinterima**

- GitHub: [@anonyemichael](https://github.com/anonyemichael)
- LinkedIn: [Anonye Michael](https://www.linkedin.com/in/anonye-michael-39112437b)

---

*NightFlix — Stories after dark.*
