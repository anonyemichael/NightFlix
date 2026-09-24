import urllib.request
import urllib.parse
import json
import ssl
import time
import threading
import subprocess
from pathlib import Path
import os
import re
from concurrent.futures import ThreadPoolExecutor, as_completed
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from fastapi.responses import HTMLResponse, Response
import uvicorn
import xmlrpc.client

import firebase_admin
from firebase_admin import credentials, firestore
from datetime import datetime, timezone

from senpwai_integration import get_senpwai_direct_links


app = FastAPI()

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

def sslctx():
    c = ssl.create_default_context()
    c.check_hostname = False
    c.verify_mode = ssl.CERT_NONE
    return c


BASE_DIR = Path(os.path.dirname(os.path.abspath(__file__))).parent.parent

# Initialize Firebase Admin
cred_path = BASE_DIR / "serviceAccountKey.json"
db = None
try:
    if cred_path.exists():
        cred = credentials.Certificate(str(cred_path))
        firebase_admin.initialize_app(cred)
        db = firestore.client()
        print("Firebase Admin initialized successfully.")
    else:
        print("WARNING: serviceAccountKey.json not found. Firestore caching disabled.")
except Exception as e:
    print(f"Failed to initialize Firebase Admin: {e}")


# ─────────────────────────────────────────────────────────────────────
# Aria2 RPC Client
# ─────────────────────────────────────────────────────────────────────
# Start aria2c in the background
try:
    subprocess.Popen(["aria2c", "--enable-rpc", "--rpc-listen-all=true", "--rpc-allow-origin-all"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(1) # wait for it to bind
except Exception as e:
    print(f"Failed to start aria2c: {e}")

class Aria2RPC:
    def __init__(self, host="127.0.0.1", port=6800):
        self.server = xmlrpc.client.ServerProxy(f"http://{host}:{port}/rpc")
    
    def add_uri(self, uri, dir_path=None):
        options = {}
        if dir_path:
            options['dir'] = dir_path
        return self.server.aria2.addUri([uri], options)
        
    def tell_active(self):
        return self.server.aria2.tellActive()
        
    def tell_waiting(self, offset, num):
        return self.server.aria2.tellWaiting(offset, num)
        
    def tell_stopped(self, offset, num):
        return self.server.aria2.tellStopped(offset, num)

aria2 = Aria2RPC()

# ─────────────────────────────────────────────────────────────────────
# Disk-backed cache for Cinemeta
# ─────────────────────────────────────────────────────────────────────
CINEMETA_CACHE_FILE = BASE_DIR / "cinemeta_cache.json"
try:
    with open(CINEMETA_CACHE_FILE, 'r') as f:
        _cinemeta_cache = json.load(f)
except:
    _cinemeta_cache = {}

def save_cinemeta_cache():
    try:
        with open(CINEMETA_CACHE_FILE, 'w') as f:
            json.dump(_cinemeta_cache, f)
    except:
        pass

def fetch_cinemeta(path: str):
    cache_key = path
    now = time.time()
    
    entry = _cinemeta_cache.get(cache_key)
    if entry and (now - entry.get("ts", 0)) < 43200:
        return entry["data"]
        
    url = f"https://v3-cinemeta.strem.io/catalog/{urllib.parse.quote(path, safe='/=')}"
    try:
        req = urllib.request.Request(url, headers={'User-Agent':'Mozilla/5.0'})
        with urllib.request.urlopen(req, timeout=8, context=sslctx()) as resp:
            data = json.loads(resp.read().decode())
            _cinemeta_cache[cache_key] = {"data": data, "ts": now}
            threading.Thread(target=save_cinemeta_cache).start()
            return data
    except Exception as e:
        print(f"Cinemeta error for {url}: {e}")
        if entry: return entry["data"]
        return {"metas": []}

@app.get("/api/search")
def api_search(query: str, type: str = "all", page: int = 0):
    results = []
    
    with ThreadPoolExecutor(max_workers=3) as executor:
        futures = []
        if type in ('all', 'movie'):
            futures.append(executor.submit(fetch_cinemeta, f"movie/top/search={query}.json"))
        if type in ('all', 'series'):
            futures.append(executor.submit(fetch_cinemeta, f"series/top/search={query}.json"))
        if type in ('all', 'anime'):
            futures.append(executor.submit(fetch_cinemeta, f"anime/top/search={query}.json"))
            
        for future in as_completed(futures):
            try:
                data = future.result()
                if data and "metas" in data:
                    results.extend(data["metas"])
            except Exception:
                pass
                
    results.sort(key=lambda x: str(x.get('year', '0')), reverse=True)
    limit = 50
    start = page * limit
    end = start + limit
    final = results[start:end]
    has_more = len(results) > end
    return {"results": final, "cached": True, "has_more": has_more}

@app.get("/api/trending")
def get_trending(page: int = 0):
    results = []
    data = fetch_cinemeta("movie/top.json")
    if data and "metas" in data:
        results.extend(data["metas"])
    limit = 50
    start = page * limit
    end = start + limit
    final = results[start:end]
    has_more = len(results) > end
    return {"results": final, "cached": True, "has_more": has_more}

# ─────────────────────────────────────────────────────────────────────
# Torrent APIs
# ─────────────────────────────────────────────────────────────────────
@app.get("/api/torrents/movie")
def get_movie_torrents(imdb_id: str):
    """Fetch torrents for an IMDB ID using Torrentio and YTS"""
    torrents = []
    # 1. Try Torrentio (No Cloudflare blocking usually)
    try:
        url = f"https://torrentio.strem.fun/stream/movie/{imdb_id}.json"
        req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0'})
        with urllib.request.urlopen(req, timeout=5, context=sslctx()) as resp:
            data = json.loads(resp.read().decode())
            for stream in data.get("streams", []):
                if not stream.get("infoHash") and not stream.get("url"):
                    continue
                magnet = stream.get("url")
                if not magnet and stream.get("infoHash"):
                    magnet = f"magnet:?xt=urn:btih:{stream.get('infoHash')}&dn={urllib.parse.quote(stream.get('title', 'Movie'))}&tr=udp://open.demonii.com:1337/announce"
                
                title = stream.get("title", "")
                quality = "Unknown"
                if "1080p" in title.lower(): quality = "1080p"
                elif "720p" in title.lower(): quality = "720p"
                elif "2160p" in title.lower() or "4k" in title.lower(): quality = "4K"
                
                size_match = re.search(r'([0-9\.]+)\s*(GB|MB)', title, re.IGNORECASE)
                size = size_match.group(0) if size_match else "Unknown"
                
                seed_match = re.search(r'👤\s*(\d+)', title)
                seeds = int(seed_match.group(1)) if seed_match else "?"
                
                torrents.append({
                    "quality": quality,
                    "size": size,
                    "seeds": seeds,
                    "peers": "?",
                    "url": magnet,
                    "magnet": magnet
                })
    except Exception as e:
        print(f"Torrentio error: {e}")

    # 2. Try YTS as fallback
    if not torrents:
        try:
            import cloudscraper
            scraper = cloudscraper.create_scraper(browser={'browser': 'chrome', 'platform': 'windows', 'mobile': False})
            resp = scraper.get(f"https://yts.mx/api/v2/list_movies.json?query_term={imdb_id}", timeout=5)
            data = resp.json()
            if data.get("data", {}).get("movies"):
                movie = data["data"]["movies"][0]
                for t in movie.get("torrents", []):
                    hash_val = t.get("hash", "")
                    m_title = urllib.parse.quote(movie.get("title", ""))
                    magnet = f"magnet:?xt=urn:btih:{hash_val}&dn={m_title}&tr=udp://open.demonii.com:1337/announce"
                    torrents.append({
                        "quality": t.get("quality"),
                        "size": t.get("size"),
                        "seeds": t.get("seeds"),
                        "peers": t.get("peers"),
                        "url": t.get("url"),
                        "magnet": magnet
                    })
        except Exception as e:
            print(f"YTS error: {e}")
            
    return {"torrents": torrents}

@app.get("/api/torrents/anime")
def get_anime_torrents(query: str):
    """Scrape Nyaa.si (very simple) and Senpwai (Gogoanime)"""
    import urllib.request
    import xml.etree.ElementTree as ET
    
    torrents = []
    
    # 1. Fetch from Senpwai
    try:
        senpwai_res = get_senpwai_direct_links(query)
        if senpwai_res and "torrents" in senpwai_res:
            torrents.extend(senpwai_res["torrents"])
    except Exception as e:
        print(f"Senpwai failed: {e}")
    
    # 2. Fetch from Nyaa.si
    q = urllib.parse.quote(query)
    url = f"https://nyaa.si/?page=rss&q={q}&c=1_2&f=0"
    try:
        req = urllib.request.Request(url, headers={'User-Agent':'Mozilla/5.0'})
        with urllib.request.urlopen(req, timeout=10, context=sslctx()) as resp:
            root = ET.fromstring(resp.read())
            for item in root.findall('./channel/item'):
                title = item.find('title').text
                link = item.find('link').text
                
                # Nyaa RSS includes a <nyaa:seeders> tag but ElementTree needs namespaces
                # So we just provide the basics
                torrents.append({
                    "quality": "HD", # Hard to guess without regex
                    "title": title,
                    "url": link,
                    "magnet": link,
                    "size": "Unknown",
                    "seeds": "?",
                    "peers": "?"
                })
            return {"torrents": torrents[:10]} # Return top 10
    except Exception as e:
        print(f"Nyaa error: {e}")
    return {"torrents": []}

@app.get("/api/download")
def download_torrent(magnet: str):
    downloads_dir = str(BASE_DIR / "downloads")
    os.makedirs(downloads_dir, exist_ok=True)
    try:
        gid = aria2.add_uri(magnet, downloads_dir)
        return {"status": "success", "gid": gid}
    except Exception as e:
        return {"status": "error", "message": str(e)}

@app.get("/api/downloads")
def get_downloads():
    try:
        active = aria2.tell_active()
        waiting = aria2.tell_waiting(0, 100)
        stopped = aria2.tell_stopped(0, 100)
        
        all_downloads = []
        for d in active + waiting + stopped:
            total = int(d.get('totalLength', 1))
            completed = int(d.get('completedLength', 0))
            prog = (completed / total) * 100 if total > 0 else 0
            
            name = "Unknown"
            if d.get('bittorrent', {}).get('info', {}).get('name'):
                name = d['bittorrent']['info']['name']
            elif d.get('files') and len(d['files']) > 0 and d['files'][0].get('path'):
                name = os.path.basename(d['files'][0]['path'])
                
            all_downloads.append({
                "gid": d.get("gid"),
                "name": name,
                "status": d.get("status"),
                "progress": prog,
                "downloadSpeed": int(d.get('downloadSpeed', 0))
            })
            
        return {"downloads": all_downloads}
    except Exception as e:
        return {"error": str(e)}


@app.get("/api/searchMovie")
def search_movie(imdb_id: str):
    cache_id = f"movie_{imdb_id}"
    
    if db:
        try:
            doc = db.collection('movies_cache').document(cache_id).get()
            if doc.exists:
                data = doc.to_dict()
                timestamp = data.get('timestamp')
                if timestamp and (datetime.now(timezone.utc).timestamp() - timestamp) < 604800:
                    return {"torrents": data.get('torrents', []), "source": "database"}
        except Exception as e:
            print(f"Firestore read error: {e}")
            
    t_data = get_movie_torrents(imdb_id)
    torrents = t_data.get('torrents', [])
    
    if db and torrents:
        try:
            db.collection('movies_cache').document(cache_id).set({
                "torrents": torrents,
                "timestamp": datetime.now(timezone.utc).timestamp()
            })
        except Exception as e:
            print(f"Firestore write error: {e}")
            
    return {"torrents": torrents, "source": "live"}

@app.get("/api/searchAnime")
def search_anime(query: str):
    clean_query = re.sub(r'[\.\-\_\\[\\]\(\)\:]', ' ', query).strip().lower()
    cache_id = f"anime_{clean_query.replace(' ', '_')}"
    
    if db:
        try:
            doc = db.collection('movies_cache').document(cache_id).get()
            if doc.exists:
                data = doc.to_dict()
                timestamp = data.get('timestamp')
                if timestamp and (datetime.now(timezone.utc).timestamp() - timestamp) < 604800:
                    return {"torrents": data.get('torrents', []), "source": "database"}
        except Exception as e:
            print(f"Firestore read error: {e}")
            
    t_data = get_anime_torrents(query)
    torrents = t_data.get('torrents', [])
    
    if db and torrents:
        try:
            db.collection('movies_cache').document(cache_id).set({
                "torrents": torrents,
                "timestamp": datetime.now(timezone.utc).timestamp()
            })
        except Exception as e:
            print(f"Firestore write error: {e}")
            
    return {"torrents": torrents, "source": "live"}

@app.get("/api/health")
def health():
    return {"status": "ok", "mode": "torrent"}

# Mount frontend
frontend_dir = BASE_DIR / "web" / "frontend" / "dist"
if frontend_dir.exists():
    @app.get("/")
    async def serve_index():
        with open(frontend_dir / "index.html", "r", encoding="utf-8") as f:
            content = f.read()
        return Response(content=content, media_type="text/html", headers={"Cache-Control": "no-store, no-cache, must-revalidate, max-age=0"})
    
    app.mount("/", StaticFiles(directory=str(frontend_dir)), name="frontend")

if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=8000)
