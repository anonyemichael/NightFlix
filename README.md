# NightFlix

<p align="center">
  <strong>A media discovery, playback, and download platform for movies, TV series, and anime.</strong>
  <br />
  Built around a Flutter Android app, a native video player, and a modular download engine.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Flutter-02569B?logo=flutter&logoColor=white" alt="Flutter" />
  <img src="https://img.shields.io/badge/Dart-0175C2?logo=dart&logoColor=white" alt="Dart" />
  <img src="https://img.shields.io/badge/Android-App-3DDC84?logo=android&logoColor=white" alt="Android" />
  <img src="https://img.shields.io/badge/Backend-Python%20%7C%20FastAPI-3776AB?logo=python&logoColor=white" alt="Python and FastAPI" />
  <img src="https://img.shields.io/badge/Status-Active%20Development-blue" alt="Active development" />
</p>

<p align="center">
  <a href="https://github.com/anonyemichael/NightFlix/releases/tag/nightflix-latest">Download latest Android APK</a>
  ·
  <a href="https://github.com/anonyemichael/NightFlix/actions">Build workflows</a>
  ·
  <a href="https://github.com/anonyemichael/NightFlix/issues">Report an issue</a>
</p>

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
  - [Discover](#discover)
  - [Watch](#watch)
  - [Download and manage](#download-and-manage)
  - [OmniSave](#omnisave)
- [Technology](#technology)
- [Architecture](#architecture)
- [Repository structure](#repository-structure)
- [Getting started](#getting-started)
  - [Requirements](#requirements)
  - [Run the Android app](#run-the-android-app)
  - [Build an Android APK](#build-an-android-apk)
  - [Download a ready-built APK](#download-a-ready-built-apk)
- [Configuration](#configuration)
- [Testing and quality checks](#testing-and-quality-checks)
- [Current development notes](#current-development-notes)
- [Contributing](#contributing)
- [Issues and feedback](#issues-and-feedback)
- [Author](#author)

## Overview

**NightFlix** brings media discovery, playback, and offline downloads into one project. The Android application is built with Flutter and uses a native playback layer for local and online video. The repository also contains supporting download-engine code, a Python API, and web/desktop application components.

The project is being developed iteratively. Some integrations and platform components are still under development, so this README distinguishes implemented functionality from work that is not yet available.

## Features

### Discover

- Search and browse movie and TV metadata.
- Anime discovery through AniList.
- Movie and series information powered by TMDB integration.
- Organize and explore media from the app's discovery experience.

### Watch

- Native video playback powered by **media_kit / libmpv**.
- Playback progress and resume support.
- Playback speed controls and sleep timer.
- Subtitle and audio-track controls supported by the player.
- Fullscreen viewing with on-screen controls.
- Brightness and volume gestures in the player, including fullscreen landscape layouts.

### Download and manage

- In-app downloads manager.
- Pause, resume, retry, and remove download actions.
- Local download tracking and completed-file playback.
- Download progress and transfer management.
- Android folder selection and export support through the Storage Access Framework.
- A separate Dart download-engine package with parallel HTTP range downloads and checkpoint-based resume support.

### OmniSave

- Save supported media links for later.
- Local saved-link storage.
- Optional account-based cloud synchronization using a dedicated Supabase project.
- User-scoped cloud records protected by Supabase Row Level Security.
- Provider metadata preview for configured providers where page access is permitted.

> **Provider integration note:** Some providers are currently metadata/external-link only. Provider catalog search, playback handoff, and downloads are not enabled unless an authorised adapter is available. NightFlix does not claim that every external provider is a supported playback or download source.

## Technology

| Area | Technology |
|---|---|
| Android application | Flutter, Dart |
| Native video playback | media_kit, libmpv |
| Media metadata | TMDB integration, AniList GraphQL |
| Local preferences | shared_preferences |
| Cloud saved-link sync | Supabase Auth, PostgreSQL, Row Level Security |
| Android platform integration | Kotlin, Android Storage Access Framework |
| Download engine | Dart, parallel HTTP range requests, resumable checkpoints |
| Desktop/API components | Python, FastAPI |
| Web/desktop interface | React, Vite, Electron |

## Architecture

NightFlix is organized into a few main components:

- **Flutter Android app** — user interface, discovery, downloads, OmniSave, and playback.
- **Native player** — handles video playback through media_kit/libmpv.
- **Download engine** — reusable Dart package for download tasks and transfer logic.
- **Python backend** — FastAPI services used by the desktop/web side of the repository.
- **Web and desktop client** — React/Vite interface with Electron support.

The Android app and desktop components are not yet a completely identical feature set. Some capabilities and integrations are platform-specific.

## Repository structure

```text
NightFlix/
├── .github/
│   └── workflows/                    # Android build and quality workflows
├── docs/                              # Project documentation
├── movie_download_engine/             # Standalone Dart download-engine package
│   ├── bin/                            # Command-line entry points
│   ├── lib/                            # Download engine implementation
│   └── test/                           # Engine tests
├── supabase/                           # Supabase schema and migrations
├── OneDrive/
│   └── Desktop/
│       └── movie_bot/
│           ├── movie_app_android/      # Flutter Android application
│           │   ├── lib/
│           │   │   ├── backend/        # Local API, metadata and sync services
│           │   │   ├── player/         # Native player implementation
│           │   │   ├── screens/        # App screens
│           │   │   └── widgets/        # Reusable UI components
│           │   ├── android/             # Android native project
│           │   ├── assets/              # App assets
│           │   └── test/                # Flutter tests
│           ├── web/                     # Backend and web client
│           ├── movie_bot.py             # Terminal application
│           └── requirements.txt         # Python dependencies
├── NIGHTFLIX_IMPLEMENTATION_AUDIT.md   # Implementation notes and known limitations
└── README.md
```

## Getting started

### Requirements

For Android development:

- Flutter SDK compatible with the Dart SDK constraint in the app's `pubspec.yaml`.
- Android Studio or Android SDK command-line tools.
- A physical Android device or Android emulator.
- Git.

For the supporting components, install the relevant Dart and Python tooling as needed.

### Run the Android app

Clone the repository:

```bash
git clone https://github.com/anonyemichael/NightFlix.git
cd NightFlix
```

Move into the Flutter application directory:

```bash
cd OneDrive/Desktop/movie_bot/movie_app_android
```

Install dependencies and run:

```bash
flutter pub get
flutter run
```

The Flutter app uses a local path dependency for the download-engine package. Keep the repository's directory structure intact when running the project.

### Build an Android APK

From the Flutter application directory:

```bash
flutter build apk --release
```

The generated APK is normally written to:

```text
build/app/outputs/flutter-apk/app-release.apk
```

### Download a ready-built APK

You can also get the latest CI-built Android APK from the project's GitHub Release:

**[Download NightFlix for Android](https://github.com/anonyemichael/NightFlix/releases/download/nightflix-latest/NightFlix.apk)**

Release builds are provided for testing and installation. Check the release notes for the build details.

## Configuration

NightFlix uses external services for selected metadata and cloud features.

- **TMDB** — movie and TV metadata/search integration.
- **AniList** — anime discovery.
- **Supabase** — optional OmniSave authentication and cloud synchronization.

Use client-safe credentials only in client applications. Never commit service-role keys, private API secrets, signing credentials, or other sensitive configuration to the repository.

The Android OmniSave cloud-sync implementation expects the dedicated NightFlix Supabase project and authenticated user sessions. Row Level Security must remain enabled so users can access only their own saved records.

See [NIGHTFLIX_OMNISAVE_SUPABASE_SETUP.md](NIGHTFLIX_OMNISAVE_SUPABASE_SETUP.md) for the cloud schema and configuration notes.

## Testing and quality checks

The repository includes automated checks for the Android application and supporting modules.

Typical Flutter checks:

```bash
flutter analyze
flutter test
```

The GitHub Actions workflows also run the configured Android checks and build the installable APK. See the [Actions page](https://github.com/anonyemichael/NightFlix/actions) for current workflow results.

Automated checks do not replace testing on a physical device. Playback, file access, background behavior, and device-specific interactions should be verified on the target Android version and hardware.

## Current development notes

NightFlix is actively evolving. Areas that may still require additional implementation or device-level verification include:

- Consistent behavior across Android and desktop clients.
- Cross-device saved-link synchronization and offline/retry scenarios.
- Device-specific storage-provider behavior when exporting downloads.
- Live compatibility with external provider pages and their access policies.
- Broader playback and download testing across different media files and network conditions.

For the latest implementation details, consult the [implementation audit](NIGHTFLIX_IMPLEMENTATION_AUDIT.md).

## Contributing

Contributions, bug reports, and practical suggestions are welcome.

1. Fork the repository.
2. Create a focused branch: `git checkout -b feature/your-change`.
3. Make the change and add or update tests where appropriate.
4. Run the relevant checks.
5. Open a pull request with a clear summary and test notes.

Please avoid committing API secrets, user data, downloaded media, generated build files, or machine-specific configuration.

## Issues and feedback

Found a bug or have an idea?

- [Open an issue](https://github.com/anonyemichael/NightFlix/issues)
- [Browse the source code](https://github.com/anonyemichael/NightFlix)

## Author

**Anonye Michael Ayinterima**  
Computer Engineering student and developer.

- GitHub: [@anonyemichael](https://github.com/anonyemichael)
- LinkedIn: [Anonye Michael](https://www.linkedin.com/in/anonye-michael-39112437b)

---

<p align="center">
  <strong>NightFlix</strong><br />
  Discover. Watch. Save for later.
</p>
