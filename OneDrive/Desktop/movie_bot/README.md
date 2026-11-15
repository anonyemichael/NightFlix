# 🎬 NightFlix (Movie Bot)

A full-stack movie & anime streaming and downloading platform with an Electron desktop client, a React web interface, a Flutter Android app, a Python FastAPI backend, and an integrated high-speed Dart download/torrent engine.

> Browse movies, anime, and TV series — search, stream via torrent, download with multi-connection acceleration, track watch history, and manage your offline library.

---

## ✨ Features

| Feature | Description |
|---|---|
| 🔍 **Multi-Source Search** | Unified search across Cinemeta, TMDB, AniList GraphQL, OmniSave, Nyaa, and Archive.org |
| 🍿 **Torrent Streaming** | Stream torrents instantly via aria2 + WebTorrent with real-time video seeking |
| 🔊 **Audio Transcoder** | On-the-fly FFmpeg pipeline transcoding EAC3/DTS audio to AAC for seamless browser playback |
| 📺 **Web & Electron UI** | React + Vite frontend with dark glassmorphism design, custom video player, and Electron desktop packaging |
| 📥 **Downloads Manager** | Dedicated Downloads & Library dashboard with pause/resume and sparse disk allocation |
| 📱 **Android Native App** | Flutter WebView + native `media_kit`/libmpv player for advanced audio decoding & background torrent sandbox |
| ⚡ **Dart Download Engine** | High-throughput engine with 32-connection HTTP Range chunking, HLS stream extraction, and BitTorrent client |
| 🖥️ **Terminal Dashboard** | ANSI terminal UI (`movie_bot.py`) for lightweight CLI streaming on Windows |
| ☁️ **VPS Deployment** | Configured for dedicated Oracle Always-Free VPS (`84.8.152.134` / `nightflex`) |

---

## 🗂 Project Structure

```text
OneDrive/Desktop/movie_bot/
│
├── movie_bot.py              # Terminal dashboard (Windows CLI)
├── movie_bot.bat             # Launcher for the terminal bot
├── start_web.bat             # Launcher for web backend & frontend
├── Install_NightFlix.bat     # Windows desktop installer
├── Launch_NightFlix.bat      # Electron desktop launcher
├── deploy_to_stayhub.ps1     # Oracle VPS deploy script
├── requirements.txt          # Python dependencies
│
├── web/
│   ├── frontend/             # React + Vite + Electron UI
│   │   ├── src/
│   │   │   ├── App.jsx           # Main catalog & search view
│   │   │   ├── VideoPlayer.jsx   # Torrent & stream video player
│   │   │   ├── DownloadsPage.jsx # Downloads manager & local library
│   │   │   └── index.css         # Glassmorphism dark styling
│   │   ├── electron/             # Electron main & preload scripts
│   │   └── package.json          # Dependencies & build scripts
│   │
│   ├── backend/              # Python FastAPI REST API
│   │   ├── api.py                # REST endpoints, audio transcoding, torrent streaming
│   │   └── senpwai_integration.py # Dart engine bridge & stream resolver
│   │
│   └── backend_firebase/     # Optional Firebase Cloud Functions
│
├── movie_app_android/        # Flutter Android mobile app
│   ├── lib/                  # Dart source (WebView + libmpv native player)
│   ├── android/              # Native Android configs, Kotlin services, proguards
│   └── assets/dist/          # Offline-bundled web assets
│
└── movie_download_engine/    # Local copy of high-speed Dart engine
```

---

## 🚀 Getting Started

### 1. Launch NightFlix
From the repository root, run:
```powershell
.\start_nightflix.bat
```
Or from this folder:
```powershell
.\start_web.bat
```

### 2. Manual Setup

#### Backend (FastAPI)
```powershell
python -m venv .venv
.\.venv\Scripts\activate
pip install -r requirements.txt
python web\backend\api.py
```

#### Frontend (React / Vite)
```powershell
cd web\frontend
npm install
npm run dev
```

#### Desktop App
```powershell
cd web\frontend
npm run build
npm run electron:start
```
