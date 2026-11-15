# NightFlix (with Integrated High-Speed Movie & Anime Engine)

NightFlix is an end-to-end streaming, discovery, and downloading platform for Movies, Anime, and TV Series. It combines a React web dashboard, an Electron desktop client, a Flutter mobile app, a FastAPI backend, and a custom Dart high-throughput download and torrent engine.

> **Hosting (2026-11-14):** The backend + download engine run on a dedicated Oracle Always-Free VPS **84.8.152.134** (SSH alias **`nightflex`**, user `ubuntu`, key `~/.ssh/nightflex.key`). It formerly shared the `152.67.157.192` box with the FXAlexG trading bot; that box is now trading-only.

---

## 🏗️ Architecture & Component Integration

```mermaid
flowchart TD
    User["User Interface (Web / Electron Desktop / Android App / Terminal)"] --> API["FastAPI Backend (web/backend/api.py)"]
    API --> EngineBridge["Engine Bridge (senpwai_integration.py)"]
    API --> AudioTranscode["FFmpeg Audio Transcoder (EAC3/DTS -> AAC)"]
    API --> TorrentStream["Aria2 & WebTorrent Streaming Engine"]
    EngineBridge --> DartEngine["Dart Movie & Anime Engine (movie_download_engine)"]

    subgraph MultiSource ["Multi-Source Resolvers"]
        DartEngine --> OmniSave["OmniSave (videodownloader.site)"]
        DartEngine --> Nyaa["Nyaa Anime RSS Swarm"]
        DartEngine --> AniList["AniList GraphQL Discovery"]
        DartEngine --> Archive["Internet Archive (archive.org)"]
        DartEngine --> NASA["NASA Motion Picture Archive"]
        DartEngine --> Wikimedia["Wikimedia Commons"]
        DartEngine --> TVMaze["TVMaze Metadata & IMDb"]
    end

    subgraph DownloadCore ["High-Speed Download Pipelines"]
        DartEngine --> RangeHTTP["32-Connection HTTP Range Engine (29 MB/s)"]
        DartEngine --> BitTorrent["Automated P2P BitTorrent Client"]
        DartEngine --> HLSEngine["HLS / M3U8 Stream Downloader & Segment Merger"]
        RangeHTTP --> SparseDisk["OffsetFileWriter (Sparse Storage & Pre-Allocation)"]
        BitTorrent --> SparseDisk
        HLSEngine --> SparseDisk
    end
```

---

## ✨ Key Platform Features

| Component | Capabilities |
|---|---|
| 🌐 **Web & Desktop UI** | Modern glassmorphism React/Vite dashboard, Electron desktop client with system tray, custom video player with subtitle support and playback resumption. |
| 📥 **Downloads Manager** | Dedicated Downloads page (`DownloadsPage.jsx`) with pause/resume, multi-threaded range chunking, and local library indexing. |
| 📱 **Android App** | Flutter WebView wrapper with offline asset bundling, background torrent sandbox (`SandboxService.kt`), and native `media_kit`/libmpv player for advanced Dolby/DTS audio decoding. |
| 🔊 **Audio Transcoder** | On-the-fly FFmpeg pipeline that automatically transcodes unsupported browser codecs (EAC3, AC3, DTS) into clean stereo AAC streams. |
| ⚡ **Dart Download Engine** | Multi-source resolution across 7+ providers, 32-connection HTTP range requests, HLS stream extraction, and built-in P2P BitTorrent wire protocol. |
| 🖥️ **Terminal Dashboard** | ANSI-powered CLI interface (`movie_bot.py`) for low-overhead terminal browsing and streaming. |

---

## 🚀 Quick Start

### 1. Launch NightFlix Full-Stack (Web + API)
Double-click `start_nightflix.bat` or run:
```powershell
.\start_nightflix.bat
```
This boots up:
- The FastAPI Backend on `http://localhost:8000`
- The React / Vite Frontend on `http://localhost:5173`

---

### 2. Desktop Installation & Launch
To install NightFlix to your Desktop and Start Menu:
```powershell
cd OneDrive\Desktop\movie_bot
.\Install_NightFlix.bat
```
Or launch the packaged Electron app directly:
```powershell
cd OneDrive\Desktop\movie_bot
.\Launch_NightFlix.bat
```

---

### 3. Run the Integrated Dart Engine Directly
```powershell
cd movie_download_engine

# Search across all sources:
dart run bin/movie_downloader.dart search "Jujutsu Kaisen"

# Download with automated stream/torrent fallback:
dart run bin/movie_downloader.dart download "Dune" --res 1080 --conns 8

# Download an HLS streaming video (.m3u8):
dart run bin/movie_downloader.dart stream "https://example.com/video.m3u8" --out movie.mp4

# Download any BitTorrent file:
dart run bin/movie_downloader.dart torrent "https://nyaa.si/download/2177350.torrent" --conns 8
```

---

### 4. Deploying Backend to Oracle VPS (`nightflex`)
To deploy updates to the production VPS (`84.8.152.134`):
```powershell
cd OneDrive\Desktop\movie_bot
.\deploy_to_stayhub.ps1
```

---

## 📁 Repository Structure

```text
NightFlix/
├── movie_download_engine/              # High-throughput Dart Movie/Anime/Torrent engine
│   ├── bin/movie_downloader.dart       # CLI & JSON API interface
│   ├── lib/anime/                      # AniList GraphQL, Anitomy parser, Nyaa RSS
│   ├── lib/torrent/                    # Bencode, SHA-1 info_hash, UDP/HTTP trackers, peer wire
│   ├── lib/engine/                     # 32-conn Range engine, HLS downloader, web stream sniffer
│   ├── lib/sources/                    # OmniSave, Archive, TVMaze, NASA, Wikimedia
│   └── test/                           # Bencode, Anime, Search, HLS unit/integration tests
├── OneDrive/Desktop/movie_bot/
│   ├── movie_app_android/             # Flutter Android app (libmpv native player + WebView)
│   ├── web/backend/                    # FastAPI server (api.py & senpwai_integration.py)
│   ├── web/frontend/                   # React/Vite + Electron web & desktop application
│   ├── movie_bot.py                    # Terminal dashboard interface
│   ├── Install_NightFlix.bat           # Desktop installer script
│   ├── Launch_NightFlix.bat            # Electron desktop launcher
│   └── deploy_to_stayhub.ps1           # Oracle VPS automated deployment
├── start_nightflix.bat                 # One-click launcher for frontend + backend
└── .gitignore                          # Root ignore rules for media, caches, and build artifacts
```
