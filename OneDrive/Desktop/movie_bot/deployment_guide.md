# Movie Bot Architecture & Deployment Guide

> **VPS migration (2026-11-14):** This backend now runs on its own Oracle Always-Free VPS at **84.8.152.134** (SSH alias **`nightflex`**, user `ubuntu`, key `~/.ssh/nightflex.key`). It was previously co-hosted with the FXAlexG trading bot on `152.67.157.192`; that box is now **trading-only** and this project no longer has anything deployed there. The retired aliases `stayhub-gh` / `stayhub-bot` both map to the new `nightflex` box.

## 1. System Architecture
MovieBot operates using a Hybrid Load-Balanced Backend to minimize request pressure and bypass Firebase free tier quotas. 

- **Frontend**: Electron application built with React/Vite.
- **Backend 1**: Firebase Cloud Functions (HTTPS API).
- **Backend 2**: Python FastAPI Server running on the VPS (`stayhub-gh`).
- **Database**: Firebase Firestore (`cesa-dues-9a267` project).

Both backends serve torrent metadata and write actively to the `movies_cache` Firestore collection. The Electron frontend randomly splits its requests (50/50) between both backends.

## 2. Server Configuration (`stayhub-gh`)
The VPS server handles Python background jobs (using `aria2c` for torrent orchestration) and functions as the secondary API endpoint for the frontend.

**To successfully interact with the Firestore database, the VPS requires a Service Account Key.**
1. Downloaded from Firebase Console -> Project Settings -> Service Accounts.
2. Saved directly into the `movie_bot` directory on the server as `serviceAccountKey.json`.
3. The Python app (`api.py`) automatically initializes the `firebase_admin` SDK if this file is present.

## 3. Deployment Process
Deployments to the VPS are handled using the `deploy_to_stayhub.ps1` PowerShell script.

**What the script does:**
1. Packages the `web` folder, `requirements.txt`, `movie_bot.py`, and crucially, the `serviceAccountKey.json` into a tarball (`movie_bot_deploy_new.tar.gz`).
2. Uploads the tarball to the `stayhub-gh` alias via SCP.
3. SSHs into the server and executes the following setup commands:
   - Extracts the tarball.
   - Installs system dependencies (`aria2`).
   - Sets up the Python virtual environment and installs `requirements.txt` (which now includes `firebase-admin`).
   - Generates a systemd daemon service (`movie_bot.service`).
   - Reloads and restarts the service.

**To Deploy Updates:**
Simply run:
```powershell
.\deploy_to_stayhub.ps1
```
Ensure your `~/.ssh/config` has an entry for `stayhub-gh` pointing to the VPS IP address (`150.230.115.216` or similar) with the correct SSH keys.
