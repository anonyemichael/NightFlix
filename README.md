# NightFlix

<p align="center">
  <strong>Discover, organize, watch, and manage your media in one place.</strong>
  <br />
  An actively developed media application with a Flutter Android client and supporting desktop components.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Flutter-02569B?logo=flutter&logoColor=white" alt="Flutter" />
  <img src="https://img.shields.io/badge/Dart-0175C2?logo=dart&logoColor=white" alt="Dart" />
  <img src="https://img.shields.io/badge/Android-3DDC84?logo=android&logoColor=white" alt="Android" />
  <img src="https://img.shields.io/badge/Python-FastAPI-3776AB?logo=python&logoColor=white" alt="Python and FastAPI" />
  <img src="https://img.shields.io/badge/React-Vite-646CFF?logo=react&logoColor=white" alt="React and Vite" />
  <img src="https://img.shields.io/badge/Status-Active%20Development-blue" alt="Active development" />
</p>

<p align="center">
  <a href="https://github.com/anonyemichael/NightFlix/releases/tag/nightflix-latest">Latest Android build</a>
  ·
  <a href="https://github.com/anonyemichael/NightFlix/actions">GitHub Actions</a>
  ·
  <a href="https://github.com/anonyemichael/NightFlix/issues">Report a problem</a>
</p>

---

## Table of contents

