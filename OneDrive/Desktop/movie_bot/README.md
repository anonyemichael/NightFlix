# 🎬 Movie Bot

A full-stack movie & anime streaming assistant with a terminal dashboard, a React web interface, a Python FastAPI backend, and an Android WebView wrapper.

> Browse movies, anime, and TV series — search, stream via torrent, track your watch history, and manage a watchlist. Works on **Windows (terminal + web)** and **Android**.

---

## ✨ Features

| Feature | Description |
|---|---|
| 🔍 **Smart Search** | Search movies, anime and TV series by title via Cinemeta / TMDB metadata |
| 🍿 **Torrent Streaming** | Stream content directly using aria2 + WebTorrent — no manual download needed |
| 📺 **Web UI** | Beautiful React + Vite frontend with glass-morphism design, dark mode, and mobile support |
| 📱 **Android App** | Flutter-wrapped WebView app for your phone |
| 🗂 **Watch History** | Automatically logs everything you watch |
| 📌 **Watchlist** | Save titles to watch later |
| 🖥 **Terminal Dashboard** | Full-featured terminal UI for power users (Windows) |
| 🔥 **Firebase Integration** | Optional Firestore backend for cross-device sync |
| 🎌 **Anime Support** | Integrated anime search with direct streaming links |

---

## 🗂 Project Structure

```
movie_bot/
│
├── movie_bot.py              # Terminal dashboard (Windows CLI)
├── movie_bot.bat             # One-click launcher for the terminal bot
├── movie_bot_startup.vbs     # Silent background launcher (Windows startup)
├── start_web.bat             # Launcher for the web app
├── requirements.txt          # Python dependencies
│
├── web/
│   ├── frontend/             # React + Vite web UI
│   │   ├── src/
│   │   │   ├── App.jsx       # Main app component (routing, movie grid, detail)
│   │   │   ├── VideoPlayer.jsx  # Torrent video player component
│   │   │   ├── index.css     # Global styles (glassmorphism, dark theme)
│   │   │   └── main.jsx      # React entry point
│   │   ├── index.html        # HTML shell
│   │   ├── vite.config.js    # Vite build config
│   │   └── package.json      # Frontend dependencies
│   │
│   ├── backend/              # Python FastAPI REST API
│   │   ├── api.py            # Main API server (search, torrents, history, watchlist)
│   │   └── senpwai_integration.py  # Anime direct-link resolver
│   │
│   └── backend_firebase/     # Firebase Cloud Functions (optional cloud backend)
│       └── functions/
│           └── index.js      # Cloud Functions (movie search, torrent caching)
│
└── movie_app_android/        # Flutter Android app (WebView wrapper)
    ├── lib/                  # Dart source
    ├── android/              # Android-specific config
    └── pubspec.yaml          # Flutter dependencies
```

---

## 🚀 Getting Started

### Prerequisites

- **Python 3.10+**
- **Node.js 18+** and npm
- **aria2** (bundled, Windows only — for torrent downloads)
- **Flutter SDK** (only for Android app build)

---

### 1. Python Backend (Web API)

```bash
# Install dependencies
pip install -r requirements.txt

# Start the FastAPI backend
cd web/backend
uvicorn api:app --reload --port 8000
```

The API will be available at `http://localhost:8000`.

---

### 2. React Frontend (Web UI)

```bash
cd web/frontend

# Install npm packages
npm install

# Start dev server
npm run dev
```

Open `http://localhost:5173` in your browser.

---

### 3. Terminal Bot (Windows)

```bash
# Double-click movie_bot.bat  OR run directly:
python movie_bot.py
```

Controls:
- Arrow keys / `j` `k` — Navigate
- `Enter` — Select / play
- `s` — Search
- `h` — History
- `w` — Watchlist
- `q` — Quit

---

### 4. Android App

```bash
cd movie_app_android

# Build APK
flutter build apk --release

# Install on connected device
flutter install
```

The APK will be at `build/app/outputs/flutter-apk/app-release.apk`.

---

## ⚙️ Configuration

### Firebase (optional)

If you want cloud sync via Firestore:

1. Create a Firebase project at [console.firebase.google.com](https://console.firebase.google.com)
2. Download your `serviceAccountKey.json` and place it in the project root (**never commit this file**)
3. Set your Firebase config in `web/backend_firebase/.firebaserc`
4. Deploy Cloud Functions: `cd web/backend_firebase && firebase deploy --only functions`

### aria2

The project uses [aria2](https://aria2.github.io/) for fast multi-connection torrent downloads. The Windows binary is expected at:

```
aria2/aria2-1.37.0-win-64bit-build1/aria2c.exe
```

This folder is excluded from git (binary). Download aria2 from the [official releases](https://github.com/aria2/aria2/releases) and place it there.

---

## 🔒 Security Notes

> [!CAUTION]
> - **Never commit `serviceAccountKey.json`** — it contains your Firebase private key.
> - The `.gitignore` already excludes it, but double-check before pushing.
> - The API uses CORS `allow_origins=["*"]` — restrict this for production deployments.

---

## 🛠 Tech Stack

| Layer | Technology |
|---|---|
| Terminal UI | Python (custom ANSI renderer) |
| Web Frontend | React 18, Vite, CSS3 (glassmorphism) |
| Web Backend | Python FastAPI, Uvicorn |
| Cloud Backend | Firebase Cloud Functions (Node.js) |
| Database | Firestore (cloud) + SQLite (local cache) |
| Torrent Engine | aria2c + WebTorrent |
| Android | Flutter + WebView |
| Fonts | Outfit, Bebas Neue (Google Fonts) |

---

## 📸 Screenshots

> Web UI — dark glassmorphism design with movie grid, search, and detail view.

---

## 📄 License

MIT — use freely, attribution appreciated.