- [Overview](#overview)
- [Features](#features)
  - [Discovery](#discovery)
  - [Playback](#playback)
  - [Downloads](#downloads)
  - [OmniSave](#omnisave)
- [Technology stack](#technology-stack)
- [Architecture](#architecture)
- [Repository layout](#repository-layout)
- [Getting started](#getting-started)
  - [Prerequisites](#prerequisites)
  - [Run the Android app](#run-the-android-app)
  - [Build an APK](#build-an-apk)
  - [Get a CI build](#get-a-ci-build)
- [Configuration](#configuration)
- [Tests and CI](#tests-and-ci)
- [Known limitations and project status](#known-limitations-and-project-status)
- [Contributing](#contributing)
- [Support](#support)
- [Author](#author)

## Overview

NightFlix is a media application project focused on discovery, playback, and download management. Its primary client is an Android app built with Flutter and Dart. The repository also contains a reusable Dart download-engine package, a Python/FastAPI service, and a React/Vite interface that can be packaged with Electron.

The project is under active development. Features described below are based on the current source and implementation notes; code being present does not mean every integration has been verified on every device.

## Features

### Discovery

- Browse and search movie and television metadata through the TMDB integration.
- Discover anime using AniList.
- View media information and artwork supplied by the configured metadata services.

### Playback

- Android playback is built around `media_kit` and its native media libraries.
- The player includes playback progress/resume support, playback-speed controls, and a sleep timer.
- Available playback and track controls depend on the media and device.
- Local downloaded files can be opened from the app.

### Downloads

- An in-app download manager provides pause, resume, retry, and remove actions.
- Download progress and completed items are managed in the Android app.
- Android folder selection and file export use the Storage Access Framework.
- A separate Dart package contains reusable download and transfer logic, including resumable-download functionality.

### OmniSave

- Save supported links for later and manage them in the app.
- The Android implementation includes optional account-based synchronization through a dedicated Supabase project.
- Cloud records are designed around authenticated, user-owned data protected by Supabase Row Level Security (RLS).
- Supported provider pages can expose a limited metadata preview, such as a title or description, when the page is accessible and its site policy permits the request.

**Provider limitations:** Metadata preview is not the same as playback or download support. Provider catalog search, source selection, playback handoff, and provider-authorized downloads are not enabled for the metadata-only integrations. Use only media sources and content you are authorized to access.

## Technology stack

| Component | Technologies |
|---|---|
| Android client | Flutter, Dart |
| Video playback | media_kit, native media libraries |
| Movie and TV metadata | TMDB integration |
| Anime metadata | AniList GraphQL |
| Local preferences | shared_preferences |
| OmniSave cloud sync | Supabase Auth, PostgreSQL, Row Level Security |
| Android platform features | Kotlin, Android Storage Access Framework |
| Download package | Dart |
| Desktop/API service | Python, FastAPI |
| Web interface | React, Vite |
| Desktop packaging | Electron |

## Architecture

The repository contains several related components:

- **Android application** — the main user-facing Flutter client.
- **Playback layer** — native media playback integrated into Flutter.
- **Download package** — Dart download functionality used by the Android app and maintained as a separate package.
- **Python API** — local FastAPI service used by the desktop/web components.
- **Web and desktop client** — React/Vite frontend with Electron packaging support.
- **Supabase** — account authentication and user-scoped OmniSave cloud records for the Android implementation.

Android and desktop do not currently have complete feature parity. Their routes, storage behavior, and integrations differ.

### High-level component map

```mermaid
flowchart TD
    A[Android Flutter app] --> B[Playback layer]
    A --> C[Download manager]
    C --> D[Dart download package]
    A --> E[TMDB and AniList]
    A --> F[Supabase Auth and OmniSave]
    G[React and Vite client] --> H[Local FastAPI service]
    I[Electron desktop shell] --> G
    H --> J[Desktop services and download logic]
```

## Repository layout

The Android project is currently stored under its existing repository path:

```text
NightFlix/
├── .github/
│   └── workflows/                       # CI and Android build workflows
├── docs/                                # Supporting documentation
├── supabase/                            # OmniSave database schema/migrations
├── movie_download_engine/               # Root-level copy of the Dart package
├── OneDrive/
│   └── Desktop/
│       └── movie_bot/
│           ├── movie_app_android/       # Main Flutter Android app
│           │   ├── lib/
│           │   │   ├── backend/
│           │   │   ├── player/
│           │   │   ├── screens/
│           │   │   └── widgets/
│           │   ├── android/             # Native Android project
│           │   ├── assets/
│           │   └── test/
│           ├── movie_download_engine/   # Package used by the Android app
│           ├── web/
│           │   ├── backend/             # FastAPI service
│           │   └── frontend/            # React/Vite and Electron client
│           └── requirements.txt         # Python dependencies
├── NIGHTFLIX_IMPLEMENTATION_AUDIT.md
├── NIGHTFLIX_OMNISAVE_SUPABASE_SETUP.md
└── README.md
```

**Important path detail:** The Android app's `pubspec.yaml` references `../movie_download_engine`, which resolves to `OneDrive/Desktop/movie_bot/movie_download_engine`. Keep that nested package in place when setting up or building the Android app. A second copy of the package is present at the repository root.

## Getting started

### Prerequisites

For Android development, install:

- Git
- Flutter SDK with a Dart version satisfying the app's `pubspec.yaml` constraint (`^3.11.5`)
- Android Studio or the Android SDK command-line tools
- An Android device or emulator

Python and Node.js are needed only if you intend to work on the supporting API or desktop interface.

### Run the Android app

Clone the repository:

```bash
git clone https://github.com/anonyemichael/NightFlix.git
cd NightFlix/OneDrive/Desktop/movie_bot/movie_app_android
```

Install packages and run the app:

```bash
flutter pub get
flutter run
```

Run these commands from the Flutter app directory so its relative download-engine dependency resolves correctly.

### Build an APK

For a local debug APK:

```bash
flutter build apk --debug
```

For a release APK, configure Android release signing first, then run:

```bash
flutter build apk --release
```

Flutter writes the APK to:

```text
build/app/outputs/flutter-apk/
```

### Get a CI build

The Android GitHub Actions workflow builds and validates a release APK on its configured main-branch/manual runs, then publishes the latest build to the `nightflix-latest` prerelease when the required signing configuration is available.

- [Open the latest NightFlix Android release](https://github.com/anonyemichael/NightFlix/releases/tag/nightflix-latest)
- [View build workflow runs](https://github.com/anonyemichael/NightFlix/actions)

CI builds are test builds. Review the release notes and install only builds you trust.

## Configuration

### Android metadata and cloud features

- **TMDB:** Used for movie and television metadata.
- **AniList:** Used for anime discovery.
- **Supabase:** Used by the Android OmniSave account and cloud-sync implementation.

The Android app contains NightFlix-specific Supabase client configuration. Cloud sync requires an authenticated Supabase session. The database uses RLS so a signed-in user can access only their own records.

The cloud-sync code and database policies have been implemented and database-level ownership checks are documented. Live sign-in and end-to-end sync through the Android app still require device-level verification.

See [the OmniSave Supabase setup notes](NIGHTFLIX_OMNISAVE_SUPABASE_SETUP.md) for the schema, configuration, and verification status.

### Desktop backend

The Python backend lists its dependencies in `OneDrive/Desktop/movie_bot/requirements.txt`. It can optionally initialize Firebase Admin when a valid `serviceAccountKey.json` is supplied in its expected location; without that file, its Firestore caching is disabled.

Do not commit service-account files, private keys, passwords, signing keystores, or other credentials. Keep secrets in local environment/configuration or GitHub Actions secrets as appropriate.

## Tests and CI

The repository contains tests for the Flutter app, download package, and Python backend, plus a build/lint workflow for the desktop frontend.

Typical Android checks, run from `OneDrive/Desktop/movie_bot/movie_app_android`:

```bash
flutter analyze
flutter test
```

Check the [GitHub Actions page](https://github.com/anonyemichael/NightFlix/actions) for the result of the latest workflow. A successful CI run verifies only the checks included in that run; it does not replace playback, file-export, sign-in, or network testing on a physical device.

## Known limitations and project status

The implementation audit records the current boundaries and outstanding verification work. In particular:

- Android and desktop feature parity is incomplete.
- Live Supabase sign-in and app-level cloud synchronization still need end-to-end device verification.
- Android storage export needs testing across real devices and document providers.
- External provider metadata access depends on provider availability and site policies. Metadata support does not imply playback or download support.
- Some download, playback, and network behaviors need broader real-device testing.

See [NIGHTFLIX_IMPLEMENTATION_AUDIT.md](NIGHTFLIX_IMPLEMENTATION_AUDIT.md) for the detailed feature matrix, implementation history, and verification notes.

## Contributing

Contributions and bug reports are welcome.

1. Fork the repository.
2. Create a focused branch: `git checkout -b feature/your-change`.
3. Make the change and add or update tests where appropriate.
4. Run the relevant checks.
5. Open a pull request with a clear description and test results.

Please do not commit downloaded media, personal data, generated build output, or credentials.

## Support

- [Report a bug or request a feature](https://github.com/anonyemichael/NightFlix/issues)
- [Browse the source code](https://github.com/anonyemichael/NightFlix)
- [View project builds](https://github.com/anonyemichael/NightFlix/actions)

## Author

**Anonye Michael Ayinterima**  
Computer Engineering student.

- GitHub: [@anonyemichael](https://github.com/anonyemichael)
- LinkedIn: [Anonye Michael](https://www.linkedin.com/in/anonye-michael-39112437b)

---

<p align="center">
  <strong>NightFlix</strong><br />
  Discover. Watch. Organize.
</p>
