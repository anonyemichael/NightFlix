import asyncio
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
import shutil
import socket
import zlib
from concurrent.futures import ThreadPoolExecutor, as_completed, TimeoutError as FutureTimeout
from fastapi import FastAPI, Request, HTTPException
from fastapi.concurrency import run_in_threadpool
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.staticfiles import StaticFiles
from fastapi.responses import HTMLResponse, Response, StreamingResponse, RedirectResponse, JSONResponse
import uvicorn
import xmlrpc.client
import sys

_backend_dir = os.path.dirname(os.path.abspath(__file__))
if _backend_dir not in sys.path:
    sys.path.insert(0, _backend_dir)

from datetime import datetime, timezone

from provider_registry import router as provider_registry_router
from provider_metadata import fetch_provider_metadata, ProviderMetadataError
from provider_catalog import fetch_provider_catalogue
from saved_links_store import SavedLinksStore, is_local_client_host
from security_utils import sslctx

try:
    from senpwai_integration import get_senpwai_direct_links
except ImportError:
    from web.backend.senpwai_integration import get_senpwai_direct_links


app = FastAPI()
app.include_router(provider_registry_router)




@app.get("/api/providers/catalogue")
async def provider_catalogue_endpoint(request: Request, url: str, limit: int = 40):
    _require_local_saved_links_client(request)
    try:
        return await run_in_threadpool(fetch_provider_catalogue, url, limit)
    except ProviderMetadataError as exc:
        raise HTTPException(status_code=exc.status_code, detail={"code": exc.code, "message": str(exc)}) from exc

@app.get("/api/providers/metadata")
async def provider_metadata_endpoint(request: Request, url: str):
    _require_local_saved_links_client(request)
    try:
        return await run_in_threadpool(fetch_provider_metadata, url)
    except ProviderMetadataError as exc:
        raise HTTPException(status_code=exc.status_code, detail={"code": exc.code, "message": str(exc)}) from exc

# Only NightFlix itself may drive the API: the Vite/web UI on a local port, and
# the packaged Electron app (file:// pages send Origin "null"). With "*", any web
# page open in the browser (including the embed servers' ads) could queue
# downloads or delete the library through 127.0.0.1:8000.
LOCAL_ORIGIN_RE = r"^https?://(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$"
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=LOCAL_ORIGIN_RE,
    allow_origins=["null"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.middleware("http")
async def _block_foreign_writes(request: Request, call_next):
    # CORS only hides responses; a cross-site form POST still reaches the handler.
    # Refuse state-changing requests that a browser marks as coming from elsewhere.
    origin = request.headers.get("origin")
    if request.method in ("POST", "PUT", "PATCH", "DELETE") and origin and origin != "null" \
            and not re.match(LOCAL_ORIGIN_RE, origin):
        return JSONResponse({"status": "error", "message": "Forbidden origin"}, status_code=403)
    # The backend moves to another port when 8000 is taken; links it hands out
    # (stream/download URLs) must point at the port it actually runs on
    global API_ORIGIN, API_PORT
    port = request.url.port
    if port and port != API_PORT and request.url.hostname in ("127.0.0.1", "localhost"):
        API_PORT = port
        API_ORIGIN = f"http://127.0.0.1:{port}"
    return await call_next(request)
app.add_middleware(GZipMiddleware, minimum_size=2048)


BASE_DIR = Path(os.path.dirname(os.path.abspath(__file__))).parent.parent
# Keep writable runtime state outside the packaged application directory.
APP_DATA_DIR = Path(os.environ.get("NIGHTFLIX_DATA_DIR", str(BASE_DIR))).expanduser()
APP_DATA_DIR.mkdir(parents=True, exist_ok=True)

# Initialize Firebase Admin
cred_path = BASE_DIR / "serviceAccountKey.json"
db = None
try:
    if cred_path.exists():
        # Imported lazily: firebase_admin costs ~0.6s to import and is unused without a key
        import firebase_admin
        from firebase_admin import credentials, firestore
        cred = credentials.Certificate(str(cred_path))
        firebase_admin.initialize_app(cred)
        db = firestore.client()
        print("Firebase Admin initialized successfully.")
    else:
        print("WARNING: serviceAccountKey.json not found. Firestore caching disabled.")
except Exception as e:
    print(f"Failed to initialize Firebase Admin: {e}")


# ─────────────────────────────────────────────────────────────────────
# Aria2 RPC Client & High-Speed Swarm Engine
# ─────────────────────────────────────────────────────────────────────
PUBLIC_TRACKERS = [
    "udp://tracker.opentrackr.org:1337/announce",
    "udp://open.stealth.si:80/announce",
    "udp://tracker.torrent.eu.org:451/announce",
    "udp://explodie.org:6969/announce",
    "udp://tracker.openbittorrent.com:6969/announce",
    "udp://opentracker.i2p.rocks:6969/announce",
    "udp://tracker.cyberia.is:6969/announce",
    "https://tracker.tamersunion.org:443/announce",
    "https://tracker.gbitt.info:443/announce",
    "https://open.tracker.cl:1337/announce"
]
PUBLIC_TRACKERS_STR = ",".join(PUBLIC_TRACKERS)

# aria2 state survives restarts: DHT routing tables (fast peer discovery on launch)
# and the session file (unfinished downloads resume instead of being orphaned).
ARIA2_STATE_DIR = APP_DATA_DIR / "aria2_state"
ARIA2_BINARY = os.environ.get("NF_ARIA2_BINARY") or shutil.which("aria2c") or "aria2c"
ARIA2_SESSION = ARIA2_STATE_DIR / "session.txt"
TRACKERS_FILE = ARIA2_STATE_DIR / "trackers.txt"
TRACKERS_URL = "https://cdn.jsdelivr.net/gh/ngosang/trackerslist@master/trackers_best.txt"
TRACKERS_MAX_AGE = 24 * 3600
BT_LISTEN_PORT = 51413
os.makedirs(ARIA2_STATE_DIR, exist_ok=True)
SAVED_LINKS_STORE = SavedLinksStore(ARIA2_STATE_DIR / "saved_links.json")
if not ARIA2_SESSION.exists():
    ARIA2_SESSION.touch()

# ── User settings: where downloads go and how aria2 paces them ───────
SETTINGS_FILE = ARIA2_STATE_DIR / "settings.json"
_settings_lock = threading.Lock()


def _windows_downloads_folder():
    """The user's real Downloads folder (it can be moved to another drive, so
    ask Windows rather than assuming ~/Downloads)."""
    try:
        import ctypes
        import uuid
        guid = uuid.UUID("374DE290-123F-4565-9164-39C4925E467B")  # FOLDERID_Downloads
        out = ctypes.c_wchar_p()
        if ctypes.windll.shell32.SHGetKnownFolderPath(ctypes.c_char_p(guid.bytes_le), 0, None, ctypes.byref(out)) == 0:
            path = out.value
            ctypes.windll.ole32.CoTaskMemFree(out)
            return Path(path)
    except Exception:
        pass
    return Path.home() / "Downloads"


DEFAULT_DOWNLOAD_DIR = _windows_downloads_folder() / "NightFlix"


def _load_settings():
    s = {"downloadDir": str(DEFAULT_DOWNLOAD_DIR), "maxConcurrent": 3, "speedLimitKBps": 0}
    try:
        saved = json.loads(SETTINGS_FILE.read_text(encoding="utf-8"))
        if isinstance(saved, dict):
            s.update({k: saved[k] for k in s if k in saved})
    except (OSError, ValueError):
        pass
    return s


SETTINGS = _load_settings()
DOWNLOADS_DIR = Path(SETTINGS["downloadDir"])
os.makedirs(DOWNLOADS_DIR, exist_ok=True)

# aria2's RPC can write files anywhere (e.g. the Startup folder), so it must not
# accept commands from web pages: require a secret. Persisted so an aria2 that
# outlives a backend restart still accepts the new backend.
_secret_file = ARIA2_STATE_DIR / "rpc_secret.txt"
try:
    _rpc_secret = _secret_file.read_text(encoding="utf-8").strip()
except OSError:
    _rpc_secret = ""
if len(_rpc_secret) < 32:
    _rpc_secret = os.urandom(24).hex()
    _secret_file.write_text(_rpc_secret, encoding="utf-8")
ARIA2_TOKEN = f"token:{_rpc_secret}"


def _load_trackers():
    """Hard-coded trackers plus the cached community list (refreshed daily)."""
    global PUBLIC_TRACKERS_STR
    extra = []
    try:
        extra = [l.strip() for l in TRACKERS_FILE.read_text(encoding="utf-8").splitlines()
                 if l.strip().startswith(("udp://", "http://", "https://"))]
    except OSError:
        pass
    merged = list(dict.fromkeys(extra + PUBLIC_TRACKERS))
    PUBLIC_TRACKERS_STR = ",".join(merged)
    return merged


def _refresh_trackers():
    try:
        if TRACKERS_FILE.exists() and time.time() - TRACKERS_FILE.stat().st_mtime < TRACKERS_MAX_AGE:
            return
        req = urllib.request.Request(TRACKERS_URL, headers={'User-Agent': 'Mozilla/5.0'})
        with urllib.request.urlopen(req, timeout=8, context=sslctx()) as resp:
            text = resp.read().decode("utf-8", "ignore")
        if "announce" not in text:
            return
        tmp = TRACKERS_FILE.with_suffix(".tmp")
        tmp.write_text(text, encoding="utf-8")
        os.replace(tmp, TRACKERS_FILE)
        _load_trackers()
        if aria2_port_open():
            aria2.server.aria2.changeGlobalOption({"bt-tracker": PUBLIC_TRACKERS_STR})
    except Exception as e:
        print(f"Tracker list refresh failed: {e}")


_load_trackers()

ARIA2_HOST, ARIA2_PORT = "127.0.0.1", 6800
_aria2_spawn_lock = threading.Lock()
_aria2_last_spawn = 0.0


def aria2_port_open(timeout=0.25):
    """Fast liveness probe. A refused connect on Windows takes ~2s through
    xmlrpc, so check the socket first with a tight timeout."""
    try:
        with socket.create_connection((ARIA2_HOST, ARIA2_PORT), timeout=timeout):
            return True
    except OSError:
        return False


def _replace_unsecured_aria2():
    """An aria2 started by an older NightFlix (no RPC secret) rejects our token.
    Shut it down so it is respawned with the secret; returns True if it did."""
    proxy = xmlrpc.client.ServerProxy(f"http://{ARIA2_HOST}:{ARIA2_PORT}/rpc", transport=TimeoutTransport(timeout=3.0))
    try:
        # A secured aria2 rejects calls without the token; an unsecured one
        # accepts them (and silently ignores a token, so test without it)
        proxy.aria2.getVersion()
    except xmlrpc.client.Fault:
        return False  # already requires a secret
    except Exception:
        return False
    try:
        proxy.aria2.saveSession()
        proxy.aria2.forceShutdown()
    except Exception:
        return False
    for _ in range(50):
        if not aria2_port_open():
            return True
        time.sleep(0.1)
    return True


def start_aria2_process():
    global _aria2_last_spawn
    with _aria2_spawn_lock:
        if aria2_port_open() and not _replace_unsecured_aria2():
            return
        # Don't respawn more than once every 10s if aria2c keeps failing
        if time.time() - _aria2_last_spawn < 10:
            return
        _aria2_last_spawn = time.time()
        cmd = [
            ARIA2_BINARY,
            "--enable-rpc",
            "--rpc-listen-all=false",
            f"--rpc-secret={_rpc_secret}",
            "--allow-overwrite=false",
            "--auto-file-renaming=false",
            "--file-allocation=none",
            # Resume uses the .aria2 control file; a full re-hash on every add is slow
            "--check-integrity=false",
            "--enable-dht=true",
            "--enable-dht6=true",
            f"--dht-file-path={ARIA2_STATE_DIR / 'dht.dat'}",
            f"--dht-file-path6={ARIA2_STATE_DIR / 'dht6.dat'}",
            f"--listen-port={BT_LISTEN_PORT}",
            f"--dht-listen-port={BT_LISTEN_PORT}",
            "--enable-peer-exchange=true",
            "--enable-upnp=true",
            "--bt-enable-lpd=true",
            f"--bt-max-peers={max(300, min(600, (os.cpu_count() or 4) * 50))}",
            "--bt-request-peer-speed-limit=100M",
            "--bt-tracker-connect-timeout=10",
            "--bt-tracker-timeout=10",
            "--disk-cache=128M",
            f"--dir={DOWNLOADS_DIR}",
            f"--max-concurrent-downloads={int(SETTINGS['maxConcurrent'])}",
            f"--max-overall-download-limit={int(SETTINGS['speedLimitKBps'])}K",
            "--max-connection-per-server=32",
            "--split=32",
            "--min-split-size=1M",
            "--seed-time=0",
            f"--input-file={ARIA2_SESSION}",
            f"--save-session={ARIA2_SESSION}",
            "--save-session-interval=30",
            f"--bt-tracker={PUBLIC_TRACKERS_STR}"
        ]
        try:
            flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
            subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=flags)
        except Exception as e:
            print(f"Failed to start aria2c: {e}")
            return
    # Wait (outside the lock) for the RPC port to come up
    for _ in range(20):
        if aria2_port_open():
            return
        time.sleep(0.1)

# ── Stream engine (Node + WebTorrent) ────────────────────────────────
# Used for Watch: it downloads whatever range the player asks for first, so
# seeking works while the file is still downloading. aria2 keeps Downloads.
STREAM_ENGINE_PORT = 8002
STREAM_ENGINE_SCRIPT = Path(os.environ.get("NF_STREAM_ENGINE_SCRIPT", str(BASE_DIR / "apps" / "desktop" / "scripts" / "stream-engine.mjs")))
STREAM_CACHE_DIR = APP_DATA_DIR / "stream_cache"
_engine_spawn_lock = threading.Lock()
_engine_last_spawn = 0.0
ENGINE_TOKEN = os.urandom(16).hex()  # only this backend may add torrents to the engine


def stream_engine_up(timeout=0.25):
    try:
        with socket.create_connection(("127.0.0.1", STREAM_ENGINE_PORT), timeout=timeout):
            return True
    except OSError:
        return False


def start_stream_engine(wait=True):
    global _engine_last_spawn
    electron_node = os.environ.get("NF_ELECTRON_RUN_AS_NODE") == "1"
    node = os.environ.get("NF_NODE_BINARY") or shutil.which("node")
    if not node or (not electron_node and not STREAM_ENGINE_SCRIPT.exists()):
        return False
    with _engine_spawn_lock:
        if stream_engine_up():
            return True
        if time.time() - _engine_last_spawn < 10:
            return False
        _engine_last_spawn = time.time()
        env = dict(os.environ, NF_STREAM_PORT=str(STREAM_ENGINE_PORT), NF_STREAM_CACHE=str(STREAM_CACHE_DIR),
                   NF_TRACKERS=PUBLIC_TRACKERS_STR, NF_PARENT_PID=str(os.getpid()),
                   NF_ENGINE_TOKEN=ENGINE_TOKEN)
        if electron_node:
            env["ELECTRON_RUN_AS_NODE"] = "1"
        engine_cwd = os.environ.get("NF_NODE_CWD") or str(STREAM_ENGINE_SCRIPT.parent.parent)
        try:
            log = open(ARIA2_STATE_DIR / "stream-engine.log", "ab")
            subprocess.Popen([node, str(STREAM_ENGINE_SCRIPT)], cwd=engine_cwd,
                             env=env, stdout=log, stderr=subprocess.STDOUT,
                             creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        except Exception as e:
            print(f"Failed to start stream engine: {e}")
            return False
    for _ in range(30 if wait else 0):
        if stream_engine_up():
            return True
        time.sleep(0.1)
    return stream_engine_up()


def _engine_json(path, timeout=4):
    req = urllib.request.Request(f"http://127.0.0.1:{STREAM_ENGINE_PORT}{path}")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode())


def engine_prepare(magnet, name=None, file_idx=None):
    """prepare_stream response backed by the stream engine, or None to fall back."""
    if not stream_engine_up() and not start_stream_engine():
        return None
    q = {"magnet": magnet, "name": name or "", "token": ENGINE_TOKEN}
    if file_idx is not None and file_idx >= 0:
        q["fileIdx"] = str(file_idx)
    try:
        st = _engine_json("/add?" + urllib.parse.urlencode(q))
    except Exception as e:
        print(f"Stream engine error: {e}")
        return None
    if st.get("state") in ("error", "unknown"):
        return None
    peers, speed = int(st.get("peers") or 0), int(st.get("speed") or 0)
    speed_str = f"{format_bytes(speed)}/s" if speed > 0 else "Connecting..."
    if st.get("state") != "ready":
        return {"status": "buffering", "progress": 0, "bufferedBytes": 0, "totalBytes": 0,
                "speed": speed_str, "seeds": peers, "source": "stream_engine",
                "message": f"Fetching torrent info ({peers} peers)..."}
    total, done = int(st.get("length") or 0), int(st.get("downloaded") or 0)
    pct = round(done / total * 100, 1) if total else 0
    base = {"progress": pct, "bufferedBytes": done, "totalBytes": total, "speed": speed_str,
            "seeds": peers, "fileName": st.get("name") or name, "source": "stream_engine"}
    if st.get("headReady"):
        return {**base, "status": "ready", "streamUrl": st["url"], "downloadUrl": None}
    # Progress toward playable (the engine needs the first ~3 MB), not of the whole file
    base["progress"] = min(99, round(done / (3 * 1024 * 1024) * 100))
    return {**base, "status": "buffering",
            "message": f"Buffering stream: {format_bytes(done)} • {peers} peers"}


# Start in the background so the API is serving immediately
def _aria2_boot():
    start_aria2_process()
    start_stream_engine(wait=False)
    _refresh_trackers()

threading.Thread(target=_aria2_boot, daemon=True).start()

class TimeoutTransport(xmlrpc.client.Transport):
    def __init__(self, timeout=3.0, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.timeout = timeout

    def make_connection(self, host):
        conn = super().make_connection(host)
        conn.timeout = self.timeout
        return conn

# Only the fields the API actually reads; full tellActive payloads include peer
# and tracker lists and get large for season packs.
ARIA2_KEYS = [
    "gid", "status", "totalLength", "completedLength", "downloadSpeed", "uploadSpeed",
    "numSeeders", "connections", "errorCode", "errorMessage", "files", "bittorrent",
    "infoHash", "followedBy", "following", "dir", "bitfield", "pieceLength", "numPieces",
]


class _SecretProxy:
    """ServerProxy wrapper that prepends aria2's "token:<secret>" to every
    aria2.* call, so callers keep writing aria2.server.aria2.method(args)."""

    def __init__(self, proxy, token):
        self._proxy, self._token = proxy, token

    def __getattr__(self, namespace):
        target = getattr(self._proxy, namespace)
        if namespace != "aria2":
            return target
        token = self._token

        class _NS:
            def __getattr__(_, method):
                fn = getattr(target, method)
                return lambda *args: fn(token, *args)
        return _NS()


class Aria2RPC:
    def __init__(self, host=ARIA2_HOST, port=ARIA2_PORT):
        self._url = f"http://{host}:{port}/rpc"
        # ServerProxy reuses one HTTP connection and is not thread-safe; FastAPI runs
        # sync endpoints on a thread pool, so keep one proxy per thread.
        self._local = threading.local()
        self._snap_lock = threading.Lock()
        self._snap = None
        self._snap_time = 0.0
        self._down_until = 0.0

    @property
    def server(self):
        proxy = getattr(self._local, "proxy", None)
        if proxy is None:
            proxy = _SecretProxy(xmlrpc.client.ServerProxy(self._url, transport=TimeoutTransport(timeout=3.0)),
                                 ARIA2_TOKEN)
            self._local.proxy = proxy
        return proxy

    def available(self):
        """False (fast) while aria2 is down, and kicks off a restart."""
        if time.time() < self._down_until:
            return False
        if aria2_port_open():
            return True
        self._down_until = time.time() + 2.0
        threading.Thread(target=start_aria2_process, daemon=True).start()
        return False

    def invalidate(self):
        self._snap_time = 0.0

    def snapshot(self, max_age=0.75):
        """(active, waiting, stopped) in one multicall round-trip, cached briefly so
        several pollers (downloads page, player, Electron) share one RPC call."""
        with self._snap_lock:
            if self._snap is not None and time.time() - self._snap_time < max_age:
                return self._snap
            if not self.available():
                return [], [], []
            try:
                res = self.server.system.multicall([
                    {"methodName": "aria2.tellActive", "params": [ARIA2_TOKEN, ARIA2_KEYS]},
                    {"methodName": "aria2.tellWaiting", "params": [ARIA2_TOKEN, 0, 100, ARIA2_KEYS]},
                    {"methodName": "aria2.tellStopped", "params": [ARIA2_TOKEN, 0, 100, ARIA2_KEYS]},
                ])
                parts = [r[0] if isinstance(r, list) and r else [] for r in res]
                self._snap = (parts[0], parts[1], parts[2])
            except Exception as e:
                print(f"aria2 snapshot failed: {e}")
                self._local.proxy = None
                self._snap = ([], [], [])
            self._snap_time = time.time()
            return self._snap

    def all_tasks(self, max_age=0.75):
        active, waiting, stopped = self.snapshot(max_age)
        return active + waiting + stopped

    def add_uri(self, uri, dir_path=None, extra_options=None):
        options = {
            "allow-overwrite": "false",
            "auto-file-renaming": "false",
            "file-allocation": "none",
            "check-integrity": "false",
            "seed-time": "0",
            "bt-tracker": PUBLIC_TRACKERS_STR,
            "bt-prioritize-piece": "head=25M,tail=15M"
        }
        if dir_path:
            options['dir'] = dir_path
        if extra_options:
            options.update(extra_options)
        if not self.available():
            start_aria2_process()
        self.invalidate()
        return self.server.aria2.addUri([uri], options)

    def tell_active(self):
        return list(self.snapshot()[0])

    def tell_waiting(self, offset=0, num=100):
        return list(self.snapshot()[1][offset:offset + num])

    def tell_stopped(self, offset=0, num=100):
        return list(self.snapshot()[2][offset:offset + num])

    def tell_status(self, gid):
        if not self.available():
            return None
        try:
            return self.server.aria2.tellStatus(gid, ARIA2_KEYS)
        except Exception:
            return None

    def change_option(self, gid, options):
        self.invalidate()
        return self.server.aria2.changeOption(gid, options)

    def _call(self, method, gid):
        if not self.available():
            return False
        self.invalidate()
        try:
            getattr(self.server.aria2, method)(gid)
            return True
        except Exception:
            return False

    def remove(self, gid):
        # forceRemove skips aria2's tracker "stopped" announce, which can take seconds
        removed = self._call("forceRemove", gid)
        self._call("removeDownloadResult", gid)
        return removed

    def pause(self, gid):
        return self._call("forcePause", gid)

    def unpause(self, gid):
        return self._call("unpause", gid)

aria2 = Aria2RPC()

def find_cached_download_file(target_name: str, downloads_dir: Path):
    if not target_name:
        return None
    decoded_name = urllib.parse.unquote(target_name).strip()

    # 1. Direct path check
    for c in [downloads_dir / target_name, downloads_dir / decoded_name]:
        if c.exists() and not c.is_dir() and c.stat().st_size > 512 * 1024:
            return c

    clean_target = re.sub(r'[^a-zA-Z0-9]', '', decoded_name).lower()
    se_match = re.search(r's(\d{1,2})e(\d{1,3})', clean_target)
    year_match = re.search(r'(?<!\d)(19\d{2}|20\d{2})(?!\d)', decoded_name)
    target_tokens = set([w for w in re.split(r'[^a-zA-Z0-9]+', decoded_name.lower()) if len(w) >= 3])

    def _same_title(fname, compact):
        # Fuzzy matches must agree on episode (S01E05) and year, or one episode
        # of a show gets played in place of another
        if se_match:
            fm = re.search(r's(\d{1,2})e(\d{1,3})', compact)
            if not fm or (int(fm.group(1)), int(fm.group(2))) != (int(se_match.group(1)), int(se_match.group(2))):
                return False
        if year_match and year_match.group(1) not in fname:
            return False
        return True

    candidates = []
    for root, dirs, files in os.walk(str(downloads_dir)):
        for f in files:
            if f.endswith('.aria2') or f.startswith('[METADATA]'):
                continue
            fp = Path(root) / f
            if not fp.exists() or fp.is_dir() or fp.stat().st_size < 512 * 1024:
                continue

            f_compact = re.sub(r'[^a-zA-Z0-9]', '', f).lower()
            if f == target_name or f == decoded_name or f_compact == clean_target:
                return fp

            if not _same_title(f, f_compact):
                continue
            f_tokens = set([w for w in re.split(r'[^a-zA-Z0-9]+', f.lower()) if len(w) >= 3])
            overlap = target_tokens.intersection(f_tokens)

            # Season & episode token matching (e.g. s02e05)
            if se_match and se_match.group(0) in f_compact:
                if len(overlap) >= 2:
                    return fp

            # All target tokens in compact name
            clean_words = [w for w in re.split(r'[^a-zA-Z0-9]+', decoded_name.lower()) if len(w) >= 3]
            if clean_words and all(w in f_compact for w in clean_words):
                return fp

            # Score matching
            if len(target_tokens) > 0 and len(overlap) / len(target_tokens) >= 0.45:
                candidates.append((len(overlap), fp))

    if candidates:
        candidates.sort(key=lambda x: x[0], reverse=True)
        return candidates[0][1]

    return None

# ─────────────────────────────────────────────────────────────────────
# Disk-backed cache for Cinemeta
# ─────────────────────────────────────────────────────────────────────
CINEMETA_CACHE_FILE = APP_DATA_DIR / "cinemeta_cache.json"
try:
    with open(CINEMETA_CACHE_FILE, 'r') as f:
        _cinemeta_cache = json.load(f)
except:
    _cinemeta_cache = {}

_cinemeta_lock = threading.Lock()
_cinemeta_save_pending = False


def _write_cinemeta_cache():
    global _cinemeta_save_pending
    time.sleep(2)  # debounce bursts of searches into one write
    with _cinemeta_lock:
        _cinemeta_save_pending = False
        snapshot = dict(_cinemeta_cache)
    try:
        tmp = CINEMETA_CACHE_FILE.with_suffix(".json.tmp")
        with open(tmp, 'w') as f:
            json.dump(snapshot, f)
        os.replace(tmp, CINEMETA_CACHE_FILE)
    except Exception as e:
        print(f"Cinemeta cache save failed: {e}")


def save_cinemeta_cache():
    global _cinemeta_save_pending
    with _cinemeta_lock:
        if _cinemeta_save_pending:
            return
        _cinemeta_save_pending = True
    threading.Thread(target=_write_cinemeta_cache, daemon=True).start()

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
            with _cinemeta_lock:
                _cinemeta_cache[cache_key] = {"data": data, "ts": now}
            save_cinemeta_cache()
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

_trending_cache = {}
_tmdb_imdb_ids = {}  # (tmdb type, tmdb id) -> imdb id, never changes


@app.get("/api/trending")
def get_trending(kind: str = "all", window: str = "day"):
    """Real trending charts (TMDB, today or this week), in Cinemeta's shape so
    the UI opens them like any other title. Needs a TMDB key (tmdb_key.txt or
    TMDB_API_KEY); without one, returns no items and the UI uses Cinemeta."""
    key = _tmdb_key()
    kind = kind if kind in ("all", "movie", "series") else "all"
    window = window if window in ("day", "week") else "day"
    if not key:
        return {"metas": [], "source": "none"}
    ck = f"{kind}:{window}"
    hit = _trending_cache.get(ck)
    if hit and time.time() - hit[0] < 3600:
        return hit[1]
    tmdb_kind = {"all": "all", "movie": "movie", "series": "tv"}[kind]
    items = []
    try:
        for page in (1, 2):
            items += _http_json(f"https://api.themoviedb.org/3/trending/{tmdb_kind}/{window}?api_key={key}&page={page}",
                                timeout=15).get("results") or []
    except Exception as e:
        print(f"TMDB trending error: {e}")
        return {"metas": [], "source": "error"}
    items = [it for it in items if (it.get("media_type") or tmdb_kind) in ("movie", "tv") and it.get("poster_path")]

    def imdb_id(it):
        t = it.get("media_type") or tmdb_kind
        k = (t, it["id"])
        if k not in _tmdb_imdb_ids:
            try:
                _tmdb_imdb_ids[k] = _http_json(f"https://api.themoviedb.org/3/{t}/{it['id']}/external_ids?api_key={key}",
                                               timeout=15).get("imdb_id")
            except Exception:
                return None
        return _tmdb_imdb_ids[k]

    ids = list(_bg_pool.map(imdb_id, items))
    metas = []
    for it, tt in zip(items, ids):
        if not tt:
            continue  # details and sources are keyed by IMDb id
        is_tv = (it.get("media_type") or tmdb_kind) == "tv"
        date = it.get("first_air_date" if is_tv else "release_date") or ""
        metas.append({
            "id": tt,
            "imdb_id": tt,
            "type": "series" if is_tv else "movie",
            "name": it.get("name" if is_tv else "title"),
            "poster": f"{TMDB_IMG}/w342{it['poster_path']}",
            "background": f"{TMDB_IMG}/w1280{it['backdrop_path']}" if it.get("backdrop_path") else None,
            "year": date[:4],
            "description": it.get("overview"),
            "imdbRating": f"{it['vote_average']:.1f}" if it.get("vote_average") else None,
        })
    result = {"metas": metas, "source": "tmdb", "window": window}
    if metas:
        _trending_cache[ck] = (time.time(), result)
    return result

# ─────────────────────────────────────────────────────────────────────
# Torrent APIs
# ─────────────────────────────────────────────────────────────────────
# Shared pool for slow outbound lookups that run with a time budget
_bg_pool = ThreadPoolExecutor(max_workers=8, thread_name_prefix="nf-bg")

_torrent_cache = {}
_torrent_cache_lock = threading.Lock()
TORRENT_CACHE_TTL = 15 * 60


def _cached_torrents(key, fetch):
    """Cache non-empty torrent lists in memory; opening a title twice is instant."""
    now = time.time()
    with _torrent_cache_lock:
        hit = _torrent_cache.get(key)
        if hit and now - hit[0] < TORRENT_CACHE_TTL:
            return hit[1]
    result = fetch()
    if result.get("torrents") and not result.pop("partial", False):
        with _torrent_cache_lock:
            if len(_torrent_cache) > 500:
                _torrent_cache.clear()
            _torrent_cache[key] = (now, result)
    return result


@app.get("/api/torrents/movie")
def get_movie_torrents(imdb_id: str, type: str = None):
    kind = type if type in ("movie", "series") else _imdb_kind(imdb_id)
    if kind == "series":
        return _cached_torrents(f"series:{imdb_id}", lambda: _fetch_series_torrents(imdb_id))
    return _cached_torrents(f"movie:{imdb_id}", lambda: _fetch_movie_torrents(imdb_id))


def _http_json(url, timeout=6):
    req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0'})
    with urllib.request.urlopen(req, timeout=timeout, context=sslctx()) as resp:
        return json.loads(resp.read().decode())


def fetch_cinemeta_meta(kind: str, imdb_id: str):
    """Full Cinemeta meta (incl. the series episode list), cached like catalogs."""
    key = f"meta:{kind}:{imdb_id}"
    entry = _cinemeta_cache.get(key)
    if entry and time.time() - entry.get("ts", 0) < 6 * 3600:
        return entry["data"]
    try:
        data = _http_json(f"https://v3-cinemeta.strem.io/meta/{kind}/{imdb_id}.json").get("meta") or {}
    except Exception as e:
        print(f"Cinemeta meta error for {imdb_id}: {e}")
        return entry["data"] if entry else {}
    with _cinemeta_lock:
        _cinemeta_cache[key] = {"data": data, "ts": time.time()}
    save_cinemeta_cache()
    return data


TMDB_KEY_FILE = APP_DATA_DIR / "tmdb_key.txt"
TMDB_IMG = "https://image.tmdb.org/t/p"


def _tmdb_key():
    key = os.environ.get("TMDB_API_KEY", "").strip()
    if not key and TMDB_KEY_FILE.exists():
        key = TMDB_KEY_FILE.read_text(encoding="utf-8").strip()
    return key or None


def _tmdb_extras(kind: str, imdb_id: str):
    """Optional TMDB enrichment (cast photos, trailer, similar titles). Needs a
    free API key in TMDB_API_KEY or tmdb_key.txt; returns {} without one."""
    key = _tmdb_key()
    if not key:
        return {}
    try:
        found = _http_json(f"https://api.themoviedb.org/3/find/{imdb_id}?api_key={key}&external_source=imdb_id")
        hits = found.get("tv_results" if kind == "series" else "movie_results") or []
        if not hits:
            return {}
        tmdb_type = "tv" if kind == "series" else "movie"
        d = _http_json(f"https://api.themoviedb.org/3/{tmdb_type}/{hits[0]['id']}?api_key={key}"
                       "&append_to_response=credits,videos,recommendations,images&include_image_language=en,null")
    except Exception as e:
        print(f"TMDB error for {imdb_id}: {e}")
        return {}
    out = {
        "tmdbId": d.get("id"),
        "description": d.get("overview") or None,
        "tagline": d.get("tagline") or None,
        "castFull": [{"name": c.get("name"), "character": c.get("character"),
                      "photo": f"{TMDB_IMG}/w185{c['profile_path']}" if c.get("profile_path") else None}
                     for c in (d.get("credits") or {}).get("cast", [])[:15]],
        "similar": [{"id": r.get("id"), "name": r.get("title") or r.get("name"),
                     "poster": f"{TMDB_IMG}/w342{r['poster_path']}" if r.get("poster_path") else None}
                    for r in (d.get("recommendations") or {}).get("results", [])[:12]],
    }
    # Match Android: retain every YouTube Trailer/Teaser and rank official
    # trailers first. A single blocked studio embed must not hide alternatives.
    vids = [
        v for v in (d.get("videos") or {}).get("results", [])
        if v.get("site") == "YouTube"
        and v.get("type") in ("Trailer", "Teaser")
        and v.get("key")
    ]
    vids.sort(key=lambda v: (0 if v.get("type") == "Trailer" else 2) + (0 if v.get("official") is True else 1))
    if vids:
        out["trailerVideos"] = [
            {"key": v["key"], "name": v.get("name") or v.get("type") or "Video",
             "type": v.get("type"), "official": bool(v.get("official"))}
            for v in vids[:10]
        ]
        out["trailer"] = vids[0]["key"]
    logos = (d.get("images") or {}).get("logos") or []
    if logos:
        out["logo"] = f"{TMDB_IMG}/w500{logos[0]['file_path']}"
    if d.get("backdrop_path"):
        out["background"] = f"{TMDB_IMG}/w1280{d['backdrop_path']}"
    return {k: v for k, v in out.items() if v not in (None, [], "")}


@app.get("/api/meta/{kind}/{imdb_id}")
def get_meta(kind: str, imdb_id: str):
    """Full title details for the details page: plot, cast, genres, runtime,
    rating, trailer, logo and the episode list with titles. Cached 6h."""
    if kind not in ("movie", "series") or not re.fullmatch(r"tt\d+", imdb_id):
        raise HTTPException(status_code=400, detail="Expected /api/meta/movie|series/tt...")
    key = f"metafull:{kind}:{imdb_id}"
    entry = _cinemeta_cache.get(key)
    if entry and time.time() - entry.get("ts", 0) < 6 * 3600:
        return entry["data"]

    tmdb_future = _bg_pool.submit(_tmdb_extras, kind, imdb_id)
    m = fetch_cinemeta_meta(kind, imdb_id)
    trailers = [t.get("source") for t in (m.get("trailers") or []) if t.get("source")]
    meta = {
        "id": imdb_id,
        "type": kind,
        "name": m.get("name"),
        "description": m.get("description"),
        "year": m.get("year") or m.get("releaseInfo"),
        "releaseInfo": m.get("releaseInfo"),
        "runtime": m.get("runtime"),
        "genres": m.get("genres") or m.get("genre"),
        "cast": (m.get("cast") or [])[:10],
        "director": m.get("director"),
        "writer": m.get("writer"),
        "imdbRating": m.get("imdbRating"),
        "poster": m.get("poster"),
        "background": m.get("background"),
        "logo": m.get("logo"),
        "trailer": trailers[0] if trailers else None,
        "country": m.get("country"),
        "awards": m.get("awards"),
        "episodes": [{"season": v.get("season"), "episode": v.get("episode"),
                      "name": v.get("name") or v.get("title"), "released": v.get("released"),
                      "overview": v.get("overview") or v.get("description"), "thumbnail": v.get("thumbnail")}
                     for v in (m.get("videos") or []) if v.get("season")],
    }
    try:
        extras = tmdb_future.result(timeout=6)
    except Exception:
        extras = {}
    # TMDB fills gaps and adds photos; Cinemeta stays the base
    for k, v in extras.items():
        if k in ("description",) and meta.get(k):
            continue
        meta[k] = v
    meta = {k: v for k, v in meta.items() if v not in (None, [], "")}
    if m:
        with _cinemeta_lock:
            _cinemeta_cache[key] = {"data": meta, "ts": time.time()}
        save_cinemeta_cache()
    return meta


def _imdb_kind(imdb_id: str):
    meta = fetch_cinemeta_meta("series", imdb_id)
    return "series" if meta and meta.get("videos") else "movie"


def _magnet_hash(magnet):
    m = re.search(r'btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})', magnet or "")
    return m.group(1).lower() if m else None


def _size_bytes(size):
    m = re.search(r'([0-9.]+)\s*(TB|GB|MB|KB)', str(size or ""), re.IGNORECASE)
    if not m:
        return 0
    return float(m.group(1)) * {"KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12}[m.group(2).upper()]


def _rank_sources(torrents):
    """Drop duplicate torrents (same info hash + file) and put the fastest-starting
    sources first: plenty of seeders, then a sensible size for the quality."""
    seen, out = set(), []
    for t in torrents:
        key = (_magnet_hash(t.get("magnet") or t.get("url")) or t.get("url"), t.get("fileIdx"))
        if key in seen:
            continue
        seen.add(key)
        if "audio" not in t:  # YTS / engine results
            t.update(_audio_info(t.get("name") or t.get("title") or ""))
        out.append(t)

    def score(t):
        seeds = t.get("seeds") if isinstance(t.get("seeds"), int) else 0
        gb = _size_bytes(t.get("size")) / 1e9
        # Seeders matter most; huge remuxes start slower, so nudge them down.
        # Files whose audio plays everywhere (AAC) win close calls.
        return seeds * (1.3 if t.get("audioOk") else 1.0) - max(0.0, gb - 8) * 2
    out.sort(key=score, reverse=True)
    return out


_FLAG_LANGS = {
    "🇬🇧": "English", "🇺🇸": "English", "🇯🇵": "Japanese", "🇫🇷": "French", "🇪🇸": "Spanish",
    "🇲🇽": "Latino", "🇮🇹": "Italian", "🇩🇪": "German", "🇷🇺": "Russian", "🇮🇳": "Hindi",
    "🇵🇹": "Portuguese", "🇧🇷": "Portuguese", "🇰🇷": "Korean", "🇨🇳": "Chinese", "🇹🇼": "Chinese",
    "🇵🇱": "Polish", "🇹🇷": "Turkish", "🇺🇦": "Ukrainian", "🇸🇦": "Arabic", "🇳🇱": "Dutch",
}
_LANG_WORDS = [("Hindi", r"\bhindi\b"), ("Tamil", r"\btamil\b"), ("Telugu", r"\btelugu\b"),
               ("French", r"\b(french|vff|truefrench)\b"), ("Spanish", r"\b(spanish|castellano)\b"),
               ("Latino", r"\blatino\b"), ("Italian", r"\b(italian|ita)\b"), ("German", r"\bgerman\b"),
               ("Russian", r"\b(russian|rus)\b"), ("Japanese", r"\b(japanese|jpn)\b"),
               ("Korean", r"\b(korean|kor)\b")]


def _audio_info(release_name, title=""):
    """Dub/sub/language and audio codec from a release name plus Torrentio's
    flag line. 'Original' means original-language audio (subs, if any)."""
    low = release_name.lower()
    langs = []
    for flag, lang in _FLAG_LANGS.items():
        if flag in title and lang not in langs:
            langs.append(lang)
    for lang, rx in _LANG_WORDS:
        if re.search(rx, low) and lang not in langs:
            langs.append(lang)
    if re.search(r"dual[\s._-]*audio|\bdual\b", low):
        audio = "Dual Audio"
    elif re.search(r"\bmulti\b(?![\s._-]*subs?)", low):
        audio = "Multi Audio"
    elif re.search(r"\b(dub|dubbed|eng[\s._-]?dub|english[\s._-]?dub)\b", low):
        audio = "Dubbed"
    else:
        audio = "Original"
    codec = "AAC"
    for name, rx in (("TrueHD", r"truehd"), ("DTS", r"\bdts"), ("EAC3", r"\b(ddp|dd\+|e-?ac-?3)"),
                     ("AC3", r"\b(dd|ac-?3|dolby[\s._]?digital)[\s._]?[257]\.?[01]|\bac-?3\b"),
                     ("Opus", r"\bopus\b"), ("FLAC", r"\bflac\b"), ("AAC", r"\baac")):
        if re.search(rx, low):
            codec = name
            break
    else:
        # Unlabelled scene WEB-DLs nearly always carry E-AC3
        if re.search(r"web[\s._-]?dl|\bweb\b", low) and not re.search(r"\b(yts|yify|rarbg|psa)\b", low):
            codec = "EAC3?"
    return {
        "audio": audio,
        "isDub": audio in ("Dual Audio", "Multi Audio", "Dubbed"),
        "langs": langs,
        "audioCodec": codec,
        # AAC/MP3/Opus play everywhere; Dolby/DTS are silent in browsers and stock players
        "audioOk": codec in ("AAC", "Opus", "FLAC"),
    }


def _parse_torrentio_stream(stream, season=None, episode=None):
    if not stream.get("infoHash") and not stream.get("url"):
        return None
    magnet = stream.get("url")
    trackers_qs = "&".join([f"tr={urllib.parse.quote(tr)}" for tr in PUBLIC_TRACKERS])
    if not magnet and stream.get("infoHash"):
        magnet = f"magnet:?xt=urn:btih:{stream.get('infoHash')}&dn={urllib.parse.quote(stream.get('title', 'Movie').splitlines()[0])}&{trackers_qs}"
    elif magnet and "&tr=" not in magnet:
        magnet = f"{magnet}&{trackers_qs}"

    title = stream.get("title", "")
    raw_lines = [l.strip() for l in title.split('\n') if l.strip()]
    release_name = raw_lines[0] if raw_lines else stream.get('name', 'Movie')
    # In season packs the per-episode file name is what prepare_stream selects by
    filename = (stream.get("behaviorHints") or {}).get("filename")
    if filename:
        release_name = filename

    low = (release_name + " " + title).lower()
    quality = "Unknown"
    if "2160p" in low or "4k" in low: quality = "4K"
    elif "1080p" in low: quality = "1080p"
    elif "720p" in low: quality = "720p"
    elif "480p" in low: quality = "480p"

    size_match = re.search(r'([0-9\.]+)\s*(GB|MB)', title, re.IGNORECASE)
    seed_match = re.search(r'👤\s*(\d+)', title)
    se_match = re.search(r'S(\d+)E(\d+)', release_name, re.IGNORECASE)
    if se_match and season is not None and episode is not None and \
            (int(se_match.group(1)), int(se_match.group(2))) != (season, episode):
        return None  # Torrentio occasionally maps a neighbouring episode's file
    return {
        "name": release_name,
        "title": release_name,
        "quality": quality,
        "size": size_match.group(0) if size_match else "Unknown",
        "seeds": int(seed_match.group(1)) if seed_match else "?",
        "peers": "?",
        "url": magnet,
        "magnet": magnet,
        "fileIdx": stream.get("fileIdx"),
        "season": season if season is not None else (int(se_match.group(1)) if se_match else None),
        "episode": episode if episode is not None else (int(se_match.group(2)) if se_match else None),
        **_audio_info(release_name, title),
    }


SERIES_SOURCES_PER_EPISODE = 15
SERIES_MAX_EPISODES = 40
# Torrentio rate-limits bursts (HTTP 429), so cap concurrency and back off globally
_torrentio_sem = threading.Semaphore(4)
_torrentio_pool = ThreadPoolExecutor(max_workers=4, thread_name_prefix="nf-tio")
_torrentio_backoff_until = 0.0


def _torrentio_json(path, timeout=15):
    global _torrentio_backoff_until
    for attempt in range(3):
        wait = _torrentio_backoff_until - time.time()
        if wait > 0:
            time.sleep(min(wait, 5))
        with _torrentio_sem:
            try:
                return _http_json(f"https://torrentio.strem.fun/{path}", timeout=timeout)
            except urllib.error.HTTPError as ex:
                if ex.code != 429:
                    raise
                _torrentio_backoff_until = time.time() + 1.5 * (attempt + 1)
    raise RuntimeError("Torrentio rate limit")


def _fetch_series_torrents(imdb_id: str):
    """Torrentio per aired episode, fetched in parallel. The movie endpoint
    returns nothing for series, which used to leave only unrelated engine hits."""
    meta = fetch_cinemeta_meta("series", imdb_id)
    now = datetime.now(timezone.utc).isoformat()
    eps = sorted({(int(v.get("season", 0)), int(v.get("episode", 0)))
                  for v in meta.get("videos", [])
                  if v.get("season") and v.get("episode") and (v.get("released") or "") <= now})
    eps = eps[-SERIES_MAX_EPISODES:]  # long-running shows: newest episodes only
    failed = []

    def one(se):
        s, e = se
        try:
            data = _torrentio_json(f"stream/series/{imdb_id}:{s}:{e}.json")
        except Exception as ex:
            failed.append(se)
            print(f"Torrentio series error {imdb_id} S{s}E{e}: {ex}")
            return []
        parsed = [p for p in (_parse_torrentio_stream(st, s, e) for st in data.get("streams", [])) if p]
        return _rank_sources(parsed)[:SERIES_SOURCES_PER_EPISODE]

    torrents = []
    for chunk in _torrentio_pool.map(one, eps):
        torrents.extend(chunk)
    # One retry for episodes that timed out on a slow line; skip it when everything
    # failed (source offline), so the user isn't kept waiting twice
    if failed and (len(failed) < len(eps) or len(eps) <= 3):
        retry, failed[:] = list(failed), []
        for chunk in _torrentio_pool.map(one, retry):
            torrents.extend(chunk)
        torrents.sort(key=lambda t: (t.get("season") or 0, t.get("episode") or 0))
    # Don't cache a result with holes in it; the next open retries the missing episodes
    return {"torrents": torrents, "partial": bool(failed)}


@app.get("/api/episodeSources")
def episode_sources(imdb_id: str, season: int, episode: int):
    """Sources for one episode, fetched on demand. The series search only covers
    the newest episodes, so older ones are loaded when the user picks them.
    Torrentio also returns season packs here, pointing at this episode's file."""
    if not re.fullmatch(r"tt\d+", imdb_id):
        raise HTTPException(status_code=400, detail="Expected an IMDb id")

    def fetch():
        try:
            data = _torrentio_json(f"stream/series/{imdb_id}:{season}:{episode}.json", timeout=25)
        except Exception as ex:
            print(f"Torrentio episode error {imdb_id} S{season}E{episode}: {ex}")
            return {"torrents": [], "partial": True}
        parsed = [p for p in (_parse_torrentio_stream(st, season, episode) for st in data.get("streams", [])) if p]
        return {"torrents": _rank_sources(parsed)[:30]}
    result = _cached_torrents(f"ep:{imdb_id}:{season}:{episode}", fetch)
    return {"torrents": result.get("torrents", []), "season": season, "episode": episode}



@app.get("/api/resolve_sources")
def resolve_sources(title: str = "", imdb_id: str = "", type: str = "movie",
                    season: int = None, episode: int = None, animeQuery: str = "",
                    year: str = "", preferredAudio: str = "Original"):
    """Desktop counterpart of Android's single source-resolution pipeline.
    Reuse the existing provider caches, normalize candidates once, then rank
    compact, playable releases before returning them to the player."""
    query_title = (title or "").strip()
    anime_query = (animeQuery or "").strip()
    is_anime = type == "anime" or bool(anime_query)
    is_episode = episode is not None and episode > 0
    if is_anime:
        query = anime_query or re.sub(r'\\s+S\\d{1,2}E\\d{1,3}.*

def _fetch_movie_torrents(imdb_id: str):
    """Fetch torrents for an IMDB ID using Torrentio and YTS"""
    torrents = []
    # 1. Try Torrentio (No Cloudflare blocking usually)
    try:
        data = _torrentio_json(f"stream/movie/{imdb_id}.json", timeout=5)
        torrents = [p for p in (_parse_torrentio_stream(s) for s in data.get("streams", [])) if p]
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
                    m_name = f"{movie.get('title', 'Movie')} ({movie.get('year', '')}) [{t.get('quality', '')}]"
                    torrents.append({
                        "name": m_name,
                        "title": m_name,
                        "quality": t.get("quality"),
                        "size": t.get("size"),
                        "seeds": t.get("seeds"),
                        "peers": t.get("peers"),
                        "url": t.get("url"),
                        "magnet": magnet
                    })
        except Exception as e:
            print(f"YTS error: {e}")

    # 3. Try Integrated Dart Movie Download Engine as fallback
    if not torrents:
        try:
            res = get_senpwai_direct_links(imdb_id)
            if res and res.get("torrents"):
                torrents.extend(res["torrents"])
        except Exception as e:
            print(f"Engine movie fallback error: {e}")

    return {"torrents": _rank_sources(torrents)}

@app.get("/api/torrents/anime")
def get_anime_torrents(query: str):
    key = "anime:" + re.sub(r'\s+', ' ', query.strip().lower())
    return _cached_torrents(key, lambda: _fetch_anime_torrents(query))


ENGINE_TIME_BUDGET = 6.0


def _fetch_anime_torrents(query: str):
    """Fetch complete anime releases (MKV & MP4, multi-quality) from Nyaa, Torrentio, and Engine"""
    import xml.etree.ElementTree as ET

    torrents = []
    seen_hashes = set()

    # The Dart engine is slow; start it first, fetch Nyaa meanwhile, and only wait
    # out the remaining budget. A late engine result is cached for the next search.
    started = time.time()
    engine_future = _bg_pool.submit(get_senpwai_direct_links, query)
    nyaa_items = _fetch_nyaa_rss(query, ET)

    # 1. Fetch from Integrated Dart Anime Engine (Nyaa, Archive, OmniSave)
    try:
        senpwai_res = engine_future.result(timeout=max(0.1, ENGINE_TIME_BUDGET - (time.time() - started)))
        if senpwai_res and "torrents" in senpwai_res:
            for t in senpwai_res["torrents"]:
                key = t.get("infoHash") or t.get("magnet") or t.get("title")
                if key and key not in seen_hashes:
                    seen_hashes.add(key)
                    torrents.append(t)
    except FutureTimeout:
        print(f"Engine search for '{query}' exceeded {ENGINE_TIME_BUDGET}s budget; using Nyaa results")
    except Exception as e:
        print(f"Senpwai/Engine failed: {e}")

    # 2. Full Nyaa.si RSS feed with namespaces (all 75 items)
    try:
        if nyaa_items is not None:
            root = nyaa_items
            ns = {'nyaa': 'https://nyaa.si/xmlns/nyaa'}
            for item in root.findall('./channel/item'):
                title_elem = item.find('title')
                title = title_elem.text if title_elem is not None else 'Unknown'
                link_elem = item.find('link')
                link = link_elem.text if link_elem is not None else ''
                
                info_hash_elem = item.find('nyaa:infoHash', ns)
                info_hash = info_hash_elem.text.strip() if info_hash_elem is not None and info_hash_elem.text else ''
                
                seeders_elem = item.find('nyaa:seeders', ns)
                seeders = int(seeders_elem.text.strip()) if seeders_elem is not None and seeders_elem.text and seeders_elem.text.isdigit() else 0
                
                size_elem = item.find('nyaa:size', ns)
                size = size_elem.text.strip() if size_elem is not None and size_elem.text else 'Unknown'

                # Build full DHT magnet URI with tracker swarm
                if info_hash:
                    trackers_qs = "&".join([f"tr={urllib.parse.quote(tr)}" for tr in PUBLIC_TRACKERS])
                    magnet = f"magnet:?xt=urn:btih:{info_hash}&dn={urllib.parse.quote(title)}&{trackers_qs}"
                else:
                    magnet = link

                if info_hash and info_hash in seen_hashes:
                    continue
                if info_hash:
                    seen_hashes.add(info_hash)

                # Quality extraction (supports 4K, 1080p, 720p, 480p SD)
                t_lower = title.lower()
                quality = "HD"
                if "2160p" in t_lower or "4k" in t_lower:
                    quality = "4K"
                elif "1080p" in t_lower:
                    quality = "1080p"
                elif "720p" in t_lower:
                    quality = "720p"
                elif "480p" in t_lower or "420p" in t_lower or "576p" in t_lower or "360p" in t_lower:
                    quality = "480p"

                # Season / Episode parsing
                season = None
                episode = None
                se_match = re.search(r'S(\d+)E(\d+)', title, re.I) or re.search(r'(\d+)x(\d+)', title)
                if se_match:
                    season = int(se_match.group(1))
                    episode = int(se_match.group(2))
                else:
                    ep_match = re.search(r'(?:Episode|\bEP?\b| -)\s*(\d{1,3})\b', title, re.I)
                    if ep_match:
                        episode = int(ep_match.group(1))
                        season = 1

                torrents.append({
                    "name": title,
                    "title": title,
                    "quality": quality,
                    "size": size,
                    "seeds": seeders,
                    "peers": "?",
                    "url": magnet,
                    "magnet": magnet,
                    "infoHash": info_hash,
                    "season": season,
                    "episode": episode,
                    "source": "NyaaSi"
                })
    except Exception as e:
        print(f"Nyaa error: {e}")
        
    # 3. Cinemeta / Kitsu cross-search for IMDB series anime torrents
    if len(torrents) < 20:
        try:
            kitsu_url = f"https://v3-cinemeta.strem.io/catalog/series/top/search={urllib.parse.quote(query)}.json"
            k_req = urllib.request.Request(kitsu_url, headers={'User-Agent': 'Mozilla/5.0'})
            with urllib.request.urlopen(k_req, timeout=5, context=sslctx()) as k_resp:
                k_data = json.loads(k_resp.read().decode())
            ids = [m['id'] for m in k_data.get('metas', [])[:3] if m.get('id', '').startswith('tt')]
            # Look up all matches concurrently instead of one after another
            for sub in _bg_pool.map(lambda i: get_movie_torrents(i).get('torrents', []), ids):
                for st in sub:
                    st_key = st.get('infoHash') or st.get('magnet') or st.get('name')
                    if st_key and st_key not in seen_hashes:
                        seen_hashes.add(st_key)
                        torrents.append(st)
        except Exception as e:
            print(f"Cinemeta anime search error: {e}")

    return {"torrents": torrents}


def _fetch_nyaa_rss(query, ET):
    url = f"https://nyaa.si/?page=rss&q={urllib.parse.quote(query)}&c=1_2&f=0"
    try:
        req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'})
        with urllib.request.urlopen(req, timeout=10, context=sslctx()) as resp:
            return ET.fromstring(resp.read())
    except Exception as e:
        print(f"Nyaa error: {e}")
        return None

def format_bytes(b):
    if b < 1024: return f"{b} B"
    elif b < 1024 * 1024: return f"{b / 1024:.1f} KB"
    elif b < 1024 * 1024 * 1024: return f"{b / (1024 * 1024):.1f} MB"
    else: return f"{b / (1024 * 1024 * 1024):.2f} GB"

def format_eta_sec(seconds):
    if seconds <= 0 or seconds > 86400 * 7: return "?"
    m, s = divmod(int(seconds), 60)
    h, m = divmod(m, 60)
    if h > 0: return f"{h}h {m}m"
    if m > 0: return f"{m}m {s}s"
    return f"{s}s"

def range_streamer(file_path: str, start: int, end: int, chunk_size: int = 1024 * 1024):
    with open(file_path, "rb") as f:
        f.seek(start)
        remaining = end - start + 1
        retries = 0
        while remaining > 0:
            to_read = min(chunk_size, remaining)
            data = f.read(to_read)
            if not data:
                time.sleep(0.4)
                retries += 1
                if retries > 15:
                    break
                continue
            retries = 0
            remaining -= len(data)
            yield data

VIDEO_EXTS = {".mkv", ".mp4", ".webm", ".avi", ".ts", ".m4v", ".mov"}
API_PORT = int(os.environ.get("NIGHTFLIX_PORT", "8000"))
API_ORIGIN = f"http://127.0.0.1:{API_PORT}"


def _stream_url(name):
    return f"{API_ORIGIN}/api/stream_file/{urllib.parse.quote(name)}"


_DOWNLOADS_ABS = os.path.normcase(os.path.abspath(DOWNLOADS_DIR))


def _file_id(path: Path):
    # Stable across restarts (built-in hash() is randomised per process). Uses
    # abspath, not resolve(): resolve() is ~1ms per call under OneDrive folders.
    rel = os.path.relpath(os.path.normcase(os.path.abspath(path)), _DOWNLOADS_ABS)
    return f"file_{zlib.crc32(rel.encode('utf-8')):08x}"


# Files downloaded before the folder became configurable stay visible and playable
LEGACY_DOWNLOADS_DIR = BASE_DIR / "downloads"


def _library_roots():
    roots = [DOWNLOADS_DIR]
    if LEGACY_DOWNLOADS_DIR.exists() and os.path.normcase(str(LEGACY_DOWNLOADS_DIR)) != _DOWNLOADS_ABS:
        roots.append(LEGACY_DOWNLOADS_DIR)
    return roots


def _within_downloads(path: Path):
    # resolve() here (follows symlinks / '..') since this guards file access
    try:
        target = path.resolve()
    except OSError:
        return False
    for root in _library_roots():
        try:
            target.relative_to(root.resolve())
            return True
        except (ValueError, OSError):
            continue
    return False


async def _request_params(request: Request, **params):
    """Merge query params with an optional JSON body (query wins)."""
    if request is not None and request.method == "POST":
        try:
            body = await request.json()
            if isinstance(body, dict):
                for k, v in body.items():
                    if params.get(k) is None:
                        params[k] = v
        except Exception:
            pass
    return params


def _task_name(d):
    bt_name = d.get('bittorrent', {}).get('info', {}).get('name')
    if bt_name:
        return bt_name
    files = d.get('files') or []
    if files and files[0].get('path'):
        return os.path.basename(files[0]['path'])
    return ""


def _task_main_file(d):
    """Largest selected video file of a task (the one we stream)."""
    files = [f for f in (d.get('files') or []) if f.get('path') and f.get('selected', 'true') == 'true']
    videos = [f for f in files if Path(f['path']).suffix.lower() in VIDEO_EXTS]
    pool = videos or files
    return max(pool, key=lambda f: int(f.get('length', 0))) if pool else None


_library_cache = {"time": 0.0, "items": []}
_library_lock = threading.Lock()


def _scan_library(max_age=3.0):
    """Video files on disk (recursive), cached briefly; a disk walk on every 1s poll adds up."""
    with _library_lock:
        if time.time() - _library_cache["time"] < max_age:
            return _library_cache["items"]
        items = []
        for lib_root in _library_roots():
            if not lib_root.exists():
                continue
            for root, dirs, files in os.walk(lib_root):
                dirs[:] = [x for x in dirs if not x.startswith('.')]
                for f in files:
                    p = Path(root) / f
                    # .nfaudio. = audio fix in progress (replaces the original when done)
                    if p.suffix.lower() not in VIDEO_EXTS or f.startswith('[METADATA]') or '.nfaudio.' in f:
                        continue
                    try:
                        st = p.stat()
                    except OSError:
                        continue
                    if st.st_size < 10 * 1024 * 1024:
                        continue
                    items.append({
                        "path": p,
                        "size": st.st_size,
                        "mtime": st.st_mtime,
                        "partial": Path(str(p) + ".aria2").exists(),
                    })
        _library_cache["items"] = items
        _library_cache["time"] = time.time()
        return items


def _invalidate_library():
    _library_cache["time"] = 0.0


def _set_download_dir(path: Path):
    global DOWNLOADS_DIR, _DOWNLOADS_ABS
    os.makedirs(path, exist_ok=True)
    DOWNLOADS_DIR = path
    _DOWNLOADS_ABS = os.path.normcase(os.path.abspath(path))
    _invalidate_library()
    with _path_cache_lock:
        _path_cache.clear()


def _apply_aria2_settings():
    if not aria2_port_open():
        return  # picked up from the command line when aria2 next starts
    try:
        aria2.server.aria2.changeGlobalOption({
            "dir": str(DOWNLOADS_DIR),
            "max-concurrent-downloads": str(int(SETTINGS["maxConcurrent"])),
            "max-overall-download-limit": f"{int(SETTINGS['speedLimitKBps'])}K",
        })
    except Exception as e:
        print(f"aria2 settings update failed: {e}")


def _settings_view():
    return {**SETTINGS, "defaultDir": str(DEFAULT_DOWNLOAD_DIR)}


@app.get("/api/settings")
def get_settings():
    return _settings_view()


@app.post("/api/settings")
async def update_settings(request: Request):
    p = await _request_params(request)
    with _settings_lock:
        if p.get("downloadDir"):
            new_dir = Path(str(p["downloadDir"])).expanduser()
            if not new_dir.is_absolute():
                return {"status": "error", "message": "Choose a full folder path"}
            try:
                _set_download_dir(new_dir)
            except OSError as e:
                return {"status": "error", "message": f"Can't use that folder: {e}"}
            SETTINGS["downloadDir"] = str(new_dir)
        if p.get("maxConcurrent") is not None:
            SETTINGS["maxConcurrent"] = max(1, min(10, int(p["maxConcurrent"])))
        if p.get("speedLimitKBps") is not None:
            SETTINGS["speedLimitKBps"] = max(0, int(p["speedLimitKBps"]))
        tmp = SETTINGS_FILE.with_suffix(".tmp")
        tmp.write_text(json.dumps(SETTINGS, indent=2), encoding="utf-8")
        os.replace(tmp, SETTINGS_FILE)
    await run_in_threadpool(_apply_aria2_settings)
    return {"status": "success", **_settings_view()}


@app.post("/api/settings/choose_folder")
def choose_download_folder():
    """Native Windows folder picker (the browser can't pick folders)."""
    try:
        import tkinter
        from tkinter import filedialog
        root = tkinter.Tk()
        root.withdraw()
        root.attributes("-topmost", True)
        chosen = filedialog.askdirectory(parent=root, initialdir=str(DOWNLOADS_DIR),
                                         title="Choose where NightFlix saves downloads", mustexist=False)
        root.destroy()
    except Exception as e:
        return {"status": "error", "message": f"Folder picker unavailable: {e}"}
    if not chosen:
        return {"status": "cancelled"}
    return {"status": "success", "path": str(Path(chosen))}


@app.post("/api/downloads/retry")
async def retry_download(gid: str = None, request: Request = None):
    """Re-queue a failed download with its original source and options."""
    p = await _request_params(request, gid=gid)

    def _retry(gid):
        st = aria2.server.aria2.tellStatus(gid, ["gid", "status", "infoHash", "files", "dir"])
        opts = aria2.server.aria2.getOption(gid)
        keep = {k: opts[k] for k in ("out", "select-file") if opts.get(k)}
        if opts.get("header"):
            keep["header"] = [h for h in str(opts["header"]).split("\n") if h.strip()]
        if st.get("infoHash"):
            trackers = "&".join(f"tr={urllib.parse.quote(t)}" for t in PUBLIC_TRACKERS)
            uri = f"magnet:?xt=urn:btih:{st['infoHash']}&{trackers}"
        else:
            uris = [u.get("uri") for f in st.get("files") or [] for u in f.get("uris") or [] if u.get("uri")]
            if not uris:
                return {"status": "error", "message": "Original link not available; add it again"}
            uri = uris[0]
        aria2.remove(gid)
        return {"status": "success", "gid": aria2.add_uri(uri, st.get("dir") or str(DOWNLOADS_DIR), keep)}

    if not p.get("gid"):
        return {"status": "error", "message": "Missing gid"}
    try:
        return await run_in_threadpool(_retry, p["gid"])
    except Exception as e:
        return {"status": "error", "message": str(e)}


_UNSAFE_NAME = re.compile(r'[\\/:*?"<>|\x00-\x1f]+')
CDN_HEADERS = [
    "User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
    "Referer: https://videodownloader.site/",
]


def _add_http_download(url: str, name: str = None):
    """Direct (non-torrent) file: queue it in aria2 like a torrent, so it lands in
    the download folder, shows on the Downloads page and uses 16 connections,
    instead of going through the browser's downloader."""
    headers = []
    parsed = urllib.parse.urlparse(url)
    # Our own CDN proxy link: download the real CDN URL directly with its headers
    if parsed.path == "/api/omnisave/download":
        q = urllib.parse.parse_qs(parsed.query)
        url = (q.get("url") or [""])[0]
        name = name or (q.get("filename") or [None])[0]
        headers = CDN_HEADERS
        parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        return {"status": "error", "message": "Unsupported download link"}
    if parsed.hostname in ("localhost", "127.0.0.1", "::1") or parsed.hostname.startswith("192.168."):
        return {"status": "error", "message": "Refusing to download from a local address"}

    out = _UNSAFE_NAME.sub(" ", name or os.path.basename(urllib.parse.unquote(parsed.path)) or "video.mp4").strip(" .")
    if not Path(out).suffix:
        out += ".mp4"
    for d in aria2.all_tasks(max_age=0):
        if d.get('status') in ('active', 'waiting', 'paused') and \
                any(Path(f.get('path') or '').name == out for f in d.get('files') or []):
            return {"status": "success", "gid": d.get('gid'), "existing": True}
    if (DOWNLOADS_DIR / out).exists() and not Path(str(DOWNLOADS_DIR / out) + ".aria2").exists():
        return {"status": "success", "existing": True, "message": "Already downloaded"}
    opts = {"out": out, "max-connection-per-server": "16", "split": "16", "min-split-size": "4M"}
    if headers:
        opts["header"] = headers
    return {"status": "success", "gid": aria2.add_uri(url, str(DOWNLOADS_DIR), opts)}


# POST only: a GET here let any web page queue downloads through an <img> tag
@app.post("/api/download")
async def download_torrent(magnet: str = None, request: Request = None):
    p = await _request_params(request, magnet=magnet)
    target_magnet = p.get("magnet")
    if not target_magnet and p.get("url"):
        try:
            return await run_in_threadpool(_add_http_download, str(p["url"]), p.get("name"))
        except Exception as e:
            return {"status": "error", "message": str(e)}
    if not target_magnet:
        return {"status": "error", "message": "Missing magnet or url"}

    try:
        file_no = int(p.get("fileIdx")) + 1 if p.get("fileIdx") not in (None, "") else None  # aria2 is 1-based
    except (TypeError, ValueError):
        file_no = None

    def _add():
        os.makedirs(DOWNLOADS_DIR, exist_ok=True)
        # Don't add the same torrent twice
        ih = re.search(r'btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})', target_magnet)
        if ih:
            h = ih.group(1).lower()
            for d in aria2.all_tasks(max_age=0):
                if d.get('infoHash', '').lower() == h and d.get('status') in ('active', 'waiting', 'paused'):
                    # Another episode from a season pack that's already queued: add it to the selection
                    files = d.get('files', [])
                    if file_no and len(files) > 1:
                        chosen = {int(f['index']) for f in files if f.get('selected') == 'true'}
                        if file_no not in chosen:
                            chosen.add(file_no)
                            aria2.change_option(d['gid'], {'select-file': ",".join(map(str, sorted(chosen)))})
                            return {"status": "success", "gid": d.get('gid')}
                    return {"status": "success", "gid": d.get('gid'), "existing": True}
        extra = {"select-file": str(file_no)} if file_no else None
        return {"status": "success", "gid": aria2.add_uri(target_magnet, str(DOWNLOADS_DIR), extra)}

    try:
        return await run_in_threadpool(_add)
    except Exception as e:
        return {"status": "error", "message": str(e)}


@app.get("/api/downloads")
def get_downloads():
    try:
        active, waiting, stopped = aria2.snapshot()
        all_downloads = []
        claimed_paths = set()  # files owned by a live aria2 task
        seen_gids = set()

        # 1. Live aria2 tasks
        for d in active + waiting + stopped:
            gid = d.get("gid")
            if not gid or gid in seen_gids:
                continue
            seen_gids.add(gid)
            status = d.get("status", "active")

            # Magnet metadata tasks that already spawned the real download
            if d.get('followedBy') or status == "removed":
                continue

            for f in d.get('files') or []:
                if f.get('path'):
                    claimed_paths.add(os.path.normcase(os.path.normpath(f['path'])))

            name = _task_name(d)
            is_meta = not name or name.startswith('[METADATA]')
            main = _task_main_file(d)
            total = int(d.get('totalLength', 0) or 0)
            completed = int(d.get('completedLength', 0) or 0)
            speed = int(d.get('downloadSpeed', 0) or 0)

            if is_meta:
                if status in ("complete", "error"):
                    continue
                ih = d.get('infoHash', '')
                name = f"Fetching torrent info [{ih[:8]}]" if ih else "Connecting to swarm..."

            if status == "complete" and total < 1_000_000:
                continue

            ui_status = {
                "active": "connecting" if (is_meta or (total == 0 and speed == 0)) else "downloading",
                "waiting": "queued",
                "paused": "paused",
                "error": "error",
                "complete": "complete",
            }.get(status, status)
            if status == "active" and total > 0 and completed >= total:
                ui_status = "complete"

            pct = round(completed / total * 100, 1) if total > 0 else 0.0
            eta = int((total - completed) / speed) if speed > 0 and total > completed else None
            stream_name = os.path.basename(main['path']) if main else name
            file_path = main['path'] if main else ""

            all_downloads.append({
                "id": gid,
                "gid": gid,
                "kind": "torrent",
                "name": name,
                "status": ui_status,
                "pct": pct,
                "totalBytes": total,
                "completedBytes": completed,
                "downloadSpeed": speed,
                "uploadSpeed": int(d.get('uploadSpeed', 0) or 0),
                "etaSeconds": eta,
                "seeds": int(d.get('numSeeders', 0) or 0),
                "connections": int(d.get('connections', 0) or 0),
                "fileCount": len(d.get('files') or []),
                "error": d.get('errorMessage') if status == "error" else None,
                "file_path": file_path,
                "audioFix": audio_fix_status(file_path) if ui_status == "complete" else None,
                "stream_url": _stream_url(stream_name) if not is_meta and completed > 5 * 1024 * 1024 else "",
                "progress": {
                    "pct": pct,
                    "comp": format_bytes(completed),
                    "total": format_bytes(total),
                    "speed": format_bytes(speed) + "/s",
                    "eta": format_eta_sec(eta) if eta else ("Done" if ui_status == "complete" else "?"),
                },
            })

        # 2. Finished files in the library that no live task owns
        for item in _scan_library():
            p = item["path"]
            if os.path.normcase(os.path.normpath(str(p))) in claimed_paths:
                continue
            size = item["size"]
            folder = p.parent.name if p.parent not in _library_roots() else None
            all_downloads.append({
                "id": _file_id(p),
                "gid": _file_id(p),
                "kind": "file",
                "name": p.name,
                "folder": folder,
                # A leftover .aria2 control file means the transfer never finished
                "status": "incomplete" if item["partial"] else "complete",
                "pct": 100.0 if not item["partial"] else 0.0,
                "totalBytes": size,
                "completedBytes": size,
                "downloadSpeed": 0,
                "uploadSpeed": 0,
                "etaSeconds": None,
                "seeds": 0,
                "connections": 0,
                "fileCount": 1,
                "error": None,
                "addedAt": item["mtime"],
                "file_path": str(p),
                "audioFix": None if item["partial"] else audio_fix_status(str(p)),
                "stream_url": _stream_url(p.name),
                "progress": {
                    "pct": 100.0,
                    "comp": format_bytes(size),
                    "total": format_bytes(size),
                    "speed": "0 B/s",
                    "eta": "Done",
                },
            })

        for i, d in enumerate(all_downloads):
            d["index"] = i

        total_speed = sum(d["downloadSpeed"] for d in all_downloads)
        return {
            "downloads": all_downloads,
            "stats": {
                "downloadSpeed": total_speed,
                "active": sum(1 for d in all_downloads if d["status"] in ("downloading", "connecting")),
                "engineOnline": aria2.available(),
                "downloadDir": str(DOWNLOADS_DIR),
            },
        }
    except Exception as e:
        return {"error": str(e), "downloads": []}


def _delete_path(p: Path):
    if not _within_downloads(p) or p.resolve() == DOWNLOADS_DIR.resolve():
        return
    try:
        if p.is_dir():
            shutil.rmtree(p, ignore_errors=True)
        elif p.exists():
            p.unlink()
    except Exception as e:
        print(f"File delete error: {e}")
    sidecar = Path(str(p) + ".aria2")
    if sidecar.exists():
        try:
            sidecar.unlink()
        except Exception:
            pass


def _delete_task_files(d):
    """Delete a torrent's files; for multi-file torrents remove its whole folder."""
    name = d.get('bittorrent', {}).get('info', {}).get('name')
    task_dir = Path(d.get('dir') or DOWNLOADS_DIR)
    if name and len(d.get('files') or []) > 1:
        _delete_path(task_dir / name)
        _delete_path(Path(str(task_dir / name) + ".aria2"))
        return
    for f in d.get('files') or []:
        if f.get('path') and not f['path'].startswith('[METADATA]'):
            _delete_path(Path(f['path']))


def _cancel(gid=None, name=None, index=None, delete_files=True):
    if gid is None and index is not None:
        listing = get_downloads().get("downloads", [])
        if 0 <= int(index) < len(listing):
            gid = listing[int(index)]["gid"]

    # Library file
    if gid and gid.startswith("file_"):
        for item in _scan_library(max_age=0):
            if _file_id(item["path"]) == gid:
                _delete_path(item["path"])
                parent = item["path"].parent
                # Tidy up an emptied torrent folder
                if parent != DOWNLOADS_DIR and _within_downloads(parent):
                    try:
                        if not any(parent.iterdir()):
                            parent.rmdir()
                    except Exception:
                        pass
        _invalidate_library()
        return {"status": "success", "message": "Deleted"}

    tasks = aria2.all_tasks(max_age=0)
    targets = []
    if gid:
        targets = [d for d in tasks if d.get('gid') == gid or d.get('following') == gid
                   or gid in (d.get('followedBy') or [])]
    elif name:
        unquoted = urllib.parse.unquote(name)
        targets = [d for d in tasks if _task_name(d) in (name, unquoted)]
        if not targets:
            # A plain file on disk referenced by name
            for c in (DOWNLOADS_DIR / name, DOWNLOADS_DIR / unquoted):
                if c.exists():
                    _delete_path(c)
            _invalidate_library()
            return {"status": "success", "message": "Deleted"}

    if not targets:
        return {"status": "error", "message": "Download not found"}

    for d in targets:
        aria2.remove(d['gid'])
    if delete_files:
        # Give aria2 a moment to release file handles before deleting (Windows locks open files)
        time.sleep(0.3)
        for d in targets:
            _delete_task_files(d)
    _invalidate_library()
    return {"status": "success", "message": "Cancelled and removed"}


# POST only: a GET here let any page delete files via <img src=".../api/cancel?index=0">
@app.post("/api/cancel")
async def cancel_download(gid: str = None, name: str = None, index: int = None,
                          delete_files: bool = None, request: Request = None):
    p = await _request_params(request, gid=gid, name=name, index=index, delete_files=delete_files)
    try:
        return await run_in_threadpool(
            _cancel, p.get("gid"), p.get("name"), p.get("index"),
            True if p.get("delete_files") is None else bool(p.get("delete_files")))
    except Exception as e:
        return {"status": "error", "message": str(e)}


@app.post("/api/downloads/pause")
async def pause_download(gid: str = None, request: Request = None):
    p = await _request_params(request, gid=gid)
    if not p.get("gid"):
        return {"status": "error", "message": "Missing gid"}
    ok = await run_in_threadpool(aria2.pause, p["gid"])
    return {"status": "success" if ok else "error"}


@app.post("/api/downloads/resume")
async def resume_download(gid: str = None, request: Request = None):
    p = await _request_params(request, gid=gid)
    if not p.get("gid"):
        return {"status": "error", "message": "Missing gid"}
    ok = await run_in_threadpool(aria2.unpause, p["gid"])
    return {"status": "success" if ok else "error"}


@app.post("/api/downloads/pause_all")
def pause_all():
    if aria2.available():
        aria2.invalidate()
        try:
            aria2.server.aria2.forcePauseAll()
        except Exception as e:
            return {"status": "error", "message": str(e)}
    return {"status": "success"}


@app.post("/api/downloads/resume_all")
def resume_all():
    if aria2.available():
        aria2.invalidate()
        try:
            aria2.server.aria2.unpauseAll()
        except Exception as e:
            return {"status": "error", "message": str(e)}
    return {"status": "success"}


@app.post("/api/downloads/clear")
def clear_finished():
    """Drop completed / failed results from aria2's list (files are kept)."""
    if aria2.available():
        aria2.invalidate()
        try:
            aria2.server.aria2.purgeDownloadResult()
        except Exception as e:
            return {"status": "error", "message": str(e)}
    return {"status": "success"}


def _resolve_download_path(name=None, gid=None):
    if gid:
        if gid.startswith("file_"):
            for item in _scan_library(max_age=0):
                if _file_id(item["path"]) == gid:
                    return item["path"]
        else:
            d = aria2.tell_status(gid)
            main = _task_main_file(d) if d else None
            if main and Path(main['path']).exists():
                return Path(main['path'])
    if name:
        return resolve_download_file(name)
    return None


# POST only, and video files only: os.startfile *runs* whatever it's given, and
# torrents sometimes carry scripts (.vbs/.exe) next to the video. A GET here let
# any web page execute such a file via <img src=".../open_player?name=x.vbs">.
@app.post("/api/open_player")
async def open_in_system_player(name: str = None, gid: str = None, request: Request = None):
    p = await _request_params(request, name=name, gid=gid)

    def _open():
        target = _resolve_download_path(p.get("name"), p.get("gid"))
        if target and target.suffix.lower() not in VIDEO_EXTS:
            return {"status": "error", "message": "Only video files can be opened"}
        if target and target.exists() and not target.is_dir() and _within_downloads(target):
            try:
                os.startfile(str(target))
                return {"status": "success", "message": f"Opened {target.name} in media player", "file": str(target)}
            except Exception as e:
                return {"status": "error", "message": f"Failed to open player: {e}"}
        return {"status": "error", "message": "Video file is still downloading or not found on disk"}

    return await run_in_threadpool(_open)


@app.post("/api/downloads/open_folder")
async def open_folder(name: str = None, gid: str = None, request: Request = None):
    p = await _request_params(request, name=name, gid=gid)

    def _open():
        target = _resolve_download_path(p.get("name"), p.get("gid"))
        try:
            if target and target.exists():
                subprocess.Popen(["explorer", "/select,", str(target)])
            else:
                os.makedirs(DOWNLOADS_DIR, exist_ok=True)
                os.startfile(str(DOWNLOADS_DIR))
            return {"status": "success"}
        except Exception as e:
            return {"status": "error", "message": str(e)}

    return await run_in_threadpool(_open)


@app.get("/api/play")
@app.post("/api/play")
async def play_download(gid: str = None, index: int = None, request: Request = None):
    p = await _request_params(request, gid=gid, index=index)
    try:
        downloads = (await run_in_threadpool(get_downloads)).get("downloads", [])
        target = None
        if p.get("gid"):
            target = next((d for d in downloads if d["gid"] == p["gid"]), None)
        elif p.get("index") is not None and int(p["index"]) < len(downloads):
            target = downloads[int(p["index"])]

        if target:
            stream_name = Path(target["file_path"]).name if target.get("file_path") else target["name"]
            return {"status": "success", "stream_url": _stream_url(stream_name), "name": target["name"]}
        return {"status": "error", "message": "Download not found"}
    except Exception as e:
        return {"status": "error", "message": str(e)}


_path_cache = {}
_path_cache_lock = threading.Lock()


def resolve_download_file(filename: str):
    """Map a requested name to a file inside downloads/. Video players send many
    range requests per file, so cache the result instead of walking the tree each time."""
    decoded = urllib.parse.unquote(filename).strip()
    with _path_cache_lock:
        hit = _path_cache.get(decoded)
    if hit and hit.exists():
        return hit

    basename = Path(decoded).name
    found = None
    direct = DOWNLOADS_DIR / decoded
    if direct.is_file() and _within_downloads(direct):
        found = direct
    if not found and DOWNLOADS_DIR.exists():
        for root, dirs, files in os.walk(DOWNLOADS_DIR):
            if basename in files:
                found = Path(root) / basename
                break
    if not found:
        clean_words = [re.sub(r'[^a-zA-Z0-9]', '', w).lower() for w in basename.split() if len(w) >= 3]
        if clean_words and DOWNLOADS_DIR.exists():
            for root, dirs, files in os.walk(DOWNLOADS_DIR):
                for f in files:
                    if f.endswith('.aria2'):
                        continue
                    f_clean = re.sub(r'[^a-zA-Z0-9]', ' ', f).lower()
                    if all(w in f_clean for w in clean_words):
                        chk = Path(root) / f
                        if chk.stat().st_size > 0:
                            found = chk
                            break
                if found:
                    break
    if found:
        with _path_cache_lock:
            if len(_path_cache) > 256:
                _path_cache.clear()
            _path_cache[decoded] = found
    return found

# ── Piece-aware streaming ────────────────────────────────────────────
# aria2 writes torrent pieces out of order into a sparse file, so reading a
# file that is still downloading returns zeros for missing pieces. For files
# of an unfinished task, check aria2's bitfield and wait for real data.
_bitfield_cache = {}
_bitfield_lock = threading.Lock()
STREAM_PIECE_WAIT = 120  # give up if the needed piece doesn't arrive in this long


def _has_pieces(bitfield, piece_len, start, end):
    if not bitfield or piece_len <= 0:
        return False
    for i in range(start // piece_len, end // piece_len + 1):
        c = i >> 2
        if c >= len(bitfield) or not (int(bitfield[c], 16) >> (3 - (i & 3))) & 1:
            return False
    return True


def _live_bitfield(gid, max_age=0.5):
    """(status, bitfield) for one task, cached briefly: a player issues many reads."""
    now = time.time()
    with _bitfield_lock:
        hit = _bitfield_cache.get(gid)
        if hit and now - hit[0] < max_age:
            return hit[1]
    try:
        st = aria2.server.aria2.tellStatus(gid, ["status", "bitfield"])
        val = (st.get("status"), st.get("bitfield", ""))
    except Exception:
        val = ("error", "")
    with _bitfield_lock:
        _bitfield_cache[gid] = (now, val)
    return val


def _torrent_file_info(file_path: Path, tasks=None):
    """If file_path belongs to an unfinished torrent task, return
    {gid, offset, length, piece_len}; offset is the file's byte offset in the torrent."""
    target = os.path.normcase(os.path.abspath(file_path))
    for d in (tasks if tasks is not None else aria2.all_tasks()):
        if d.get("status") in ("complete", "removed") or not d.get("bittorrent"):
            continue
        files = d.get("files", [])
        for f in files:
            if not f.get("path") or os.path.normcase(os.path.abspath(f["path"])) != target:
                continue
            idx = int(f.get("index", 1))
            offset = sum(int(o.get("length", 0)) for o in files if int(o.get("index", 0)) < idx)
            return {"gid": d["gid"], "offset": offset, "length": int(f.get("length", 0)),
                    "piece_len": int(d.get("pieceLength", 0) or 0)}
    return None


def _head_ready(task, fentry, need=8 * 1024 * 1024):
    """True when the first `need` bytes of a file inside a torrent are downloaded."""
    files = task.get("files", [])
    idx = int(fentry.get("index", 1))
    offset = sum(int(o.get("length", 0)) for o in files if int(o.get("index", 0)) < idx)
    length = int(fentry.get("length", 0))
    if length <= 0:
        return False
    return _has_pieces(task.get("bitfield", ""), int(task.get("pieceLength", 0) or 0),
                       offset, offset + min(need, length) - 1)


def torrent_range_streamer(file_path, start, end, info, chunk_size=1024 * 1024):
    """Like range_streamer, but only yields byte ranges whose pieces are complete."""
    gid, off, plen = info["gid"], info["offset"], info["piece_len"]
    pos = start
    with open(file_path, "rb") as f:
        while pos <= end:
            n = min(chunk_size, end - pos + 1)
            waited = 0.0
            while True:
                status, bitfield = _live_bitfield(gid)
                if status == "complete" or _has_pieces(bitfield, plen, off + pos, off + pos + n - 1):
                    break
                if status in ("error", "removed") or waited >= STREAM_PIECE_WAIT:
                    return
                time.sleep(0.5)
                waited += 0.5
            f.seek(pos)
            data = f.read(n)
            if not data:
                return
            pos += len(data)
            yield data


@app.get("/api/stream_file/{filename:path}")
@app.head("/api/stream_file/{filename:path}")
def stream_file(filename: str, request: Request, download: bool = False):
    file_path = resolve_download_file(filename)
    if not file_path or not file_path.exists() or not _within_downloads(file_path):
        raise HTTPException(status_code=404, detail="File not found")

    torrent_info = _torrent_file_info(file_path)
    # A still-downloading file is shorter/sparse on disk; advertise its real size
    file_size = torrent_info["length"] if torrent_info and torrent_info["length"] else os.path.getsize(str(file_path))
    range_header = request.headers.get("Range")
    is_download = download or request.query_params.get("download") in ["1", "true"]

    content_type = {
        ".mkv": "video/x-matroska",
        ".webm": "video/webm",
        ".avi": "video/x-msvideo",
        ".ts": "video/mp2t",
    }.get(file_path.suffix.lower(), "video/mp4")

    safe_name = file_path.name.replace('"', '').replace(';', '')
    encoded_name = urllib.parse.quote(safe_name)
    headers = {"Accept-Ranges": "bytes", "Content-Type": content_type}
    if is_download:
        headers["Content-Disposition"] = f"attachment; filename*=UTF-8''{encoded_name}; filename=\"{safe_name}\""
        headers["Content-Type"] = "application/octet-stream"

    start, end, status = 0, max(0, file_size - 1), 200
    if range_header and range_header.startswith("bytes="):
        spec = range_header[6:].split(",")[0].strip()
        first, _, last = spec.partition("-")
        try:
            if first:
                start = int(first)
                end = int(last) if last else file_size - 1
            elif last:  # suffix range: last N bytes
                start = max(0, file_size - int(last))
                end = file_size - 1
        except ValueError:
            start, end = 0, file_size - 1
        end = min(end, file_size - 1)
        if start >= file_size or start > end:
            return Response(status_code=416, headers={"Content-Range": f"bytes */{file_size}"})
        status = 206
        headers["Content-Range"] = f"bytes {start}-{end}/{file_size}"

    headers["Content-Length"] = str(end - start + 1)
    if request.method == "HEAD":
        return Response(status_code=status, headers=headers)
    if torrent_info and torrent_info["piece_len"]:
        body = torrent_range_streamer(str(file_path), start, end, torrent_info)
    else:
        body = range_streamer(str(file_path), start, end)
    return StreamingResponse(body, status_code=status, headers=headers)


# ── Audio fix: Chromium/Electron can't decode Dolby (AC3/E-AC3/TrueHD) or DTS ──
# ffmpeg copies the video untouched and re-encodes only the audio to AAC, as
# fragmented MP4 the <video> element can play. Seeking restarts at ?start=.
BROWSER_AUDIO = {"aac", "mp3", "opus", "vorbis", "flac", "pcm_s16le", "pcm_s24le", "pcm_f32le"}
BROWSER_VIDEO = {"h264", "hevc", "vp8", "vp9", "av1"}
_probe_cache = {}


def _ffmpeg_bin(name):
    found = shutil.which(name)
    if found:
        return found
    # winget installs ffmpeg under the user's WinGet packages (PATH may not be
    # refreshed yet); a manual install lives in %LOCALAPPDATA%\NightFlix\tools
    local = Path(os.environ.get("LOCALAPPDATA", ""))
    for pattern in (f"Microsoft/WinGet/Packages/Gyan.FFmpeg*/*/bin/{name}.exe",
                    f"NightFlix/tools/ffmpeg*/bin/{name}.exe"):
        for p in local.glob(pattern):
            return str(p)
    # pip package imageio-ffmpeg bundles an ffmpeg build (no ffprobe)
    if name == "ffmpeg":
        try:
            import imageio_ffmpeg
            return imageio_ffmpeg.get_ffmpeg_exe()
        except Exception:
            pass
    return None


def _probe_with_ffmpeg(ffmpeg, src):
    """Codec info from `ffmpeg -i` stderr when ffprobe isn't installed."""
    out = subprocess.run([ffmpeg, "-hide_banner", "-i", src], capture_output=True, timeout=25,
                         creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    text = out.stderr.decode("utf-8", "ignore")
    dur = re.search(r"Duration:\s*(\d+):(\d+):([\d.]+)", text)
    video = re.search(r"Stream #\S+.*?: Video: (\w+)", text)
    audio = re.search(r"Stream #\S+.*?: Audio: (\w+)", text)
    return {
        "duration": int(dur.group(1)) * 3600 + int(dur.group(2)) * 60 + float(dur.group(3)) if dur else 0,
        "video": video.group(1) if video else None,
        "audio": audio.group(1) if audio else None,
    }


# ─── Post-download audio fix ─────────────────────────────────────────
# Most torrent rips carry Dolby (AC3/E-AC3), DTS or TrueHD audio. Windows'
# Media Player, browsers and many TVs/phones play those silently. After a
# download finishes, add a stereo AAC track as the default audio (video and
# the original tracks are copied untouched), so every player has sound.
_SILENT_CODECS = {"ac3", "eac3", "dts", "truehd", "mlp", "dca"}
_FIXABLE_EXT = {".mkv", ".mp4", ".m4v", ".mov"}
_AUDIO_FIX_FILE = BASE_DIR / "audio_fix.json"
_audio_fix_state = {}          # path -> queued | fixing | fixed | ok | failed | busy
_audio_fix_done = {}           # "path|size" -> final state, persisted
_audio_fix_busy_at = {}
_audio_fix_lock = threading.Lock()
_audio_fix_pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="nf-audiofix")

try:
    _audio_fix_done = json.loads(_AUDIO_FIX_FILE.read_text(encoding="utf-8"))
except Exception:
    _audio_fix_done = {}


def _audio_fix_key(path):
    try:
        return f"{os.path.normcase(path)}|{os.path.getsize(path)}"
    except OSError:
        return None


def _save_audio_fix():
    try:
        _AUDIO_FIX_FILE.write_text(json.dumps(_audio_fix_done), encoding="utf-8")
    except Exception:
        pass


def audio_fix_status(path):
    """State for the Downloads page; queues a check for finished video files."""
    if not path or Path(path).suffix.lower() not in _FIXABLE_EXT:
        return None
    with _audio_fix_lock:
        state = _audio_fix_state.get(path)
        if state in ("queued", "fixing"):
            return state
        key = _audio_fix_key(path)
        if key and key in _audio_fix_done:
            return _audio_fix_done[key]
        if not key or not _ffmpeg_bin("ffmpeg"):
            return state
        if state == "busy" and time.time() - _audio_fix_busy_at.get(path, 0) < 300:
            return state  # was open in a player; retry every 5 min
        _audio_fix_state[path] = "queued"
    _audio_fix_pool.submit(_audio_fix_run, path)
    return "queued"


def _audio_fix_run(path):
    ffmpeg = _ffmpeg_bin("ffmpeg")
    key = _audio_fix_key(path)
    flags = getattr(subprocess, "CREATE_NO_WINDOW", 0) | getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0)

    def finish(state, persist=True):
        with _audio_fix_lock:
            _audio_fix_state[path] = state
            k = _audio_fix_key(path) if state == "fixed" else key
            if persist and k:
                _audio_fix_done[k] = state
        if persist:
            _save_audio_fix()

    try:
        codec = (_probe_with_ffmpeg(ffmpeg, path).get("audio") or "").lower()
        if codec not in _SILENT_CODECS:
            return finish("ok")
        with _audio_fix_lock:
            _audio_fix_state[path] = "fixing"
        src = Path(path)
        tmp = src.with_name(src.stem + ".nfaudio" + src.suffix)
        cmd = [ffmpeg, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", str(src),
               "-map", "0:v?", "-map", "0:a:0", "-map", "0:a?", "-map", "0:s?"]
        if src.suffix.lower() == ".mkv":
            cmd += ["-map", "0:t?"]  # embedded subtitle fonts
        cmd += ["-c", "copy", "-c:a:0", "aac", "-b:a:0", "192k", "-ac:a:0", "2",
                "-disposition:a:0", "default", "-disposition:a:1", "0",
                "-metadata:s:a:0", "title=Stereo AAC (plays everywhere)",
                "-max_muxing_queue_size", "4096", str(tmp)]
        print(f"[audio-fix] {src.name}: {codec} -> adding AAC track")
        r = subprocess.run(cmd, capture_output=True, timeout=3 * 3600, creationflags=flags)
        if r.returncode != 0 or not tmp.exists() or tmp.stat().st_size < src.stat().st_size * 0.5:
            print(f"[audio-fix] failed for {src.name}: {r.stderr.decode('utf-8', 'ignore')[-300:]}")
            tmp.unlink(missing_ok=True)
            return finish("failed")
        try:
            os.replace(tmp, src)
        except PermissionError:
            # Open in a player right now; try again on a later poll
            tmp.unlink(missing_ok=True)
            _audio_fix_busy_at[path] = time.time()
            return finish("busy", persist=False)
        print(f"[audio-fix] done: {src.name}")
        finish("fixed")
    except Exception as e:
        print(f"[audio-fix] error for {path}: {e}")
        finish("failed")


def _local_media_url(src: str):
    """Only our own stream URLs may be fed to ffmpeg (no arbitrary fetching)."""
    try:
        u = urllib.parse.urlparse(src)
    except Exception:
        return None
    if u.scheme != "http" or u.hostname != "127.0.0.1":
        return None
    if (u.port == API_PORT and u.path.startswith("/api/stream_file/")) or \
            (u.port == STREAM_ENGINE_PORT and u.path.startswith("/stream/")):
        return src
    return None


@app.get("/api/probe")
def probe_media(src: str):
    src = _local_media_url(src)
    if not src:
        raise HTTPException(status_code=400, detail="Unsupported source")
    if src in _probe_cache:
        return _probe_cache[src]
    ffprobe, ffmpeg = _ffmpeg_bin("ffprobe"), _ffmpeg_bin("ffmpeg")
    if not ffprobe and not ffmpeg:
        return {"available": False}
    try:
        if ffprobe:
            out = subprocess.run(
                [ffprobe, "-v", "error", "-show_entries", "stream=codec_type,codec_name:format=duration",
                 "-of", "json", src],
                capture_output=True, timeout=25, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            info = json.loads(out.stdout or b"{}")
            streams = info.get("streams", [])
            found = {
                "duration": float((info.get("format") or {}).get("duration") or 0),
                "video": next((s.get("codec_name") for s in streams if s.get("codec_type") == "video"), None),
                "audio": next((s.get("codec_name") for s in streams if s.get("codec_type") == "audio"), None),
            }
        else:
            found = _probe_with_ffmpeg(ffmpeg, src)
    except Exception as e:
        return {"available": True, "error": str(e)}
    video, audio = found["video"], found["audio"]
    res = {
        "available": True,
        **found,
        "needsAudioFix": bool(audio) and audio not in BROWSER_AUDIO and (video in BROWSER_VIDEO),
    }
    _probe_cache[src] = res
    return res


@app.get("/api/transcode")
def transcode_audio(src: str, start: float = 0.0):
    src = _local_media_url(src)
    ffmpeg = _ffmpeg_bin("ffmpeg")
    if not src or not ffmpeg:
        raise HTTPException(status_code=400, detail="Unsupported source or ffmpeg missing")
    probe = _probe_cache.get(src) or {}
    cmd = [ffmpeg, "-hide_banner", "-loglevel", "error"]
    if start > 0:
        cmd += ["-ss", f"{start:.2f}"]
    cmd += ["-i", src, "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-c:v", "copy"]
    if probe.get("video") == "hevc":
        cmd += ["-tag:v", "hvc1"]  # Chromium only accepts HEVC in MP4 with the hvc1 tag
    cmd += ["-c:a", "aac", "-b:a", "192k", "-ac", "2",
            "-f", "mp4", "-movflags", "frag_keyframe+empty_moov+default_base_moof", "pipe:1"]
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))

    def pump():
        try:
            while True:
                chunk = proc.stdout.read(256 * 1024)
                if not chunk:
                    break
                yield chunk
        finally:
            # Player seeked or closed: stop ffmpeg rather than transcoding the whole file
            proc.kill()
            proc.wait(timeout=5)

    return StreamingResponse(pump(), media_type="video/mp4", headers={"Cache-Control": "no-store"})


@app.get("/api/direct_download")
async def direct_download(magnet: str = None, name: str = None, url: str = None, request: Request = None):
    downloads_dir = DOWNLOADS_DIR
    os.makedirs(downloads_dir, exist_ok=True)

    # 1. Direct web stream redirect
    if url and (url.startswith("http://") or url.startswith("https://")):
        return RedirectResponse(url)

    target_name = name
    # Disk walks and aria2 RPC are blocking; keep them off the event loop
    target_path = await run_in_threadpool(find_cached_download_file, target_name, downloads_dir)

    if target_path and target_path.exists():
        has_aria_sidecar = any([
            Path(str(target_path) + ".aria2").exists(),
            (downloads_dir / f"{target_path.name}.aria2").exists(),
            (target_path.parent / f"{target_path.parent.name}.aria2").exists(),
            (downloads_dir / f"{target_path.parent.name}.aria2").exists()
        ])
        if not has_aria_sidecar:
            return stream_file(target_path.name, request, download=True)

    if magnet:
        try:
            await run_in_threadpool(aria2.add_uri, magnet, str(downloads_dir),
                                    {"allow-overwrite": "false", "auto-file-renaming": "false"})
        except Exception:
            pass

        for _ in range(12):
            await asyncio.sleep(0.5)
            active, _waiting, stopped = await run_in_threadpool(aria2.snapshot)
            for d in active + stopped[:20]:
                if d.get('status') == 'complete':
                    if d.get('files') and len(d['files']) > 0 and d['files'][0].get('path'):
                        candidate = Path(d['files'][0]['path'])
                        if candidate.exists() and candidate.stat().st_size > 0:
                            target_path = candidate
                            break
            if target_path:
                break

    if target_path and target_path.exists():
        has_aria_sidecar = any([
            Path(str(target_path) + ".aria2").exists(),
            (downloads_dir / f"{target_path.name}.aria2").exists(),
            (target_path.parent / f"{target_path.parent.name}.aria2").exists(),
            (downloads_dir / f"{target_path.parent.name}.aria2").exists()
        ])
        if not has_aria_sidecar:
            return stream_file(target_path.name, request, download=True)

    if target_name:
        for c in [downloads_dir / target_name, downloads_dir / urllib.parse.unquote(target_name).strip()]:
            if c.exists() and not Path(str(c) + ".aria2").exists():
                return stream_file(c.name, request, download=True)

    accept = request.headers.get("accept", "") if request else ""
    if "text/html" in accept:
        display_title = urllib.parse.unquote(target_name or 'Media').replace('"', '&quot;')
        html_content = f"""<!DOCTYPE html>
<html>
<head>
    <meta charset="utf-8">
    <meta http-equiv="refresh" content="3">
    <title>Downloading {display_title}</title>
    <style>
        body {{ background: #0a0f14; color: #fff; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }}
        .card {{ background: #121c24; border: 1px solid #1e2e3b; border-radius: 16px; padding: 36px 44px; text-align: center; max-width: 480px; box-shadow: 0 20px 50px rgba(0,0,0,0.6); }}
        .spinner {{ border: 3px solid rgba(0,223,182,0.2); border-top-color: #00dfb6; border-radius: 50%; width: 44px; height: 44px; animation: spin 0.8s linear infinite; margin: 0 auto 20px; }}
        @keyframes spin {{ to {{ transform: rotate(360deg); }} }}
        h2 {{ margin: 0 0 10px; font-size: 1.25rem; color: #fff; }}
        p {{ color: #8fa3b0; font-size: 0.92rem; line-height: 1.5; margin: 0 0 20px; }}
        .badge {{ display: inline-block; background: rgba(0,223,182,0.12); color: #00dfb6; padding: 6px 14px; border-radius: 20px; font-size: 0.82rem; font-weight: 600; }}
    </style>
</head>
<body>
    <div class="card">
        <div class="spinner"></div>
        <h2>Buffering High-Speed Download</h2>
        <p>Connecting to swarm and verifying pieces. Keep this tab open &mdash; your browser download will begin automatically.</p>
        <div class="badge">Multi-Swarm Acceleration Active</div>
    </div>
</body>
</html>"""
        return HTMLResponse(content=html_content, status_code=200)

    return JSONResponse(
        status_code=503,
        content={"status": "buffering", "message": "Downloading video from swarm... Please wait until 100% complete."}
    )

# ─────────────────────────────────────────────────────────────────────
# Cloud Seedbox & Debrid Engine Client (Oracle VPS @ 84.8.152.134 — dedicated NightFlix box as of 2026-11-14; was on 152.67.157.192, now trading-only)
# ─────────────────────────────────────────────────────────────────────
# New VPS 84.8.152.134 (nightflex). NOTE: this is a Cloudflare *quick* tunnel — the URL changes on every
# restart of nightflix-tunnel, so set CLOUD_SEEDBOX_URL in the env to the live URL (a named tunnel would fix this).
CLOUD_SEEDBOX_URL = os.environ.get("CLOUD_SEEDBOX_URL", "").strip().rstrip("/")

CLOUD_TIMEOUT = 4.0       # hard wall-clock budget per call
CLOUD_RETRY_AFTER = 300   # skip the seedbox this long after it fails
_cloud_down_until = 0.0
CLOUD_STALL_AFTER = 20.0  # seconds of zero progress before falling back to local aria2
_cloud_first_seen = {}
_cloud_stalled = set()


def query_cloud_seedbox(magnet: str, title: str, action: str = "watch"):
    """Circuit breaker around the seedbox. urlopen's timeout is per socket
    operation, so a dead tunnel took ~10s per call and stalled every
    prepare_stream poll before the local aria2 fallback could run."""
    global _cloud_down_until
    if not CLOUD_SEEDBOX_URL or time.time() < _cloud_down_until:
        return None
    future = _bg_pool.submit(_query_cloud_seedbox, magnet, title, action)
    try:
        res = future.result(timeout=CLOUD_TIMEOUT)
    except FutureTimeout:
        res = None
    if res is None:
        _cloud_down_until = time.time() + CLOUD_RETRY_AFTER
        print(f"Cloud seedbox unreachable; using local swarm for {CLOUD_RETRY_AFTER}s")
    return res


def _query_cloud_seedbox(magnet: str, title: str, action: str = "watch"):
    try:
        ih_match = re.search(r'btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})', magnet)
        info_hash = ih_match.group(1).lower() if ih_match else None

        # 1. First check status (fast check)
        status_url = f"{CLOUD_SEEDBOX_URL}/api/cloud/status?name={urllib.parse.quote(title or '')}"
        if info_hash:
            status_url += f"&id={info_hash}"
        
        req = urllib.request.Request(status_url, headers={"User-Agent": "NightFlix-LocalBackend/1.0"})
        with urllib.request.urlopen(req, timeout=3.5) as resp:
            data = json.loads(resp.read().decode())
            st = data.get("status")
            if st in ["ready", "downloading"]:
                is_ready = (st == "ready") or (action == "watch" and data.get("streamable"))
                return {
                    "status": "ready" if is_ready else "buffering",
                    "progress": data.get("progress", 0.0),
                    "bufferedBytes": data.get("completed_bytes", 0),
                    "totalBytes": data.get("total_bytes", 0),
                    "speed": f"⚡ Cloud: {data.get('speed_str', '')}",
                    "seeds": 100,
                    "fileName": data.get("filename") or title,
                    "streamUrl": f"{CLOUD_SEEDBOX_URL}{data.get('stream_url')}" if data.get('stream_url') else None,
                    "downloadUrl": f"{CLOUD_SEEDBOX_URL}{data.get('download_url')}" if data.get('download_url') else None,
                    "source": "cloud_seedbox"
                }

        # 2. If not enqueued or not_found, enqueue it
        enqueue_url = f"{CLOUD_SEEDBOX_URL}/api/cloud/enqueue"
        payload = json.dumps({"magnet": magnet, "title": title}).encode("utf-8")
        eq_req = urllib.request.Request(enqueue_url, data=payload, headers={"Content-Type": "application/json", "User-Agent": "NightFlix-LocalBackend/1.0"})
        with urllib.request.urlopen(eq_req, timeout=4.0) as eq_resp:
            eq_data = json.loads(eq_resp.read().decode())
            if eq_data.get("status") == "ready":
                return {
                    "status": "ready",
                    "progress": 100.0,
                    "bufferedBytes": eq_data.get("file_size", 0),
                    "totalBytes": eq_data.get("file_size", 0),
                    "speed": "⚡ Cloud: Instant Cache",
                    "seeds": 100,
                    "fileName": eq_data.get("filename") or title,
                    "streamUrl": f"{CLOUD_SEEDBOX_URL}{eq_data.get('stream_url')}",
                    "downloadUrl": f"{CLOUD_SEEDBOX_URL}{eq_data.get('download_url')}",
                    "source": "cloud_seedbox"
                }
            return {
                "status": "buffering",
                "progress": 0.0,
                "bufferedBytes": 0,
                "totalBytes": 0,
                "speed": "⚡ Cloud: Enqueued in Datacenter (1 Gbps)",
                "seeds": 100,
                "fileName": title,
                "streamUrl": None,
                "downloadUrl": None,
                "source": "cloud_seedbox"
            }
    except Exception as e:
        print(f"Cloud seedbox query warning: {e}")
        return None

@app.get("/api/cloud_seedbox/status")
def cloud_seedbox_status():
    global _cloud_down_until
    # Quick-tunnel hostnames change after a tunnel restart. Require the current URL.
    if not CLOUD_SEEDBOX_URL:
        return {"status": "not_configured"}
    if time.time() < _cloud_down_until:
        return {"status": "offline", "error": "recently unreachable"}
    try:
        req = urllib.request.Request(f"{CLOUD_SEEDBOX_URL}/", headers={"User-Agent": "NightFlix/1.0"})
        with urllib.request.urlopen(req, timeout=3.0) as resp:
            data = json.loads(resp.read().decode())
            return {"status": "connected", "vps_data": data}
    except Exception as e:
        _cloud_down_until = time.time() + CLOUD_RETRY_AFTER
        return {"status": "offline", "error": "Seedbox health check failed"}

@app.get("/api/prepare_stream")
def prepare_stream(magnet: str = None, name: str = None, url: str = None, action: str = "watch", fileIdx: int = None):
    downloads_dir = DOWNLOADS_DIR
    os.makedirs(downloads_dir, exist_ok=True)

    # 1. Direct Web Stream
    if url and (url.startswith("http://") or url.startswith("https://")):
        return {
            "status": "ready",
            "progress": 100,
            "bufferedBytes": 0,
            "totalBytes": 0,
            "speed": "Direct Stream",
            "seeds": 100,
            "fileName": name or "stream.mp4",
            "streamUrl": url,
            "downloadUrl": url
        }

    target_name = name
    target_path = find_cached_download_file(target_name, downloads_dir)

    if target_path and target_path.exists() and target_path.stat().st_size > 512 * 1024:
        has_aria_sidecar = any([
            Path(str(target_path) + ".aria2").exists(),
            (downloads_dir / f"{target_path.name}.aria2").exists(),
            (target_path.parent / f"{target_path.parent.name}.aria2").exists(),
            (downloads_dir / f"{target_path.parent.name}.aria2").exists()
        ])
        is_corrupt_sparse = False
        try:
            with open(str(target_path), "rb") as f_chk:
                head_chk = f_chk.read(512)
                if head_chk == b"\x00" * len(head_chk):
                    is_corrupt_sparse = True
        except:
            pass

        if not has_aria_sidecar and not is_corrupt_sparse:
            encoded = urllib.parse.quote(target_path.name)
            return {
                "status": "ready",
                "progress": 100,
                "bufferedBytes": target_path.stat().st_size,
                "totalBytes": target_path.stat().st_size,
                "speed": "Disk Cache",
                "seeds": 100,
                "fileName": target_path.name,
                "streamUrl": f"{API_ORIGIN}/api/stream_file/{encoded}",
                "downloadUrl": f"{API_ORIGIN}/api/stream_file/{encoded}?download=1"
            }

    # 2. Torrent swarm buffering
    if not magnet:
        return {"status": "error", "message": "Missing magnet or stream URL"}

    info_hash = None
    ih_match = re.search(r'btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})', magnet)
    if ih_match:
        info_hash = ih_match.group(1).lower()

    # Watching: the stream engine fetches the pieces the player needs first
    if action == "watch":
        engine_res = engine_prepare(magnet, target_name, fileIdx)
        if engine_res:
            return engine_res

    # Priority A: Check & Download via High-Speed Oracle Cloud Seedbox (1 Gbps)
    cloud_key = info_hash or magnet
    cloud_res = None if cloud_key in _cloud_stalled else query_cloud_seedbox(magnet, target_name, action)
    if cloud_res:
        # The seedbox can sit at "resolving metadata" indefinitely; after a grace
        # period with zero progress, hand this torrent to the local swarm instead.
        no_progress = cloud_res.get("status") != "ready" and not cloud_res.get("progress") and not cloud_res.get("bufferedBytes")
        if not no_progress:
            _cloud_first_seen.pop(cloud_key, None)
            return cloud_res
        first = _cloud_first_seen.setdefault(cloud_key, time.time())
        if time.time() - first < CLOUD_STALL_AFTER:
            return cloud_res
        _cloud_stalled.add(cloud_key)
        print(f"Cloud seedbox stalled on {cloud_key[:16]}; using local swarm")

    # Priority B: Fallback to local Aria2 swarm if cloud is offline
    active_tasks = aria2.all_tasks()

    # Check if a task is a pure [METADATA] task
    def is_meta_task(t):
        t_files = t.get('files', [])
        return any(f.get('path', '').startswith('[METADATA]') or Path(f.get('path', '')).name.startswith('[METADATA]') for f in t_files)

    # 1. Match real download tasks first (skip metadata-only tasks)
    matched_task = None
    for d in active_tasks:
        if is_meta_task(d):
            continue
        d_hash = d.get('infoHash', '').lower()
        if (info_hash and d_hash == info_hash) or (target_name and target_name in str(d)):
            matched_task = d
            break

    # 2. If not found in real tasks, check if a metadata task spawned a real task (followedBy)
    if not matched_task and info_hash:
        for d in active_tasks:
            if d.get('infoHash', '').lower() == info_hash and d.get('followedBy'):
                for f_gid in d['followedBy']:
                    try:
                        f_task = aria2.tell_status(f_gid)
                        if f_task and not is_meta_task(f_task):
                            matched_task = f_task
                            break
                    except Exception:
                        pass
            if matched_task:
                break

    # Magnet still fetching its metadata: report that instead of adding a duplicate
    if not matched_task and info_hash:
        for d in active_tasks:
            if d.get('infoHash', '').lower() == info_hash and is_meta_task(d) and \
                    d.get('status') in ('active', 'waiting', 'paused') and not d.get('followedBy'):
                return {
                    "status": "buffering", "progress": 0, "bufferedBytes": 0, "totalBytes": 0,
                    "speed": "Connecting...", "seeds": int(d.get('numSeeders', 0) or 0),
                    "message": f"Fetching torrent info from {d.get('connections', 0)} peers..."
                }

    # 3. Add to aria2 if not found
    if not matched_task:
        try:
            aria2.add_uri(
                magnet, 
                str(downloads_dir), 
                extra_options={
                    "allow-overwrite": "false",
                    "auto-file-renaming": "false",
                    "check-integrity": "false",
                    "bt-prioritize-piece": "head=25M,tail=15M",
                    "max-file-not-found": "5",
                    "bt-max-peers": "60",
                    # Season pack: fetch only the episode being watched
                    **({"select-file": str(fileIdx + 1)} if fileIdx is not None and fileIdx >= 0 else {}),
                }
            )
            # Give aria2 a moment to register
            time.sleep(0.3)
            active, waiting, _ = aria2.snapshot(max_age=0)
            active_tasks = active + waiting
            for d in active_tasks:
                if not is_meta_task(d) and (info_hash and d.get('infoHash', '').lower() == info_hash):
                    matched_task = d
                    break
        except Exception as e:
            print(f"Error adding URI to aria2: {e}")

    if matched_task:
        task_status = matched_task.get('status', '')
        error_msg = matched_task.get('errorMessage', '')
        
        # If task failed (e.g. disk or control file error), check if the file already exists on disk
        if task_status == 'error':
            err_file_match = re.search(r'File\s+(.*?)\s+exists, but a control file', error_msg)
            existing_fp = None
            if err_file_match:
                clean_path_str = os.path.normpath(err_file_match.group(1).strip().strip('"').strip("'"))
                candidate_fp = Path(clean_path_str)
                if candidate_fp.exists():
                    if candidate_fp.stat().st_size > 512 * 1024:
                        existing_fp = candidate_fp
                    else:
                        # Empty or corrupt stub -> delete it to unblock clean download
                        try:
                            candidate_fp.unlink(missing_ok=True)
                        except Exception:
                            pass
            
            if not existing_fp:
                for f in matched_task.get('files', []):
                    f_raw = f.get('path', '')
                    if f_raw:
                        fp = Path(os.path.normpath(f_raw))
                        if fp.exists() and fp.stat().st_size > 512 * 1024 and not fp.name.startswith('[METADATA]'):
                            existing_fp = fp
                            break

            if not existing_fp and target_name:
                existing_fp = find_cached_download_file(target_name, downloads_dir)

            if existing_fp:
                try:
                    aria2.server.aria2.removeDownloadResult(matched_task['gid'])
                except Exception:
                    pass
                encoded = urllib.parse.quote(existing_fp.name)
                return {
                    "status": "ready",
                    "progress": 100,
                    "bufferedBytes": existing_fp.stat().st_size,
                    "totalBytes": existing_fp.stat().st_size,
                    "speed": "Disk Cache",
                    "seeds": 100,
                    "fileName": existing_fp.name,
                    "streamUrl": f"{API_ORIGIN}/api/stream_file/{encoded}",
                    "downloadUrl": f"{API_ORIGIN}/api/stream_file/{encoded}?download=1"
                }

            # If it failed due to existing stub that was removed, purge the result and retry once
            try:
                aria2.server.aria2.removeDownloadResult(matched_task['gid'])
                # Verify what's on disk and resume, rather than overwriting it
                aria2.add_uri(magnet, str(downloads_dir), extra_options={"check-integrity": "true", "allow-overwrite": "false"})
                return {
                    "status": "buffering",
                    "progress": 2,
                    "speed": "Re-verifying...",
                    "seeds": 1,
                    "bufferedBytes": 0,
                    "totalBytes": 0,
                    "message": "Re-verifying download storage..."
                }
            except Exception:
                pass

            return {
                "status": "error",
                "message": f"Torrent engine error: {error_msg or 'Aria2 task failed'}",
                "errorCode": matched_task.get('errorCode', '')
            }

        completed = int(matched_task.get('completedLength', 0))
        total = int(matched_task.get('totalLength', 0))
        dl_speed = int(matched_task.get('downloadSpeed', 0))
        num_seeds = int(matched_task.get('numSeeders', 0))

        # Resolve candidate file inside multi-file torrent
        cand_name = None
        cand_path = None
        cand_len = total
        cand_completed = completed

        files = matched_task.get('files', [])
        if files:
            best_file = None
            if target_name:
                clean_target = re.sub(r'[^a-zA-Z0-9]', '', target_name).lower()
                for f in files:
                    fp = Path(f.get('path', ''))
                    if fp.name.startswith('[METADATA]'): continue
                    clean_fp = re.sub(r'[^a-zA-Z0-9]', '', fp.name).lower()
                    if clean_target in clean_fp or clean_fp in clean_target:
                        best_file = f
                        break
            if not best_file:
                # Pick largest video file (or first valid file)
                video_files = [f for f in files if any(f.get('path', '').lower().endswith(ext) for ext in ['.mkv', '.mp4', '.avi', '.webm'])]
                best_file = max(video_files, key=lambda x: int(x.get('length', 0))) if video_files else files[0]

            if best_file and best_file.get('path'):
                cand_path = Path(best_file['path'])
                if not cand_path.name.startswith('[METADATA]'):
                    cand_name = cand_path.name
                    cand_len = int(best_file.get('length', 0))
                    cand_completed = int(best_file.get('completedLength', 0))
                    
                    # Prioritize this single file in season packs. changeOption restarts
                    # the torrent, so only apply it when the selection actually differs.
                    others_selected = any(f is not best_file and f.get('selected') == 'true' for f in files)
                    if len(files) > 1 and matched_task.get('gid') and others_selected:
                        try:
                            aria2.change_option(matched_task['gid'], {'select-file': str(best_file.get('index', '1'))})
                        except Exception:
                            pass

        resolved_name = cand_name or target_name or "video.mkv"
        encoded = urllib.parse.quote(resolved_name)
        pct = round((cand_completed / max(1, cand_len)) * 100, 1) if cand_len > 0 else 0

        # Check if actual file already exists on disk without .aria2 sidecar
        actual_file_on_disk = None
        if cand_path and cand_path.exists() and cand_path.stat().st_size > 512 * 1024:
            if not Path(str(cand_path) + ".aria2").exists():
                actual_file_on_disk = cand_path

        if not actual_file_on_disk and target_name:
            clean_target_base = Path(target_name).name
            for root, dirs, f_list in os.walk(str(downloads_dir)):
                for f in f_list:
                    if (f == clean_target_base or (cand_name and f == cand_name)) and not f.endswith('.aria2'):
                        chk = Path(root) / f
                        if chk.stat().st_size > 512 * 1024 and not Path(str(chk) + ".aria2").exists():
                            actual_file_on_disk = chk
                            break
                if actual_file_on_disk: break

        is_ready = False
        if actual_file_on_disk:
            is_ready = True
        elif action == "download":
            is_ready = (task_status == 'complete') or (cand_len > 0 and cand_completed >= cand_len)
        elif task_status == 'complete':
            is_ready = True
        elif files and best_file and matched_task.get('bitfield'):
            # Ready once the start of the file is contiguous; the streamer waits
            # for later pieces itself, so playback never reads unfilled gaps.
            is_ready = _head_ready(matched_task, best_file)
        else:
            is_ready = cand_completed >= 8 * 1024 * 1024

        final_file_name = actual_file_on_disk.name if actual_file_on_disk else resolved_name
        encoded_final = urllib.parse.quote(final_file_name)

        if is_ready:
            return {
                "status": "ready",
                "progress": 100 if action == "download" else pct,
                "bufferedBytes": cand_len if actual_file_on_disk else cand_completed,
                "totalBytes": cand_len or total,
                "speed": format_bytes(dl_speed) + "/s" if dl_speed > 0 else "Ready",
                "seeds": num_seeds,
                "fileName": final_file_name,
                "streamUrl": f"{API_ORIGIN}/api/stream_file/{encoded_final}",
                "downloadUrl": f"{API_ORIGIN}/api/stream_file/{encoded_final}?download=1"
            }
        else:
            msg = f"Downloading {final_file_name}: {format_bytes(cand_completed)} / {format_bytes(cand_len or total)} ({pct}%) • {num_seeds} seeds" if action == "download" else f"Buffering stream: {format_bytes(cand_completed)} ({pct}%) • {num_seeds} seeds"
            return {
                "status": "buffering",
                "progress": pct,
                "bufferedBytes": cand_completed,
                "totalBytes": cand_len or total,
                "speed": format_bytes(dl_speed) + "/s" if dl_speed > 0 else "Connecting...",
                "seeds": num_seeds,
                "fileName": final_file_name,
                "message": msg
            }

    return {
        "status": "buffering",
        "progress": 0,
        "bufferedBytes": 0,
        "totalBytes": 0,
        "speed": "Connecting...",
        "seeds": 0,
        "message": "Contacting tracker swarm..."
    }

@app.get("/api/stream")
def stream_magnet(magnet: str, request: Request):
    downloads_dir = str(DOWNLOADS_DIR)
    os.makedirs(downloads_dir, exist_ok=True)
    try:
        target_name = None
        for d in aria2.all_tasks():
            if d.get('files') and len(d['files']) > 0 and d['files'][0].get('path'):
                fpath = d['files'][0]['path']
                if not fpath.startswith('[METADATA]'):
                    if d.get('infoHash') and d['infoHash'].lower() in magnet.lower():
                        target_name = os.path.basename(fpath)
                        break
        if not target_name:
            aria2.add_uri(magnet, downloads_dir)
            time.sleep(1)
            for d in aria2.snapshot(max_age=0)[0]:
                if d.get('infoHash') and d['infoHash'].lower() in magnet.lower():
                    if d.get('files') and len(d['files']) > 0 and d['files'][0].get('path'):
                        fpath = d['files'][0]['path']
                        if not fpath.startswith('[METADATA]'):
                            target_name = os.path.basename(fpath)
                            break
        
        if target_name and (Path(downloads_dir) / target_name).exists():
            return stream_file(target_name, request)
        
        return {"status": "buffering", "message": "Stream is buffering from torrent swarm. Download started.", "magnet": magnet}
    except Exception as e:
        return {"status": "error", "message": str(e)}


@app.get("/api/searchMovie")
def search_movie(imdb_id: str, type: str = None, background: bool = False):
    kind = type if type in ("movie", "series") else _imdb_kind(imdb_id)
    if background and kind == "series":
        # Home-page warm-up: a series costs one request per episode, which gets the
        # app rate-limited by Torrentio. Only serve what's cached; fetch on open.
        hit = _torrent_cache.get(f"series:{imdb_id}")
        return {"torrents": hit[1]["torrents"] if hit else [], "source": "skipped"}
    cache_id = f"{kind}_{imdb_id}"
    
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
            
    t_data = get_movie_torrents(imdb_id, kind)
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

@app.on_event("shutdown")
def _save_aria2_session():
    # Flush the resume list now rather than relying on the 30s interval
    try:
        if aria2_port_open():
            aria2.server.aria2.saveSession()
    except Exception:
        pass


@app.get("/api/health")
def health():
    # "service" lets the UI tell NightFlix apart from other apps on the same port
    return {"status": "ok", "mode": "torrent", "service": "nightflix", "port": API_PORT}

# ==============================================================================
# OmniSave / VideoDownloader Direct CDN MP4 Downloader
# ==============================================================================
_omnisave_cached_token = None
_omnisave_token_time = 0
_omni_cache = {}

def get_omnisave_token():
    global _omnisave_cached_token, _omnisave_token_time
    if _omnisave_cached_token and (time.time() - _omnisave_token_time < 3600):
        return _omnisave_cached_token

    headers = {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        'X-Source': 'downloader',
        'Origin': 'https://videodownloader.site',
        'Referer': 'https://videodownloader.site/'
    }
    req = urllib.request.Request('https://h5-api.aoneroom.com/wefeed-h5api-bff/country-code', headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            x_user_str = resp.headers.get('x-user')
            if x_user_str:
                x_user = json.loads(x_user_str)
                _omnisave_cached_token = x_user.get('token')
                _omnisave_token_time = time.time()
                return _omnisave_cached_token
    except Exception as e:
        print(f"OmniSave token acquisition error: {e}")

    return None

def fetch_omnisave_options(title: str, season: int = 1, episode: int = 1, year=None, kind=None,
                           subject=None, detail_path_in=None):
    token = get_omnisave_token()
    if not token:
        return None

    headers = {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        'X-Source': 'downloader',
        'Origin': 'https://videodownloader.site',
        'Referer': 'https://videodownloader.site/',
        'auth_token': token,
        'Cookie': f'token={token}',
        'Authorization': f'Bearer {token}'
    }

    clean_title = re.sub(r'\(?\b(19\d\d|20\d\d)\b\)?', '', title).strip()
    if not clean_title:
        clean_title = title

    def norm(s):
        # "One Piece [netflix] S1-S2" -> "one piece"
        s = re.sub(r'\[[^\]]*\]|\([^)]*\)|\bS\d+(-S?\d+)?\b|\bseason\s*\d+', ' ', s or '', flags=re.I)
        return re.sub(r'[^a-z0-9]+', ' ', s.lower()).strip()

    def get_json(path, data=None):
        req = urllib.request.Request(f'https://h5-api.aoneroom.com/wefeed-h5api-bff/{path}', headers={**headers, 'Content-Type': 'application/json'},
                                     data=json.dumps(data).encode('utf-8') if data is not None else None)
        with urllib.request.urlopen(req, timeout=20) as r:
            return json.loads(r.read().decode('utf-8')).get('data') or {}

    try:
        if subject and detail_path_in:
            # A specific audio version (dub) picked by the user
            best_item = {'subjectId': subject, 'detailPath': detail_path_in, 'title': title}
        else:
            items = get_json('subject/search', {'keyword': clean_title, 'page': 1, 'perPage': 10}).get('items', [])
            # 1 = movie, 2 = series; music videos and shorts share the search
            want_type = {'movie': 1, 'series': 2}.get(kind)
            target = norm(clean_title)

            def score(it):
                s = 0
                t = norm(it.get('title'))
                if t == target: s += 50
                elif t.startswith(target) or target.startswith(t): s += 25
                elif target in t: s += 10
                if want_type and it.get('subjectType') == want_type: s += 30
                elif it.get('subjectType') not in (1, 2): s -= 100
                if year and str(year)[:4] == str(it.get('releaseDate') or '')[:4]: s += 20
                return s
            items = [it for it in items if score(it) > 0]
            if not items:
                return None
            best_item = max(items, key=score)

        sub_id = best_item.get('subjectId')
        detail_path = best_item.get('detailPath', '')

        seasons_info, dubs = [], []
        if detail_path:
            try:
                d_res = get_json(f'detail?detailPath={urllib.parse.quote(detail_path)}')
                for s in (d_res.get('resource') or {}).get('seasons', []):
                    se_num = s.get('se', 1)
                    max_ep = s.get('maxEp', 1)
                    seasons_info.append({
                        'season': se_num,
                        'maxEpisode': max_ep,
                        'episodes': list(range(1, max_ep + 1))
                    })
                for d in (d_res.get('subject') or {}).get('dubs') or []:
                    name = d.get('lanName') or d.get('lanCode') or '?'
                    dubs.append({
                        'subjectId': d.get('subjectId'),
                        'detailPath': d.get('detailPath'),
                        'name': name,
                        'lang': d.get('lanCode'),
                        # type 1 = original audio + burned-in subtitles in that language
                        'kind': 'original' if d.get('original') else ('sub' if d.get('type') == 1 or name.lower().endswith(' sub') else 'dub'),
                        'active': d.get('subjectId') == sub_id,
                    })
            except Exception as ex:
                print(f"OmniSave detail error: {ex}")

        params = urllib.parse.urlencode({
            'id': sub_id,
            'se': season,
            'ep': episode,
            'detailPath': detail_path,
            'supportCodecs[h264]': 1
        })
        dl_res = get_json(f'subject/download?{params}')
        downloads = dl_res.get('downloads', [])
        captions = dl_res.get('captions', [])

        active = next((d for d in dubs if d['active']), None)
        lang_tag = '' if not active or active['kind'] == 'original' else '_' + re.sub(r'[^A-Za-z]+', '', re.sub(r'\s*\b(dub|sub)$', '', active['name'], flags=re.I)) + ('Dub' if active['kind'] == 'dub' else 'Sub')
        safe_title = re.sub(r'[^a-zA-Z0-9_\-\.]', '_', norm(best_item.get('title') or title) or 'video').strip('_')
        ep_tag = '' if kind == 'movie' or not seasons_info else f"_S{season:02d}E{episode:02d}"
        formatted_downloads, seen_urls = [], set()
        for d in sorted(downloads, key=lambda x: int(x.get('resolution') or 0), reverse=True):
            raw_url = d.get('url', '')
            # 480p and 720p are sometimes the same file; list it once
            if raw_url and raw_url.split('?')[0] in seen_urls:
                continue
            seen_urls.add(raw_url.split('?')[0])
            raw_size = int(d.get('size') or 0)
            size_mb = round(raw_size / (1024 * 1024), 2)
            size_str = f"{size_mb:.2f} MB" if size_mb < 1000 else f"{size_mb/1024:.2f} GB"
            res = d.get('resolution')
            filename = f"{safe_title}{ep_tag}{lang_tag}_{res}P.mp4"
            download_url = f"/api/omnisave/download?url={urllib.parse.quote(raw_url, safe='')}&filename={urllib.parse.quote(filename)}" if raw_url else ""
            formatted_downloads.append({
                'resolution': res,
                'label': f"{res}P",
                'format': d.get('format', 'MP4'),
                'size': size_str,
                'rawSize': raw_size,
                'url': download_url,
                'rawUrl': raw_url,
                'vipLocked': d.get('vipLocked', False),
                'filename': filename,
                'star': (res == 1080),
                # Site files are H.264 + AAC MP4: plays with sound everywhere
                'audioOk': True,
            })

        return {
            'status': 'success',
            'title': best_item.get('title'),
            'subjectId': sub_id,
            'detailPath': detail_path,
            'season': season,
            'episode': episode,
            'seasons': seasons_info,
            'dubs': dubs,
            'audio': active['name'] if active else 'Original Audio',
            'downloads': formatted_downloads,
            'captions': captions
        }
    except Exception as e:
        print(f"OmniSave search/download error: {e}")
        return None

def _require_local_saved_links_client(request: Request):
    # This store is device-local, not an authenticated cloud account store.
    # Refuse remote callers so a hosted backend cannot expose one shared JSON file
    # to every NightFlix user.
    client_host = request.client.host if request.client else ""
    if not is_local_client_host(client_host):
        raise HTTPException(status_code=403, detail="Saved links are available only on this device.")


@app.get("/api/saved-links")
def list_saved_links(request: Request):
    _require_local_saved_links_client(request)
    return {"status": "success", "links": SAVED_LINKS_STORE.list()}


@app.post("/api/saved-links")
async def create_saved_link(request: Request):
    _require_local_saved_links_client(request)
    try:
        payload = await request.json()
        link = SAVED_LINKS_STORE.create(payload)
        return JSONResponse({"status": "success", "link": link}, status_code=201)
    except FileExistsError as exc:
        raise HTTPException(status_code=409, detail=str(exc))
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    except RuntimeError as exc:
        raise HTTPException(status_code=500, detail="Saved links storage is unavailable.") from exc


@app.patch("/api/saved-links/{link_id}")
async def update_saved_link(link_id: str, request: Request):
    _require_local_saved_links_client(request)
    try:
        payload = await request.json()
        link = SAVED_LINKS_STORE.update(link_id, payload)
        return {"status": "success", "link": link}
    except KeyError:
        raise HTTPException(status_code=404, detail="Saved link not found.")
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    except RuntimeError as exc:
        raise HTTPException(status_code=500, detail="Saved links storage is unavailable.") from exc


@app.delete("/api/saved-links/{link_id}")
def delete_saved_link(link_id: str, request: Request):
    _require_local_saved_links_client(request)
    try:
        SAVED_LINKS_STORE.delete(link_id)
        return {"status": "success", "deleted": True}
    except KeyError:
        raise HTTPException(status_code=404, detail="Saved link not found.")
    except RuntimeError as exc:
        raise HTTPException(status_code=500, detail="Saved links storage is unavailable.") from exc


@app.get("/api/omnisave/options")
def omnisave_options_endpoint(title: str, season: int = 1, episode: int = 1, year: str = None,
                              kind: str = None, subject: str = None, detailPath: str = None):
    global _omnisave_cached_token
    key = f"omni:{title}:{season}:{episode}:{year}:{kind}:{subject}"
    hit = _omni_cache.get(key)
    # CDN links are signed and expire; reuse them for 10 minutes only
    if hit and time.time() - hit[0] < 600:
        return hit[1]
    data = None
    for attempt in range(2):
        data = fetch_omnisave_options(title, season, episode, year=year, kind=kind,
                                      subject=subject, detail_path_in=detailPath)
        if data:
            break
        _omnisave_cached_token = None  # an expired guest token is the usual cause; retry with a fresh one
    if data:
        if len(_omni_cache) > 300:
            _omni_cache.clear()
        _omni_cache[key] = (time.time(), data)
        return data
    return {"status": "not_found", "downloads": [], "captions": [], "seasons": [], "dubs": []}

@app.get("/api/omnisave/download")
# Sync on purpose: urlopen blocks, so FastAPI runs this on a worker thread
def omnisave_download_endpoint(url: str, filename: str = "video.mp4", request: Request = None):
    if not url:
        raise HTTPException(status_code=400, detail="Missing cdn url")

    headers = {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        'Referer': 'https://videodownloader.site/'
    }

    range_header = request.headers.get("range") if request else None
    if range_header:
        headers["Range"] = range_header

    req = urllib.request.Request(url, headers=headers)
    try:
        remote_resp = urllib.request.urlopen(req, timeout=20)
    except urllib.error.HTTPError as e:
        raise HTTPException(status_code=e.code, detail=f"CDN error: {e.reason}")
    except Exception as e:
        raise HTTPException(status_code=502, detail=f"CDN connection failed: {str(e)}")

    def iterfile():
        try:
            while chunk := remote_resp.read(1024 * 1024):
                yield chunk
        finally:
            remote_resp.close()

    status_code = remote_resp.status
    response_headers = {
        "Content-Type": remote_resp.headers.get("Content-Type", "video/mp4"),
        "Content-Disposition": f'attachment; filename="{filename}"',
        "Accept-Ranges": "bytes",
    }
    if "Content-Length" in remote_resp.headers:
        response_headers["Content-Length"] = remote_resp.headers["Content-Length"]
    if "Content-Range" in remote_resp.headers:
        response_headers["Content-Range"] = remote_resp.headers["Content-Range"]

    return StreamingResponse(
        iterfile(),
        status_code=status_code,
        headers=response_headers
    )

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
    # Local only: the API can start downloads and open files, so it must not be
    # reachable from other devices on the network
    def _port_free(p):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            try:
                s.bind(("127.0.0.1", p))
                return True
            except OSError:
                return False
    # Another app may hold 8000; the UI probes 8000-8009 for us (8002 = stream engine)
    wanted = int(os.environ.get("NIGHTFLIX_PORT", "0")) or next(
        (p for p in (8000, 8001, 8003, 8004, 8005, 8006, 8007, 8008, 8009) if _port_free(p)), 8000)
    API_PORT, API_ORIGIN = wanted, f"http://127.0.0.1:{wanted}"
    if wanted != 8000:
        print(f"Port 8000 is busy; NightFlix backend is using port {wanted}")
    uvicorn.run(app, host="127.0.0.1", port=wanted)
, '', query_title, flags=re.I).strip()
        key = "anime:" + re.sub(r'\\s+', ' ', query.strip().lower())
        result = _cached_torrents(key, lambda: _fetch_anime_torrents(query))
        torrents = result.get("torrents", []) if isinstance(result, dict) else []
    elif is_episode and re.fullmatch(r"tt\\d+", imdb_id or ""):
        result = episode_sources(imdb_id, int(season or 1), int(episode))
        torrents = result.get("torrents", [])
    elif re.fullmatch(r"tt\\d+", imdb_id or ""):
        result = search_movie(imdb_id, type if type in ("movie", "series") else None, False)
        torrents = result.get("torrents", []) if isinstance(result, dict) else []
    else:
        torrents = []

    preferred = preferredAudio or ("Sub" if is_anime else "Original")
    candidates = []
    for item in torrents:
        name = str(item.get("name") or item.get("title") or "Video")
        magnet = str(item.get("magnet") or item.get("url") or "")
        if not magnet.startswith("magnet:"):
            continue
        quality_raw = str(item.get("quality") or name).lower()
        quality = "Other"
        for token, label in (("2160p", "2160p"), ("4k", "2160p"), ("1080p", "1080p"),
                             ("720p", "720p"), ("480p", "480p"), ("420p", "420p"),
                             ("360p", "360p"), ("320p", "320p")):
            if token in quality_raw or token in name.lower():
                quality = label
                break
        size = item.get("size") or "Unknown"
        size_bytes = int(_size_bytes(size) or 0)
        try:
            seeds = int(item.get("seeds") or item.get("seeders") or 0)
        except (TypeError, ValueError):
            seeds = 0
        audio = str(item.get("audio") or item.get("audioBucket") or "Original")
        low_audio = audio.lower()
        audio_bucket = ("Dual" if "dual" in low_audio else "Dub" if "dub" in low_audio
                        else "Sub" if "sub" in low_audio else "Original")
        score = {"480p": 460, "420p": 460, "720p": 440, "360p": 400,
                 "320p": 400, "1080p": 300, "2160p": 80}.get(quality, -100)
        gb = size_bytes / (1024 ** 3) if size_bytes else 0
        if size_bytes:
            if is_episode:
                score += 200 if .05 <= gb <= .35 else 120 if gb <= .65 else -20 if gb <= 1.2 else -200 if gb <= 2 else -480 - (gb - 2) * 60
            else:
                score += 200 if .15 <= gb <= .9 else 110 if gb <= 1.6 else -40 if gb <= 2.8 else -180 if gb <= 4 else -460 - (gb - 4) * 40
        else:
            score -= 40
        score += min(seeds, 150) * 1.4 + (100 if seeds >= 10 else 0) + (60 if seeds >= 30 else 0)
        if item.get("audioOk") is not False:
            score += 55
        if preferred in ("Sub", "Dub", "Original") and audio_bucket in (preferred, "Dual"):
            score += 45
        if re.search(r"^(readme|sample|trailer|teaser|password|pass|info|install|setup|bonus|extras?)\\b", name, re.I):
            score -= 2000
        if re.search(r"\\b(multi[\\s._-]?audio|multi)\\b", name, re.I):
            score -= 260
        if preferred == "Original" and re.search(r"\\b(french|arabic|hindi|tamil|telugu|russian|spanish|german|italian|portuguese|urdu|turkish|persian|tagalog|vietnamese|thai|polish|korean|chinese|japanese)\\b.*\\b(dub|dubbed|sub|subbed)\\b", name, re.I):
            score -= 1500
        if re.search(r"\\b(cam|camrip|hdcam|ts|hdts|telesync|tc|telecine|screener|scr|workprint)\\b", name, re.I):
            score -= 800
        if re.search(r"\\b(av1)\\b", name, re.I):
            score -= 220
        elif re.search(r"\\b(hevc|x265|h\\.?265)\\b", name, re.I):
            score -= 50
        if re.search(r"\\b(x264|h\\.?264|avc)\\b", name, re.I):
            score += 60
        candidates.append({
            "id": f"{_magnet_hash(magnet) or magnet}:{item.get('fileIdx')}",
            "title": name, "name": name, "url": magnet, "magnet": magnet,
            "sourceKind": "torrent", "quality": quality, "sizeBytes": size_bytes,
            "size": str(size), "seeds": seeds, "audioBucket": audio_bucket,
            "audio": audio, "audioOk": item.get("audioOk", True),
            "fileIdx": item.get("fileIdx"), "score": score, "captions": []
        })
    candidates.sort(key=lambda candidate: candidate["score"], reverse=True)
    return {"status": "ok" if candidates else "not_found", "candidates": candidates[:40], "captions": []}


def _fetch_movie_torrents(imdb_id: str):
    """Fetch torrents for an IMDB ID using Torrentio and YTS"""
    torrents = []
    # 1. Try Torrentio (No Cloudflare blocking usually)
    try:
        data = _torrentio_json(f"stream/movie/{imdb_id}.json", timeout=5)
        torrents = [p for p in (_parse_torrentio_stream(s) for s in data.get("streams", [])) if p]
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
                    m_name = f"{movie.get('title', 'Movie')} ({movie.get('year', '')}) [{t.get('quality', '')}]"
                    torrents.append({
                        "name": m_name,
                        "title": m_name,
                        "quality": t.get("quality"),
                        "size": t.get("size"),
                        "seeds": t.get("seeds"),
                        "peers": t.get("peers"),
                        "url": t.get("url"),
                        "magnet": magnet
                    })
        except Exception as e:
            print(f"YTS error: {e}")

    # 3. Try Integrated Dart Movie Download Engine as fallback
    if not torrents:
        try:
            res = get_senpwai_direct_links(imdb_id)
            if res and res.get("torrents"):
                torrents.extend(res["torrents"])
        except Exception as e:
            print(f"Engine movie fallback error: {e}")

    return {"torrents": _rank_sources(torrents)}

@app.get("/api/torrents/anime")
def get_anime_torrents(query: str):
    key = "anime:" + re.sub(r'\s+', ' ', query.strip().lower())
    return _cached_torrents(key, lambda: _fetch_anime_torrents(query))


ENGINE_TIME_BUDGET = 6.0


def _fetch_anime_torrents(query: str):
    """Fetch complete anime releases (MKV & MP4, multi-quality) from Nyaa, Torrentio, and Engine"""
    import xml.etree.ElementTree as ET

    torrents = []
    seen_hashes = set()

    # The Dart engine is slow; start it first, fetch Nyaa meanwhile, and only wait
    # out the remaining budget. A late engine result is cached for the next search.
    started = time.time()
    engine_future = _bg_pool.submit(get_senpwai_direct_links, query)
    nyaa_items = _fetch_nyaa_rss(query, ET)

    # 1. Fetch from Integrated Dart Anime Engine (Nyaa, Archive, OmniSave)
    try:
        senpwai_res = engine_future.result(timeout=max(0.1, ENGINE_TIME_BUDGET - (time.time() - started)))
        if senpwai_res and "torrents" in senpwai_res:
            for t in senpwai_res["torrents"]:
                key = t.get("infoHash") or t.get("magnet") or t.get("title")
                if key and key not in seen_hashes:
                    seen_hashes.add(key)
                    torrents.append(t)
    except FutureTimeout:
        print(f"Engine search for '{query}' exceeded {ENGINE_TIME_BUDGET}s budget; using Nyaa results")
    except Exception as e:
        print(f"Senpwai/Engine failed: {e}")

    # 2. Full Nyaa.si RSS feed with namespaces (all 75 items)
    try:
        if nyaa_items is not None:
            root = nyaa_items
            ns = {'nyaa': 'https://nyaa.si/xmlns/nyaa'}
            for item in root.findall('./channel/item'):
                title_elem = item.find('title')
                title = title_elem.text if title_elem is not None else 'Unknown'
                link_elem = item.find('link')
                link = link_elem.text if link_elem is not None else ''
                
                info_hash_elem = item.find('nyaa:infoHash', ns)
                info_hash = info_hash_elem.text.strip() if info_hash_elem is not None and info_hash_elem.text else ''
                
                seeders_elem = item.find('nyaa:seeders', ns)
                seeders = int(seeders_elem.text.strip()) if seeders_elem is not None and seeders_elem.text and seeders_elem.text.isdigit() else 0
                
                size_elem = item.find('nyaa:size', ns)
                size = size_elem.text.strip() if size_elem is not None and size_elem.text else 'Unknown'

                # Build full DHT magnet URI with tracker swarm
                if info_hash:
                    trackers_qs = "&".join([f"tr={urllib.parse.quote(tr)}" for tr in PUBLIC_TRACKERS])
                    magnet = f"magnet:?xt=urn:btih:{info_hash}&dn={urllib.parse.quote(title)}&{trackers_qs}"
                else:
                    magnet = link

                if info_hash and info_hash in seen_hashes:
                    continue
                if info_hash:
                    seen_hashes.add(info_hash)

                # Quality extraction (supports 4K, 1080p, 720p, 480p SD)
                t_lower = title.lower()
                quality = "HD"
                if "2160p" in t_lower or "4k" in t_lower:
                    quality = "4K"
                elif "1080p" in t_lower:
                    quality = "1080p"
                elif "720p" in t_lower:
                    quality = "720p"
                elif "480p" in t_lower or "420p" in t_lower or "576p" in t_lower or "360p" in t_lower:
                    quality = "480p"

                # Season / Episode parsing
                season = None
                episode = None
                se_match = re.search(r'S(\d+)E(\d+)', title, re.I) or re.search(r'(\d+)x(\d+)', title)
                if se_match:
                    season = int(se_match.group(1))
                    episode = int(se_match.group(2))
                else:
                    ep_match = re.search(r'(?:Episode|\bEP?\b| -)\s*(\d{1,3})\b', title, re.I)
                    if ep_match:
                        episode = int(ep_match.group(1))
                        season = 1

                torrents.append({
                    "name": title,
                    "title": title,
                    "quality": quality,
                    "size": size,
                    "seeds": seeders,
                    "peers": "?",
                    "url": magnet,
                    "magnet": magnet,
                    "infoHash": info_hash,
                    "season": season,
                    "episode": episode,
                    "source": "NyaaSi"
                })
    except Exception as e:
        print(f"Nyaa error: {e}")
        
    # 3. Cinemeta / Kitsu cross-search for IMDB series anime torrents
    if len(torrents) < 20:
        try:
            kitsu_url = f"https://v3-cinemeta.strem.io/catalog/series/top/search={urllib.parse.quote(query)}.json"
            k_req = urllib.request.Request(kitsu_url, headers={'User-Agent': 'Mozilla/5.0'})
            with urllib.request.urlopen(k_req, timeout=5, context=sslctx()) as k_resp:
                k_data = json.loads(k_resp.read().decode())
            ids = [m['id'] for m in k_data.get('metas', [])[:3] if m.get('id', '').startswith('tt')]
            # Look up all matches concurrently instead of one after another
            for sub in _bg_pool.map(lambda i: get_movie_torrents(i).get('torrents', []), ids):
                for st in sub:
                    st_key = st.get('infoHash') or st.get('magnet') or st.get('name')
                    if st_key and st_key not in seen_hashes:
                        seen_hashes.add(st_key)
                        torrents.append(st)
        except Exception as e:
            print(f"Cinemeta anime search error: {e}")

    return {"torrents": torrents}


def _fetch_nyaa_rss(query, ET):
    url = f"https://nyaa.si/?page=rss&q={urllib.parse.quote(query)}&c=1_2&f=0"
    try:
        req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'})
        with urllib.request.urlopen(req, timeout=10, context=sslctx()) as resp:
            return ET.fromstring(resp.read())
    except Exception as e:
        print(f"Nyaa error: {e}")
        return None

def format_bytes(b):
    if b < 1024: return f"{b} B"
    elif b < 1024 * 1024: return f"{b / 1024:.1f} KB"
    elif b < 1024 * 1024 * 1024: return f"{b / (1024 * 1024):.1f} MB"
    else: return f"{b / (1024 * 1024 * 1024):.2f} GB"

def format_eta_sec(seconds):
    if seconds <= 0 or seconds > 86400 * 7: return "?"
    m, s = divmod(int(seconds), 60)
    h, m = divmod(m, 60)
    if h > 0: return f"{h}h {m}m"
    if m > 0: return f"{m}m {s}s"
    return f"{s}s"

def range_streamer(file_path: str, start: int, end: int, chunk_size: int = 1024 * 1024):
    with open(file_path, "rb") as f:
        f.seek(start)
        remaining = end - start + 1
        retries = 0
        while remaining > 0:
            to_read = min(chunk_size, remaining)
            data = f.read(to_read)
            if not data:
                time.sleep(0.4)
                retries += 1
                if retries > 15:
                    break
                continue
            retries = 0
            remaining -= len(data)
            yield data

VIDEO_EXTS = {".mkv", ".mp4", ".webm", ".avi", ".ts", ".m4v", ".mov"}
API_PORT = int(os.environ.get("NIGHTFLIX_PORT", "8000"))
API_ORIGIN = f"http://127.0.0.1:{API_PORT}"


def _stream_url(name):
    return f"{API_ORIGIN}/api/stream_file/{urllib.parse.quote(name)}"


_DOWNLOADS_ABS = os.path.normcase(os.path.abspath(DOWNLOADS_DIR))


def _file_id(path: Path):
    # Stable across restarts (built-in hash() is randomised per process). Uses
    # abspath, not resolve(): resolve() is ~1ms per call under OneDrive folders.
    rel = os.path.relpath(os.path.normcase(os.path.abspath(path)), _DOWNLOADS_ABS)
    return f"file_{zlib.crc32(rel.encode('utf-8')):08x}"


# Files downloaded before the folder became configurable stay visible and playable
LEGACY_DOWNLOADS_DIR = BASE_DIR / "downloads"


def _library_roots():
    roots = [DOWNLOADS_DIR]
    if LEGACY_DOWNLOADS_DIR.exists() and os.path.normcase(str(LEGACY_DOWNLOADS_DIR)) != _DOWNLOADS_ABS:
        roots.append(LEGACY_DOWNLOADS_DIR)
    return roots


def _within_downloads(path: Path):
    # resolve() here (follows symlinks / '..') since this guards file access
    try:
        target = path.resolve()
    except OSError:
        return False
    for root in _library_roots():
        try:
            target.relative_to(root.resolve())
            return True
        except (ValueError, OSError):
            continue
    return False


async def _request_params(request: Request, **params):
    """Merge query params with an optional JSON body (query wins)."""
    if request is not None and request.method == "POST":
        try:
            body = await request.json()
            if isinstance(body, dict):
                for k, v in body.items():
                    if params.get(k) is None:
                        params[k] = v
        except Exception:
            pass
    return params


def _task_name(d):
    bt_name = d.get('bittorrent', {}).get('info', {}).get('name')
    if bt_name:
        return bt_name
    files = d.get('files') or []
    if files and files[0].get('path'):
        return os.path.basename(files[0]['path'])
    return ""


def _task_main_file(d):
    """Largest selected video file of a task (the one we stream)."""
    files = [f for f in (d.get('files') or []) if f.get('path') and f.get('selected', 'true') == 'true']
    videos = [f for f in files if Path(f['path']).suffix.lower() in VIDEO_EXTS]
    pool = videos or files
    return max(pool, key=lambda f: int(f.get('length', 0))) if pool else None


_library_cache = {"time": 0.0, "items": []}
_library_lock = threading.Lock()


def _scan_library(max_age=3.0):
    """Video files on disk (recursive), cached briefly; a disk walk on every 1s poll adds up."""
    with _library_lock:
        if time.time() - _library_cache["time"] < max_age:
            return _library_cache["items"]
        items = []
        for lib_root in _library_roots():
            if not lib_root.exists():
                continue
            for root, dirs, files in os.walk(lib_root):
                dirs[:] = [x for x in dirs if not x.startswith('.')]
                for f in files:
                    p = Path(root) / f
                    # .nfaudio. = audio fix in progress (replaces the original when done)
                    if p.suffix.lower() not in VIDEO_EXTS or f.startswith('[METADATA]') or '.nfaudio.' in f:
                        continue
                    try:
                        st = p.stat()
                    except OSError:
                        continue
                    if st.st_size < 10 * 1024 * 1024:
                        continue
                    items.append({
                        "path": p,
                        "size": st.st_size,
                        "mtime": st.st_mtime,
                        "partial": Path(str(p) + ".aria2").exists(),
                    })
        _library_cache["items"] = items
        _library_cache["time"] = time.time()
        return items


def _invalidate_library():
    _library_cache["time"] = 0.0


def _set_download_dir(path: Path):
    global DOWNLOADS_DIR, _DOWNLOADS_ABS
    os.makedirs(path, exist_ok=True)
    DOWNLOADS_DIR = path
    _DOWNLOADS_ABS = os.path.normcase(os.path.abspath(path))
    _invalidate_library()
    with _path_cache_lock:
        _path_cache.clear()


def _apply_aria2_settings():
    if not aria2_port_open():
        return  # picked up from the command line when aria2 next starts
    try:
        aria2.server.aria2.changeGlobalOption({
            "dir": str(DOWNLOADS_DIR),
            "max-concurrent-downloads": str(int(SETTINGS["maxConcurrent"])),
            "max-overall-download-limit": f"{int(SETTINGS['speedLimitKBps'])}K",
        })
    except Exception as e:
        print(f"aria2 settings update failed: {e}")


def _settings_view():
    return {**SETTINGS, "defaultDir": str(DEFAULT_DOWNLOAD_DIR)}


@app.get("/api/settings")
def get_settings():
    return _settings_view()


@app.post("/api/settings")
async def update_settings(request: Request):
    p = await _request_params(request)
    with _settings_lock:
        if p.get("downloadDir"):
            new_dir = Path(str(p["downloadDir"])).expanduser()
            if not new_dir.is_absolute():
                return {"status": "error", "message": "Choose a full folder path"}
            try:
                _set_download_dir(new_dir)
            except OSError as e:
                return {"status": "error", "message": f"Can't use that folder: {e}"}
            SETTINGS["downloadDir"] = str(new_dir)
        if p.get("maxConcurrent") is not None:
            SETTINGS["maxConcurrent"] = max(1, min(10, int(p["maxConcurrent"])))
        if p.get("speedLimitKBps") is not None:
            SETTINGS["speedLimitKBps"] = max(0, int(p["speedLimitKBps"]))
        tmp = SETTINGS_FILE.with_suffix(".tmp")
        tmp.write_text(json.dumps(SETTINGS, indent=2), encoding="utf-8")
        os.replace(tmp, SETTINGS_FILE)
    await run_in_threadpool(_apply_aria2_settings)
    return {"status": "success", **_settings_view()}


@app.post("/api/settings/choose_folder")
def choose_download_folder():
    """Native Windows folder picker (the browser can't pick folders)."""
    try:
        import tkinter
        from tkinter import filedialog
        root = tkinter.Tk()
        root.withdraw()
        root.attributes("-topmost", True)
        chosen = filedialog.askdirectory(parent=root, initialdir=str(DOWNLOADS_DIR),
                                         title="Choose where NightFlix saves downloads", mustexist=False)
        root.destroy()
    except Exception as e:
        return {"status": "error", "message": f"Folder picker unavailable: {e}"}
    if not chosen:
        return {"status": "cancelled"}
    return {"status": "success", "path": str(Path(chosen))}


@app.post("/api/downloads/retry")
async def retry_download(gid: str = None, request: Request = None):
    """Re-queue a failed download with its original source and options."""
    p = await _request_params(request, gid=gid)

    def _retry(gid):
        st = aria2.server.aria2.tellStatus(gid, ["gid", "status", "infoHash", "files", "dir"])
        opts = aria2.server.aria2.getOption(gid)
        keep = {k: opts[k] for k in ("out", "select-file") if opts.get(k)}
        if opts.get("header"):
            keep["header"] = [h for h in str(opts["header"]).split("\n") if h.strip()]
        if st.get("infoHash"):
            trackers = "&".join(f"tr={urllib.parse.quote(t)}" for t in PUBLIC_TRACKERS)
            uri = f"magnet:?xt=urn:btih:{st['infoHash']}&{trackers}"
        else:
            uris = [u.get("uri") for f in st.get("files") or [] for u in f.get("uris") or [] if u.get("uri")]
            if not uris:
                return {"status": "error", "message": "Original link not available; add it again"}
            uri = uris[0]
        aria2.remove(gid)
        return {"status": "success", "gid": aria2.add_uri(uri, st.get("dir") or str(DOWNLOADS_DIR), keep)}

    if not p.get("gid"):
        return {"status": "error", "message": "Missing gid"}
    try:
        return await run_in_threadpool(_retry, p["gid"])
    except Exception as e:
        return {"status": "error", "message": str(e)}


_UNSAFE_NAME = re.compile(r'[\\/:*?"<>|\x00-\x1f]+')
CDN_HEADERS = [
    "User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
    "Referer: https://videodownloader.site/",
]


def _add_http_download(url: str, name: str = None):
    """Direct (non-torrent) file: queue it in aria2 like a torrent, so it lands in
    the download folder, shows on the Downloads page and uses 16 connections,
    instead of going through the browser's downloader."""
    headers = []
    parsed = urllib.parse.urlparse(url)
    # Our own CDN proxy link: download the real CDN URL directly with its headers
    if parsed.path == "/api/omnisave/download":
        q = urllib.parse.parse_qs(parsed.query)
        url = (q.get("url") or [""])[0]
        name = name or (q.get("filename") or [None])[0]
        headers = CDN_HEADERS
        parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        return {"status": "error", "message": "Unsupported download link"}
    if parsed.hostname in ("localhost", "127.0.0.1", "::1") or parsed.hostname.startswith("192.168."):
        return {"status": "error", "message": "Refusing to download from a local address"}

    out = _UNSAFE_NAME.sub(" ", name or os.path.basename(urllib.parse.unquote(parsed.path)) or "video.mp4").strip(" .")
    if not Path(out).suffix:
        out += ".mp4"
    for d in aria2.all_tasks(max_age=0):
        if d.get('status') in ('active', 'waiting', 'paused') and \
                any(Path(f.get('path') or '').name == out for f in d.get('files') or []):
            return {"status": "success", "gid": d.get('gid'), "existing": True}
    if (DOWNLOADS_DIR / out).exists() and not Path(str(DOWNLOADS_DIR / out) + ".aria2").exists():
        return {"status": "success", "existing": True, "message": "Already downloaded"}
    opts = {"out": out, "max-connection-per-server": "16", "split": "16", "min-split-size": "4M"}
    if headers:
        opts["header"] = headers
    return {"status": "success", "gid": aria2.add_uri(url, str(DOWNLOADS_DIR), opts)}


# POST only: a GET here let any web page queue downloads through an <img> tag
@app.post("/api/download")
async def download_torrent(magnet: str = None, request: Request = None):
    p = await _request_params(request, magnet=magnet)
    target_magnet = p.get("magnet")
    if not target_magnet and p.get("url"):
        try:
            return await run_in_threadpool(_add_http_download, str(p["url"]), p.get("name"))
        except Exception as e:
            return {"status": "error", "message": str(e)}
    if not target_magnet:
        return {"status": "error", "message": "Missing magnet or url"}

    try:
        file_no = int(p.get("fileIdx")) + 1 if p.get("fileIdx") not in (None, "") else None  # aria2 is 1-based
    except (TypeError, ValueError):
        file_no = None

    def _add():
        os.makedirs(DOWNLOADS_DIR, exist_ok=True)
        # Don't add the same torrent twice
        ih = re.search(r'btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})', target_magnet)
        if ih:
            h = ih.group(1).lower()
            for d in aria2.all_tasks(max_age=0):
                if d.get('infoHash', '').lower() == h and d.get('status') in ('active', 'waiting', 'paused'):
                    # Another episode from a season pack that's already queued: add it to the selection
                    files = d.get('files', [])
                    if file_no and len(files) > 1:
                        chosen = {int(f['index']) for f in files if f.get('selected') == 'true'}
                        if file_no not in chosen:
                            chosen.add(file_no)
                            aria2.change_option(d['gid'], {'select-file': ",".join(map(str, sorted(chosen)))})
                            return {"status": "success", "gid": d.get('gid')}
                    return {"status": "success", "gid": d.get('gid'), "existing": True}
        extra = {"select-file": str(file_no)} if file_no else None
        return {"status": "success", "gid": aria2.add_uri(target_magnet, str(DOWNLOADS_DIR), extra)}

    try:
        return await run_in_threadpool(_add)
    except Exception as e:
        return {"status": "error", "message": str(e)}


@app.get("/api/downloads")
def get_downloads():
    try:
        active, waiting, stopped = aria2.snapshot()
        all_downloads = []
        claimed_paths = set()  # files owned by a live aria2 task
        seen_gids = set()

        # 1. Live aria2 tasks
        for d in active + waiting + stopped:
            gid = d.get("gid")
            if not gid or gid in seen_gids:
                continue
            seen_gids.add(gid)
            status = d.get("status", "active")

            # Magnet metadata tasks that already spawned the real download
            if d.get('followedBy') or status == "removed":
                continue

            for f in d.get('files') or []:
                if f.get('path'):
                    claimed_paths.add(os.path.normcase(os.path.normpath(f['path'])))

            name = _task_name(d)
            is_meta = not name or name.startswith('[METADATA]')
            main = _task_main_file(d)
            total = int(d.get('totalLength', 0) or 0)
            completed = int(d.get('completedLength', 0) or 0)
            speed = int(d.get('downloadSpeed', 0) or 0)

            if is_meta:
                if status in ("complete", "error"):
                    continue
                ih = d.get('infoHash', '')
                name = f"Fetching torrent info [{ih[:8]}]" if ih else "Connecting to swarm..."

            if status == "complete" and total < 1_000_000:
                continue

            ui_status = {
                "active": "connecting" if (is_meta or (total == 0 and speed == 0)) else "downloading",
                "waiting": "queued",
                "paused": "paused",
                "error": "error",
                "complete": "complete",
            }.get(status, status)
            if status == "active" and total > 0 and completed >= total:
                ui_status = "complete"

            pct = round(completed / total * 100, 1) if total > 0 else 0.0
            eta = int((total - completed) / speed) if speed > 0 and total > completed else None
            stream_name = os.path.basename(main['path']) if main else name
            file_path = main['path'] if main else ""

            all_downloads.append({
                "id": gid,
                "gid": gid,
                "kind": "torrent",
                "name": name,
                "status": ui_status,
                "pct": pct,
                "totalBytes": total,
                "completedBytes": completed,
                "downloadSpeed": speed,
                "uploadSpeed": int(d.get('uploadSpeed', 0) or 0),
                "etaSeconds": eta,
                "seeds": int(d.get('numSeeders', 0) or 0),
                "connections": int(d.get('connections', 0) or 0),
                "fileCount": len(d.get('files') or []),
                "error": d.get('errorMessage') if status == "error" else None,
                "file_path": file_path,
                "audioFix": audio_fix_status(file_path) if ui_status == "complete" else None,
                "stream_url": _stream_url(stream_name) if not is_meta and completed > 5 * 1024 * 1024 else "",
                "progress": {
                    "pct": pct,
                    "comp": format_bytes(completed),
                    "total": format_bytes(total),
                    "speed": format_bytes(speed) + "/s",
                    "eta": format_eta_sec(eta) if eta else ("Done" if ui_status == "complete" else "?"),
                },
            })

        # 2. Finished files in the library that no live task owns
        for item in _scan_library():
            p = item["path"]
            if os.path.normcase(os.path.normpath(str(p))) in claimed_paths:
                continue
            size = item["size"]
            folder = p.parent.name if p.parent not in _library_roots() else None
            all_downloads.append({
                "id": _file_id(p),
                "gid": _file_id(p),
                "kind": "file",
                "name": p.name,
                "folder": folder,
                # A leftover .aria2 control file means the transfer never finished
                "status": "incomplete" if item["partial"] else "complete",
                "pct": 100.0 if not item["partial"] else 0.0,
                "totalBytes": size,
                "completedBytes": size,
                "downloadSpeed": 0,
                "uploadSpeed": 0,
                "etaSeconds": None,
                "seeds": 0,
                "connections": 0,
                "fileCount": 1,
                "error": None,
                "addedAt": item["mtime"],
                "file_path": str(p),
                "audioFix": None if item["partial"] else audio_fix_status(str(p)),
                "stream_url": _stream_url(p.name),
                "progress": {
                    "pct": 100.0,
                    "comp": format_bytes(size),
                    "total": format_bytes(size),
                    "speed": "0 B/s",
                    "eta": "Done",
                },
            })

        for i, d in enumerate(all_downloads):
            d["index"] = i

        total_speed = sum(d["downloadSpeed"] for d in all_downloads)
        return {
            "downloads": all_downloads,
            "stats": {
                "downloadSpeed": total_speed,
                "active": sum(1 for d in all_downloads if d["status"] in ("downloading", "connecting")),
                "engineOnline": aria2.available(),
                "downloadDir": str(DOWNLOADS_DIR),
            },
        }
    except Exception as e:
        return {"error": str(e), "downloads": []}


def _delete_path(p: Path):
    if not _within_downloads(p) or p.resolve() == DOWNLOADS_DIR.resolve():
        return
    try:
        if p.is_dir():
            shutil.rmtree(p, ignore_errors=True)
        elif p.exists():
            p.unlink()
    except Exception as e:
        print(f"File delete error: {e}")
    sidecar = Path(str(p) + ".aria2")
    if sidecar.exists():
        try:
            sidecar.unlink()
        except Exception:
            pass


def _delete_task_files(d):
    """Delete a torrent's files; for multi-file torrents remove its whole folder."""
    name = d.get('bittorrent', {}).get('info', {}).get('name')
    task_dir = Path(d.get('dir') or DOWNLOADS_DIR)
    if name and len(d.get('files') or []) > 1:
        _delete_path(task_dir / name)
        _delete_path(Path(str(task_dir / name) + ".aria2"))
        return
    for f in d.get('files') or []:
        if f.get('path') and not f['path'].startswith('[METADATA]'):
            _delete_path(Path(f['path']))


def _cancel(gid=None, name=None, index=None, delete_files=True):
    if gid is None and index is not None:
        listing = get_downloads().get("downloads", [])
        if 0 <= int(index) < len(listing):
            gid = listing[int(index)]["gid"]

    # Library file
    if gid and gid.startswith("file_"):
        for item in _scan_library(max_age=0):
            if _file_id(item["path"]) == gid:
                _delete_path(item["path"])
                parent = item["path"].parent
                # Tidy up an emptied torrent folder
                if parent != DOWNLOADS_DIR and _within_downloads(parent):
                    try:
                        if not any(parent.iterdir()):
                            parent.rmdir()
                    except Exception:
                        pass
        _invalidate_library()
        return {"status": "success", "message": "Deleted"}

    tasks = aria2.all_tasks(max_age=0)
    targets = []
    if gid:
        targets = [d for d in tasks if d.get('gid') == gid or d.get('following') == gid
                   or gid in (d.get('followedBy') or [])]
    elif name:
        unquoted = urllib.parse.unquote(name)
        targets = [d for d in tasks if _task_name(d) in (name, unquoted)]
        if not targets:
            # A plain file on disk referenced by name
            for c in (DOWNLOADS_DIR / name, DOWNLOADS_DIR / unquoted):
                if c.exists():
                    _delete_path(c)
            _invalidate_library()
            return {"status": "success", "message": "Deleted"}

    if not targets:
        return {"status": "error", "message": "Download not found"}

    for d in targets:
        aria2.remove(d['gid'])
    if delete_files:
        # Give aria2 a moment to release file handles before deleting (Windows locks open files)
        time.sleep(0.3)
        for d in targets:
            _delete_task_files(d)
    _invalidate_library()
    return {"status": "success", "message": "Cancelled and removed"}


# POST only: a GET here let any page delete files via <img src=".../api/cancel?index=0">
@app.post("/api/cancel")
async def cancel_download(gid: str = None, name: str = None, index: int = None,
                          delete_files: bool = None, request: Request = None):
    p = await _request_params(request, gid=gid, name=name, index=index, delete_files=delete_files)
    try:
        return await run_in_threadpool(
            _cancel, p.get("gid"), p.get("name"), p.get("index"),
            True if p.get("delete_files") is None else bool(p.get("delete_files")))
    except Exception as e:
        return {"status": "error", "message": str(e)}


@app.post("/api/downloads/pause")
async def pause_download(gid: str = None, request: Request = None):
    p = await _request_params(request, gid=gid)
    if not p.get("gid"):
        return {"status": "error", "message": "Missing gid"}
    ok = await run_in_threadpool(aria2.pause, p["gid"])
    return {"status": "success" if ok else "error"}


@app.post("/api/downloads/resume")
async def resume_download(gid: str = None, request: Request = None):
    p = await _request_params(request, gid=gid)
    if not p.get("gid"):
        return {"status": "error", "message": "Missing gid"}
    ok = await run_in_threadpool(aria2.unpause, p["gid"])
    return {"status": "success" if ok else "error"}


@app.post("/api/downloads/pause_all")
def pause_all():
    if aria2.available():
        aria2.invalidate()
        try:
            aria2.server.aria2.forcePauseAll()
        except Exception as e:
            return {"status": "error", "message": str(e)}
    return {"status": "success"}


@app.post("/api/downloads/resume_all")
def resume_all():
    if aria2.available():
        aria2.invalidate()
        try:
            aria2.server.aria2.unpauseAll()
        except Exception as e:
            return {"status": "error", "message": str(e)}
    return {"status": "success"}


@app.post("/api/downloads/clear")
def clear_finished():
    """Drop completed / failed results from aria2's list (files are kept)."""
    if aria2.available():
        aria2.invalidate()
        try:
            aria2.server.aria2.purgeDownloadResult()
        except Exception as e:
            return {"status": "error", "message": str(e)}
    return {"status": "success"}


def _resolve_download_path(name=None, gid=None):
    if gid:
        if gid.startswith("file_"):
            for item in _scan_library(max_age=0):
                if _file_id(item["path"]) == gid:
                    return item["path"]
        else:
            d = aria2.tell_status(gid)
            main = _task_main_file(d) if d else None
            if main and Path(main['path']).exists():
                return Path(main['path'])
    if name:
        return resolve_download_file(name)
    return None


# POST only, and video files only: os.startfile *runs* whatever it's given, and
# torrents sometimes carry scripts (.vbs/.exe) next to the video. A GET here let
# any web page execute such a file via <img src=".../open_player?name=x.vbs">.
@app.post("/api/open_player")
async def open_in_system_player(name: str = None, gid: str = None, request: Request = None):
    p = await _request_params(request, name=name, gid=gid)

    def _open():
        target = _resolve_download_path(p.get("name"), p.get("gid"))
        if target and target.suffix.lower() not in VIDEO_EXTS:
            return {"status": "error", "message": "Only video files can be opened"}
        if target and target.exists() and not target.is_dir() and _within_downloads(target):
            try:
                os.startfile(str(target))
                return {"status": "success", "message": f"Opened {target.name} in media player", "file": str(target)}
            except Exception as e:
                return {"status": "error", "message": f"Failed to open player: {e}"}
        return {"status": "error", "message": "Video file is still downloading or not found on disk"}

    return await run_in_threadpool(_open)


@app.post("/api/downloads/open_folder")
async def open_folder(name: str = None, gid: str = None, request: Request = None):
    p = await _request_params(request, name=name, gid=gid)

    def _open():
        target = _resolve_download_path(p.get("name"), p.get("gid"))
        try:
            if target and target.exists():
                subprocess.Popen(["explorer", "/select,", str(target)])
            else:
                os.makedirs(DOWNLOADS_DIR, exist_ok=True)
                os.startfile(str(DOWNLOADS_DIR))
            return {"status": "success"}
        except Exception as e:
            return {"status": "error", "message": str(e)}

    return await run_in_threadpool(_open)


@app.get("/api/play")
@app.post("/api/play")
async def play_download(gid: str = None, index: int = None, request: Request = None):
    p = await _request_params(request, gid=gid, index=index)
    try:
        downloads = (await run_in_threadpool(get_downloads)).get("downloads", [])
        target = None
        if p.get("gid"):
            target = next((d for d in downloads if d["gid"] == p["gid"]), None)
        elif p.get("index") is not None and int(p["index"]) < len(downloads):
            target = downloads[int(p["index"])]

        if target:
            stream_name = Path(target["file_path"]).name if target.get("file_path") else target["name"]
            return {"status": "success", "stream_url": _stream_url(stream_name), "name": target["name"]}
        return {"status": "error", "message": "Download not found"}
    except Exception as e:
        return {"status": "error", "message": str(e)}


_path_cache = {}
_path_cache_lock = threading.Lock()


def resolve_download_file(filename: str):
    """Map a requested name to a file inside downloads/. Video players send many
    range requests per file, so cache the result instead of walking the tree each time."""
    decoded = urllib.parse.unquote(filename).strip()
    with _path_cache_lock:
        hit = _path_cache.get(decoded)
    if hit and hit.exists():
        return hit

    basename = Path(decoded).name
    found = None
    direct = DOWNLOADS_DIR / decoded
    if direct.is_file() and _within_downloads(direct):
        found = direct
    if not found and DOWNLOADS_DIR.exists():
        for root, dirs, files in os.walk(DOWNLOADS_DIR):
            if basename in files:
                found = Path(root) / basename
                break
    if not found:
        clean_words = [re.sub(r'[^a-zA-Z0-9]', '', w).lower() for w in basename.split() if len(w) >= 3]
        if clean_words and DOWNLOADS_DIR.exists():
            for root, dirs, files in os.walk(DOWNLOADS_DIR):
                for f in files:
                    if f.endswith('.aria2'):
                        continue
                    f_clean = re.sub(r'[^a-zA-Z0-9]', ' ', f).lower()
                    if all(w in f_clean for w in clean_words):
                        chk = Path(root) / f
                        if chk.stat().st_size > 0:
                            found = chk
                            break
                if found:
                    break
    if found:
        with _path_cache_lock:
            if len(_path_cache) > 256:
                _path_cache.clear()
            _path_cache[decoded] = found
    return found

# ── Piece-aware streaming ────────────────────────────────────────────
# aria2 writes torrent pieces out of order into a sparse file, so reading a
# file that is still downloading returns zeros for missing pieces. For files
# of an unfinished task, check aria2's bitfield and wait for real data.
_bitfield_cache = {}
_bitfield_lock = threading.Lock()
STREAM_PIECE_WAIT = 120  # give up if the needed piece doesn't arrive in this long


def _has_pieces(bitfield, piece_len, start, end):
    if not bitfield or piece_len <= 0:
        return False
    for i in range(start // piece_len, end // piece_len + 1):
        c = i >> 2
        if c >= len(bitfield) or not (int(bitfield[c], 16) >> (3 - (i & 3))) & 1:
            return False
    return True


def _live_bitfield(gid, max_age=0.5):
    """(status, bitfield) for one task, cached briefly: a player issues many reads."""
    now = time.time()
    with _bitfield_lock:
        hit = _bitfield_cache.get(gid)
        if hit and now - hit[0] < max_age:
            return hit[1]
    try:
        st = aria2.server.aria2.tellStatus(gid, ["status", "bitfield"])
        val = (st.get("status"), st.get("bitfield", ""))
    except Exception:
        val = ("error", "")
    with _bitfield_lock:
        _bitfield_cache[gid] = (now, val)
    return val


def _torrent_file_info(file_path: Path, tasks=None):
    """If file_path belongs to an unfinished torrent task, return
    {gid, offset, length, piece_len}; offset is the file's byte offset in the torrent."""
    target = os.path.normcase(os.path.abspath(file_path))
    for d in (tasks if tasks is not None else aria2.all_tasks()):
        if d.get("status") in ("complete", "removed") or not d.get("bittorrent"):
            continue
        files = d.get("files", [])
        for f in files:
            if not f.get("path") or os.path.normcase(os.path.abspath(f["path"])) != target:
                continue
            idx = int(f.get("index", 1))
            offset = sum(int(o.get("length", 0)) for o in files if int(o.get("index", 0)) < idx)
            return {"gid": d["gid"], "offset": offset, "length": int(f.get("length", 0)),
                    "piece_len": int(d.get("pieceLength", 0) or 0)}
    return None


def _head_ready(task, fentry, need=8 * 1024 * 1024):
    """True when the first `need` bytes of a file inside a torrent are downloaded."""
    files = task.get("files", [])
    idx = int(fentry.get("index", 1))
    offset = sum(int(o.get("length", 0)) for o in files if int(o.get("index", 0)) < idx)
    length = int(fentry.get("length", 0))
    if length <= 0:
        return False
    return _has_pieces(task.get("bitfield", ""), int(task.get("pieceLength", 0) or 0),
                       offset, offset + min(need, length) - 1)


def torrent_range_streamer(file_path, start, end, info, chunk_size=1024 * 1024):
    """Like range_streamer, but only yields byte ranges whose pieces are complete."""
    gid, off, plen = info["gid"], info["offset"], info["piece_len"]
    pos = start
    with open(file_path, "rb") as f:
        while pos <= end:
            n = min(chunk_size, end - pos + 1)
            waited = 0.0
            while True:
                status, bitfield = _live_bitfield(gid)
                if status == "complete" or _has_pieces(bitfield, plen, off + pos, off + pos + n - 1):
                    break
                if status in ("error", "removed") or waited >= STREAM_PIECE_WAIT:
                    return
                time.sleep(0.5)
                waited += 0.5
            f.seek(pos)
            data = f.read(n)
            if not data:
                return
            pos += len(data)
            yield data


@app.get("/api/stream_file/{filename:path}")
@app.head("/api/stream_file/{filename:path}")
def stream_file(filename: str, request: Request, download: bool = False):
    file_path = resolve_download_file(filename)
    if not file_path or not file_path.exists() or not _within_downloads(file_path):
        raise HTTPException(status_code=404, detail="File not found")

    torrent_info = _torrent_file_info(file_path)
    # A still-downloading file is shorter/sparse on disk; advertise its real size
    file_size = torrent_info["length"] if torrent_info and torrent_info["length"] else os.path.getsize(str(file_path))
    range_header = request.headers.get("Range")
    is_download = download or request.query_params.get("download") in ["1", "true"]

    content_type = {
        ".mkv": "video/x-matroska",
        ".webm": "video/webm",
        ".avi": "video/x-msvideo",
        ".ts": "video/mp2t",
    }.get(file_path.suffix.lower(), "video/mp4")

    safe_name = file_path.name.replace('"', '').replace(';', '')
    encoded_name = urllib.parse.quote(safe_name)
    headers = {"Accept-Ranges": "bytes", "Content-Type": content_type}
    if is_download:
        headers["Content-Disposition"] = f"attachment; filename*=UTF-8''{encoded_name}; filename=\"{safe_name}\""
        headers["Content-Type"] = "application/octet-stream"

    start, end, status = 0, max(0, file_size - 1), 200
    if range_header and range_header.startswith("bytes="):
        spec = range_header[6:].split(",")[0].strip()
        first, _, last = spec.partition("-")
        try:
            if first:
                start = int(first)
                end = int(last) if last else file_size - 1
            elif last:  # suffix range: last N bytes
                start = max(0, file_size - int(last))
                end = file_size - 1
        except ValueError:
            start, end = 0, file_size - 1
        end = min(end, file_size - 1)
        if start >= file_size or start > end:
            return Response(status_code=416, headers={"Content-Range": f"bytes */{file_size}"})
        status = 206
        headers["Content-Range"] = f"bytes {start}-{end}/{file_size}"

    headers["Content-Length"] = str(end - start + 1)
    if request.method == "HEAD":
        return Response(status_code=status, headers=headers)
    if torrent_info and torrent_info["piece_len"]:
        body = torrent_range_streamer(str(file_path), start, end, torrent_info)
    else:
        body = range_streamer(str(file_path), start, end)
    return StreamingResponse(body, status_code=status, headers=headers)


# ── Audio fix: Chromium/Electron can't decode Dolby (AC3/E-AC3/TrueHD) or DTS ──
# ffmpeg copies the video untouched and re-encodes only the audio to AAC, as
# fragmented MP4 the <video> element can play. Seeking restarts at ?start=.
BROWSER_AUDIO = {"aac", "mp3", "opus", "vorbis", "flac", "pcm_s16le", "pcm_s24le", "pcm_f32le"}
BROWSER_VIDEO = {"h264", "hevc", "vp8", "vp9", "av1"}
_probe_cache = {}


def _ffmpeg_bin(name):
    found = shutil.which(name)
    if found:
        return found
    # winget installs ffmpeg under the user's WinGet packages (PATH may not be
    # refreshed yet); a manual install lives in %LOCALAPPDATA%\NightFlix\tools
    local = Path(os.environ.get("LOCALAPPDATA", ""))
    for pattern in (f"Microsoft/WinGet/Packages/Gyan.FFmpeg*/*/bin/{name}.exe",
                    f"NightFlix/tools/ffmpeg*/bin/{name}.exe"):
        for p in local.glob(pattern):
            return str(p)
    # pip package imageio-ffmpeg bundles an ffmpeg build (no ffprobe)
    if name == "ffmpeg":
        try:
            import imageio_ffmpeg
            return imageio_ffmpeg.get_ffmpeg_exe()
        except Exception:
            pass
    return None


def _probe_with_ffmpeg(ffmpeg, src):
    """Codec info from `ffmpeg -i` stderr when ffprobe isn't installed."""
    out = subprocess.run([ffmpeg, "-hide_banner", "-i", src], capture_output=True, timeout=25,
                         creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    text = out.stderr.decode("utf-8", "ignore")
    dur = re.search(r"Duration:\s*(\d+):(\d+):([\d.]+)", text)
    video = re.search(r"Stream #\S+.*?: Video: (\w+)", text)
    audio = re.search(r"Stream #\S+.*?: Audio: (\w+)", text)
    return {
        "duration": int(dur.group(1)) * 3600 + int(dur.group(2)) * 60 + float(dur.group(3)) if dur else 0,
        "video": video.group(1) if video else None,
        "audio": audio.group(1) if audio else None,
    }


# ─── Post-download audio fix ─────────────────────────────────────────
# Most torrent rips carry Dolby (AC3/E-AC3), DTS or TrueHD audio. Windows'
# Media Player, browsers and many TVs/phones play those silently. After a
# download finishes, add a stereo AAC track as the default audio (video and
# the original tracks are copied untouched), so every player has sound.
_SILENT_CODECS = {"ac3", "eac3", "dts", "truehd", "mlp", "dca"}
_FIXABLE_EXT = {".mkv", ".mp4", ".m4v", ".mov"}
_AUDIO_FIX_FILE = BASE_DIR / "audio_fix.json"
_audio_fix_state = {}          # path -> queued | fixing | fixed | ok | failed | busy
_audio_fix_done = {}           # "path|size" -> final state, persisted
_audio_fix_busy_at = {}
_audio_fix_lock = threading.Lock()
_audio_fix_pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="nf-audiofix")

try:
    _audio_fix_done = json.loads(_AUDIO_FIX_FILE.read_text(encoding="utf-8"))
except Exception:
    _audio_fix_done = {}


def _audio_fix_key(path):
    try:
        return f"{os.path.normcase(path)}|{os.path.getsize(path)}"
    except OSError:
        return None


def _save_audio_fix():
    try:
        _AUDIO_FIX_FILE.write_text(json.dumps(_audio_fix_done), encoding="utf-8")
    except Exception:
        pass


def audio_fix_status(path):
    """State for the Downloads page; queues a check for finished video files."""
    if not path or Path(path).suffix.lower() not in _FIXABLE_EXT:
        return None
    with _audio_fix_lock:
        state = _audio_fix_state.get(path)
        if state in ("queued", "fixing"):
            return state
        key = _audio_fix_key(path)
        if key and key in _audio_fix_done:
            return _audio_fix_done[key]
        if not key or not _ffmpeg_bin("ffmpeg"):
            return state
        if state == "busy" and time.time() - _audio_fix_busy_at.get(path, 0) < 300:
            return state  # was open in a player; retry every 5 min
        _audio_fix_state[path] = "queued"
    _audio_fix_pool.submit(_audio_fix_run, path)
    return "queued"


def _audio_fix_run(path):
    ffmpeg = _ffmpeg_bin("ffmpeg")
    key = _audio_fix_key(path)
    flags = getattr(subprocess, "CREATE_NO_WINDOW", 0) | getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0)

    def finish(state, persist=True):
        with _audio_fix_lock:
            _audio_fix_state[path] = state
            k = _audio_fix_key(path) if state == "fixed" else key
            if persist and k:
                _audio_fix_done[k] = state
        if persist:
            _save_audio_fix()

    try:
        codec = (_probe_with_ffmpeg(ffmpeg, path).get("audio") or "").lower()
        if codec not in _SILENT_CODECS:
            return finish("ok")
        with _audio_fix_lock:
            _audio_fix_state[path] = "fixing"
        src = Path(path)
        tmp = src.with_name(src.stem + ".nfaudio" + src.suffix)
        cmd = [ffmpeg, "-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-i", str(src),
               "-map", "0:v?", "-map", "0:a:0", "-map", "0:a?", "-map", "0:s?"]
        if src.suffix.lower() == ".mkv":
            cmd += ["-map", "0:t?"]  # embedded subtitle fonts
        cmd += ["-c", "copy", "-c:a:0", "aac", "-b:a:0", "192k", "-ac:a:0", "2",
                "-disposition:a:0", "default", "-disposition:a:1", "0",
                "-metadata:s:a:0", "title=Stereo AAC (plays everywhere)",
                "-max_muxing_queue_size", "4096", str(tmp)]
        print(f"[audio-fix] {src.name}: {codec} -> adding AAC track")
        r = subprocess.run(cmd, capture_output=True, timeout=3 * 3600, creationflags=flags)
        if r.returncode != 0 or not tmp.exists() or tmp.stat().st_size < src.stat().st_size * 0.5:
            print(f"[audio-fix] failed for {src.name}: {r.stderr.decode('utf-8', 'ignore')[-300:]}")
            tmp.unlink(missing_ok=True)
            return finish("failed")
        try:
            os.replace(tmp, src)
        except PermissionError:
            # Open in a player right now; try again on a later poll
            tmp.unlink(missing_ok=True)
            _audio_fix_busy_at[path] = time.time()
            return finish("busy", persist=False)
        print(f"[audio-fix] done: {src.name}")
        finish("fixed")
    except Exception as e:
        print(f"[audio-fix] error for {path}: {e}")
        finish("failed")


def _local_media_url(src: str):
    """Only our own stream URLs may be fed to ffmpeg (no arbitrary fetching)."""
    try:
        u = urllib.parse.urlparse(src)
    except Exception:
        return None
    if u.scheme != "http" or u.hostname != "127.0.0.1":
        return None
    if (u.port == API_PORT and u.path.startswith("/api/stream_file/")) or \
            (u.port == STREAM_ENGINE_PORT and u.path.startswith("/stream/")):
        return src
    return None


@app.get("/api/probe")
def probe_media(src: str):
    src = _local_media_url(src)
    if not src:
        raise HTTPException(status_code=400, detail="Unsupported source")
    if src in _probe_cache:
        return _probe_cache[src]
    ffprobe, ffmpeg = _ffmpeg_bin("ffprobe"), _ffmpeg_bin("ffmpeg")
    if not ffprobe and not ffmpeg:
        return {"available": False}
    try:
        if ffprobe:
            out = subprocess.run(
                [ffprobe, "-v", "error", "-show_entries", "stream=codec_type,codec_name:format=duration",
                 "-of", "json", src],
                capture_output=True, timeout=25, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            info = json.loads(out.stdout or b"{}")
            streams = info.get("streams", [])
            found = {
                "duration": float((info.get("format") or {}).get("duration") or 0),
                "video": next((s.get("codec_name") for s in streams if s.get("codec_type") == "video"), None),
                "audio": next((s.get("codec_name") for s in streams if s.get("codec_type") == "audio"), None),
            }
        else:
            found = _probe_with_ffmpeg(ffmpeg, src)
    except Exception as e:
        return {"available": True, "error": str(e)}
    video, audio = found["video"], found["audio"]
    res = {
        "available": True,
        **found,
        "needsAudioFix": bool(audio) and audio not in BROWSER_AUDIO and (video in BROWSER_VIDEO),
    }
    _probe_cache[src] = res
    return res


@app.get("/api/transcode")
def transcode_audio(src: str, start: float = 0.0):
    src = _local_media_url(src)
    ffmpeg = _ffmpeg_bin("ffmpeg")
    if not src or not ffmpeg:
        raise HTTPException(status_code=400, detail="Unsupported source or ffmpeg missing")
    probe = _probe_cache.get(src) or {}
    cmd = [ffmpeg, "-hide_banner", "-loglevel", "error"]
    if start > 0:
        cmd += ["-ss", f"{start:.2f}"]
    cmd += ["-i", src, "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-c:v", "copy"]
    if probe.get("video") == "hevc":
        cmd += ["-tag:v", "hvc1"]  # Chromium only accepts HEVC in MP4 with the hvc1 tag
    cmd += ["-c:a", "aac", "-b:a", "192k", "-ac", "2",
            "-f", "mp4", "-movflags", "frag_keyframe+empty_moov+default_base_moof", "pipe:1"]
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))

    def pump():
        try:
            while True:
                chunk = proc.stdout.read(256 * 1024)
                if not chunk:
                    break
                yield chunk
        finally:
            # Player seeked or closed: stop ffmpeg rather than transcoding the whole file
            proc.kill()
            proc.wait(timeout=5)

    return StreamingResponse(pump(), media_type="video/mp4", headers={"Cache-Control": "no-store"})


@app.get("/api/direct_download")
async def direct_download(magnet: str = None, name: str = None, url: str = None, request: Request = None):
    downloads_dir = DOWNLOADS_DIR
    os.makedirs(downloads_dir, exist_ok=True)

    # 1. Direct web stream redirect
    if url and (url.startswith("http://") or url.startswith("https://")):
        return RedirectResponse(url)

    target_name = name
    # Disk walks and aria2 RPC are blocking; keep them off the event loop
    target_path = await run_in_threadpool(find_cached_download_file, target_name, downloads_dir)

    if target_path and target_path.exists():
        has_aria_sidecar = any([
            Path(str(target_path) + ".aria2").exists(),
            (downloads_dir / f"{target_path.name}.aria2").exists(),
            (target_path.parent / f"{target_path.parent.name}.aria2").exists(),
            (downloads_dir / f"{target_path.parent.name}.aria2").exists()
        ])
        if not has_aria_sidecar:
            return stream_file(target_path.name, request, download=True)

    if magnet:
        try:
            await run_in_threadpool(aria2.add_uri, magnet, str(downloads_dir),
                                    {"allow-overwrite": "false", "auto-file-renaming": "false"})
        except Exception:
            pass

        for _ in range(12):
            await asyncio.sleep(0.5)
            active, _waiting, stopped = await run_in_threadpool(aria2.snapshot)
            for d in active + stopped[:20]:
                if d.get('status') == 'complete':
                    if d.get('files') and len(d['files']) > 0 and d['files'][0].get('path'):
                        candidate = Path(d['files'][0]['path'])
                        if candidate.exists() and candidate.stat().st_size > 0:
                            target_path = candidate
                            break
            if target_path:
                break

    if target_path and target_path.exists():
        has_aria_sidecar = any([
            Path(str(target_path) + ".aria2").exists(),
            (downloads_dir / f"{target_path.name}.aria2").exists(),
            (target_path.parent / f"{target_path.parent.name}.aria2").exists(),
            (downloads_dir / f"{target_path.parent.name}.aria2").exists()
        ])
        if not has_aria_sidecar:
            return stream_file(target_path.name, request, download=True)

    if target_name:
        for c in [downloads_dir / target_name, downloads_dir / urllib.parse.unquote(target_name).strip()]:
            if c.exists() and not Path(str(c) + ".aria2").exists():
                return stream_file(c.name, request, download=True)

    accept = request.headers.get("accept", "") if request else ""
    if "text/html" in accept:
        display_title = urllib.parse.unquote(target_name or 'Media').replace('"', '&quot;')
        html_content = f"""<!DOCTYPE html>
<html>
<head>
    <meta charset="utf-8">
    <meta http-equiv="refresh" content="3">
    <title>Downloading {display_title}</title>
    <style>
        body {{ background: #0a0f14; color: #fff; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }}
        .card {{ background: #121c24; border: 1px solid #1e2e3b; border-radius: 16px; padding: 36px 44px; text-align: center; max-width: 480px; box-shadow: 0 20px 50px rgba(0,0,0,0.6); }}
        .spinner {{ border: 3px solid rgba(0,223,182,0.2); border-top-color: #00dfb6; border-radius: 50%; width: 44px; height: 44px; animation: spin 0.8s linear infinite; margin: 0 auto 20px; }}
        @keyframes spin {{ to {{ transform: rotate(360deg); }} }}
        h2 {{ margin: 0 0 10px; font-size: 1.25rem; color: #fff; }}
        p {{ color: #8fa3b0; font-size: 0.92rem; line-height: 1.5; margin: 0 0 20px; }}
        .badge {{ display: inline-block; background: rgba(0,223,182,0.12); color: #00dfb6; padding: 6px 14px; border-radius: 20px; font-size: 0.82rem; font-weight: 600; }}
    </style>
</head>
<body>
    <div class="card">
        <div class="spinner"></div>
        <h2>Buffering High-Speed Download</h2>
        <p>Connecting to swarm and verifying pieces. Keep this tab open &mdash; your browser download will begin automatically.</p>
        <div class="badge">Multi-Swarm Acceleration Active</div>
    </div>
</body>
</html>"""
        return HTMLResponse(content=html_content, status_code=200)

    return JSONResponse(
        status_code=503,
        content={"status": "buffering", "message": "Downloading video from swarm... Please wait until 100% complete."}
    )

# ─────────────────────────────────────────────────────────────────────
# Cloud Seedbox & Debrid Engine Client (Oracle VPS @ 84.8.152.134 — dedicated NightFlix box as of 2026-11-14; was on 152.67.157.192, now trading-only)
# ─────────────────────────────────────────────────────────────────────
# New VPS 84.8.152.134 (nightflex). NOTE: this is a Cloudflare *quick* tunnel — the URL changes on every
# restart of nightflix-tunnel, so set CLOUD_SEEDBOX_URL in the env to the live URL (a named tunnel would fix this).
CLOUD_SEEDBOX_URL = os.environ.get("CLOUD_SEEDBOX_URL", "").strip().rstrip("/")

CLOUD_TIMEOUT = 4.0       # hard wall-clock budget per call
CLOUD_RETRY_AFTER = 300   # skip the seedbox this long after it fails
_cloud_down_until = 0.0
CLOUD_STALL_AFTER = 20.0  # seconds of zero progress before falling back to local aria2
_cloud_first_seen = {}
_cloud_stalled = set()


def query_cloud_seedbox(magnet: str, title: str, action: str = "watch"):
    """Circuit breaker around the seedbox. urlopen's timeout is per socket
    operation, so a dead tunnel took ~10s per call and stalled every
    prepare_stream poll before the local aria2 fallback could run."""
    global _cloud_down_until
    if not CLOUD_SEEDBOX_URL or time.time() < _cloud_down_until:
        return None
    future = _bg_pool.submit(_query_cloud_seedbox, magnet, title, action)
    try:
        res = future.result(timeout=CLOUD_TIMEOUT)
    except FutureTimeout:
        res = None
    if res is None:
        _cloud_down_until = time.time() + CLOUD_RETRY_AFTER
        print(f"Cloud seedbox unreachable; using local swarm for {CLOUD_RETRY_AFTER}s")
    return res


def _query_cloud_seedbox(magnet: str, title: str, action: str = "watch"):
    try:
        ih_match = re.search(r'btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})', magnet)
        info_hash = ih_match.group(1).lower() if ih_match else None

        # 1. First check status (fast check)
        status_url = f"{CLOUD_SEEDBOX_URL}/api/cloud/status?name={urllib.parse.quote(title or '')}"
        if info_hash:
            status_url += f"&id={info_hash}"
        
        req = urllib.request.Request(status_url, headers={"User-Agent": "NightFlix-LocalBackend/1.0"})
        with urllib.request.urlopen(req, timeout=3.5) as resp:
            data = json.loads(resp.read().decode())
            st = data.get("status")
            if st in ["ready", "downloading"]:
                is_ready = (st == "ready") or (action == "watch" and data.get("streamable"))
                return {
                    "status": "ready" if is_ready else "buffering",
                    "progress": data.get("progress", 0.0),
                    "bufferedBytes": data.get("completed_bytes", 0),
                    "totalBytes": data.get("total_bytes", 0),
                    "speed": f"⚡ Cloud: {data.get('speed_str', '')}",
                    "seeds": 100,
                    "fileName": data.get("filename") or title,
                    "streamUrl": f"{CLOUD_SEEDBOX_URL}{data.get('stream_url')}" if data.get('stream_url') else None,
                    "downloadUrl": f"{CLOUD_SEEDBOX_URL}{data.get('download_url')}" if data.get('download_url') else None,
                    "source": "cloud_seedbox"
                }

        # 2. If not enqueued or not_found, enqueue it
        enqueue_url = f"{CLOUD_SEEDBOX_URL}/api/cloud/enqueue"
        payload = json.dumps({"magnet": magnet, "title": title}).encode("utf-8")
        eq_req = urllib.request.Request(enqueue_url, data=payload, headers={"Content-Type": "application/json", "User-Agent": "NightFlix-LocalBackend/1.0"})
        with urllib.request.urlopen(eq_req, timeout=4.0) as eq_resp:
            eq_data = json.loads(eq_resp.read().decode())
            if eq_data.get("status") == "ready":
                return {
                    "status": "ready",
                    "progress": 100.0,
                    "bufferedBytes": eq_data.get("file_size", 0),
                    "totalBytes": eq_data.get("file_size", 0),
                    "speed": "⚡ Cloud: Instant Cache",
                    "seeds": 100,
                    "fileName": eq_data.get("filename") or title,
                    "streamUrl": f"{CLOUD_SEEDBOX_URL}{eq_data.get('stream_url')}",
                    "downloadUrl": f"{CLOUD_SEEDBOX_URL}{eq_data.get('download_url')}",
                    "source": "cloud_seedbox"
                }
            return {
                "status": "buffering",
                "progress": 0.0,
                "bufferedBytes": 0,
                "totalBytes": 0,
                "speed": "⚡ Cloud: Enqueued in Datacenter (1 Gbps)",
                "seeds": 100,
                "fileName": title,
                "streamUrl": None,
                "downloadUrl": None,
                "source": "cloud_seedbox"
            }
    except Exception as e:
        print(f"Cloud seedbox query warning: {e}")
        return None

@app.get("/api/cloud_seedbox/status")
def cloud_seedbox_status():
    global _cloud_down_until
    # Quick-tunnel hostnames change after a tunnel restart. Require the current URL.
    if not CLOUD_SEEDBOX_URL:
        return {"status": "not_configured"}
    if time.time() < _cloud_down_until:
        return {"status": "offline", "error": "recently unreachable"}
    try:
        req = urllib.request.Request(f"{CLOUD_SEEDBOX_URL}/", headers={"User-Agent": "NightFlix/1.0"})
        with urllib.request.urlopen(req, timeout=3.0) as resp:
            data = json.loads(resp.read().decode())
            return {"status": "connected", "vps_data": data}
    except Exception as e:
        _cloud_down_until = time.time() + CLOUD_RETRY_AFTER
        return {"status": "offline", "error": "Seedbox health check failed"}

@app.get("/api/prepare_stream")
def prepare_stream(magnet: str = None, name: str = None, url: str = None, action: str = "watch", fileIdx: int = None):
    downloads_dir = DOWNLOADS_DIR
    os.makedirs(downloads_dir, exist_ok=True)

    # 1. Direct Web Stream
    if url and (url.startswith("http://") or url.startswith("https://")):
        return {
            "status": "ready",
            "progress": 100,
            "bufferedBytes": 0,
            "totalBytes": 0,
            "speed": "Direct Stream",
            "seeds": 100,
            "fileName": name or "stream.mp4",
            "streamUrl": url,
            "downloadUrl": url
        }

    target_name = name
    target_path = find_cached_download_file(target_name, downloads_dir)

    if target_path and target_path.exists() and target_path.stat().st_size > 512 * 1024:
        has_aria_sidecar = any([
            Path(str(target_path) + ".aria2").exists(),
            (downloads_dir / f"{target_path.name}.aria2").exists(),
            (target_path.parent / f"{target_path.parent.name}.aria2").exists(),
            (downloads_dir / f"{target_path.parent.name}.aria2").exists()
        ])
        is_corrupt_sparse = False
        try:
            with open(str(target_path), "rb") as f_chk:
                head_chk = f_chk.read(512)
                if head_chk == b"\x00" * len(head_chk):
                    is_corrupt_sparse = True
        except:
            pass

        if not has_aria_sidecar and not is_corrupt_sparse:
            encoded = urllib.parse.quote(target_path.name)
            return {
                "status": "ready",
                "progress": 100,
                "bufferedBytes": target_path.stat().st_size,
                "totalBytes": target_path.stat().st_size,
                "speed": "Disk Cache",
                "seeds": 100,
                "fileName": target_path.name,
                "streamUrl": f"{API_ORIGIN}/api/stream_file/{encoded}",
                "downloadUrl": f"{API_ORIGIN}/api/stream_file/{encoded}?download=1"
            }

    # 2. Torrent swarm buffering
    if not magnet:
        return {"status": "error", "message": "Missing magnet or stream URL"}

    info_hash = None
    ih_match = re.search(r'btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})', magnet)
    if ih_match:
        info_hash = ih_match.group(1).lower()

    # Watching: the stream engine fetches the pieces the player needs first
    if action == "watch":
        engine_res = engine_prepare(magnet, target_name, fileIdx)
        if engine_res:
            return engine_res

    # Priority A: Check & Download via High-Speed Oracle Cloud Seedbox (1 Gbps)
    cloud_key = info_hash or magnet
    cloud_res = None if cloud_key in _cloud_stalled else query_cloud_seedbox(magnet, target_name, action)
    if cloud_res:
        # The seedbox can sit at "resolving metadata" indefinitely; after a grace
        # period with zero progress, hand this torrent to the local swarm instead.
        no_progress = cloud_res.get("status") != "ready" and not cloud_res.get("progress") and not cloud_res.get("bufferedBytes")
        if not no_progress:
            _cloud_first_seen.pop(cloud_key, None)
            return cloud_res
        first = _cloud_first_seen.setdefault(cloud_key, time.time())
        if time.time() - first < CLOUD_STALL_AFTER:
            return cloud_res
        _cloud_stalled.add(cloud_key)
        print(f"Cloud seedbox stalled on {cloud_key[:16]}; using local swarm")

    # Priority B: Fallback to local Aria2 swarm if cloud is offline
    active_tasks = aria2.all_tasks()

    # Check if a task is a pure [METADATA] task
    def is_meta_task(t):
        t_files = t.get('files', [])
        return any(f.get('path', '').startswith('[METADATA]') or Path(f.get('path', '')).name.startswith('[METADATA]') for f in t_files)

    # 1. Match real download tasks first (skip metadata-only tasks)
    matched_task = None
    for d in active_tasks:
        if is_meta_task(d):
            continue
        d_hash = d.get('infoHash', '').lower()
        if (info_hash and d_hash == info_hash) or (target_name and target_name in str(d)):
            matched_task = d
            break

    # 2. If not found in real tasks, check if a metadata task spawned a real task (followedBy)
    if not matched_task and info_hash:
        for d in active_tasks:
            if d.get('infoHash', '').lower() == info_hash and d.get('followedBy'):
                for f_gid in d['followedBy']:
                    try:
                        f_task = aria2.tell_status(f_gid)
                        if f_task and not is_meta_task(f_task):
                            matched_task = f_task
                            break
                    except Exception:
                        pass
            if matched_task:
                break

    # Magnet still fetching its metadata: report that instead of adding a duplicate
    if not matched_task and info_hash:
        for d in active_tasks:
            if d.get('infoHash', '').lower() == info_hash and is_meta_task(d) and \
                    d.get('status') in ('active', 'waiting', 'paused') and not d.get('followedBy'):
                return {
                    "status": "buffering", "progress": 0, "bufferedBytes": 0, "totalBytes": 0,
                    "speed": "Connecting...", "seeds": int(d.get('numSeeders', 0) or 0),
                    "message": f"Fetching torrent info from {d.get('connections', 0)} peers..."
                }

    # 3. Add to aria2 if not found
    if not matched_task:
        try:
            aria2.add_uri(
                magnet, 
                str(downloads_dir), 
                extra_options={
                    "allow-overwrite": "false",
                    "auto-file-renaming": "false",
                    "check-integrity": "false",
                    "bt-prioritize-piece": "head=25M,tail=15M",
                    "max-file-not-found": "5",
                    "bt-max-peers": "60",
                    # Season pack: fetch only the episode being watched
                    **({"select-file": str(fileIdx + 1)} if fileIdx is not None and fileIdx >= 0 else {}),
                }
            )
            # Give aria2 a moment to register
            time.sleep(0.3)
            active, waiting, _ = aria2.snapshot(max_age=0)
            active_tasks = active + waiting
            for d in active_tasks:
                if not is_meta_task(d) and (info_hash and d.get('infoHash', '').lower() == info_hash):
                    matched_task = d
                    break
        except Exception as e:
            print(f"Error adding URI to aria2: {e}")

    if matched_task:
        task_status = matched_task.get('status', '')
        error_msg = matched_task.get('errorMessage', '')
        
        # If task failed (e.g. disk or control file error), check if the file already exists on disk
        if task_status == 'error':
            err_file_match = re.search(r'File\s+(.*?)\s+exists, but a control file', error_msg)
            existing_fp = None
            if err_file_match:
                clean_path_str = os.path.normpath(err_file_match.group(1).strip().strip('"').strip("'"))
                candidate_fp = Path(clean_path_str)
                if candidate_fp.exists():
                    if candidate_fp.stat().st_size > 512 * 1024:
                        existing_fp = candidate_fp
                    else:
                        # Empty or corrupt stub -> delete it to unblock clean download
                        try:
                            candidate_fp.unlink(missing_ok=True)
                        except Exception:
                            pass
            
            if not existing_fp:
                for f in matched_task.get('files', []):
                    f_raw = f.get('path', '')
                    if f_raw:
                        fp = Path(os.path.normpath(f_raw))
                        if fp.exists() and fp.stat().st_size > 512 * 1024 and not fp.name.startswith('[METADATA]'):
                            existing_fp = fp
                            break

            if not existing_fp and target_name:
                existing_fp = find_cached_download_file(target_name, downloads_dir)

            if existing_fp:
                try:
                    aria2.server.aria2.removeDownloadResult(matched_task['gid'])
                except Exception:
                    pass
                encoded = urllib.parse.quote(existing_fp.name)
                return {
                    "status": "ready",
                    "progress": 100,
                    "bufferedBytes": existing_fp.stat().st_size,
                    "totalBytes": existing_fp.stat().st_size,
                    "speed": "Disk Cache",
                    "seeds": 100,
                    "fileName": existing_fp.name,
                    "streamUrl": f"{API_ORIGIN}/api/stream_file/{encoded}",
                    "downloadUrl": f"{API_ORIGIN}/api/stream_file/{encoded}?download=1"
                }

            # If it failed due to existing stub that was removed, purge the result and retry once
            try:
                aria2.server.aria2.removeDownloadResult(matched_task['gid'])
                # Verify what's on disk and resume, rather than overwriting it
                aria2.add_uri(magnet, str(downloads_dir), extra_options={"check-integrity": "true", "allow-overwrite": "false"})
                return {
                    "status": "buffering",
                    "progress": 2,
                    "speed": "Re-verifying...",
                    "seeds": 1,
                    "bufferedBytes": 0,
                    "totalBytes": 0,
                    "message": "Re-verifying download storage..."
                }
            except Exception:
                pass

            return {
                "status": "error",
                "message": f"Torrent engine error: {error_msg or 'Aria2 task failed'}",
                "errorCode": matched_task.get('errorCode', '')
            }

        completed = int(matched_task.get('completedLength', 0))
        total = int(matched_task.get('totalLength', 0))
        dl_speed = int(matched_task.get('downloadSpeed', 0))
        num_seeds = int(matched_task.get('numSeeders', 0))

        # Resolve candidate file inside multi-file torrent
        cand_name = None
        cand_path = None
        cand_len = total
        cand_completed = completed

        files = matched_task.get('files', [])
        if files:
            best_file = None
            if target_name:
                clean_target = re.sub(r'[^a-zA-Z0-9]', '', target_name).lower()
                for f in files:
                    fp = Path(f.get('path', ''))
                    if fp.name.startswith('[METADATA]'): continue
                    clean_fp = re.sub(r'[^a-zA-Z0-9]', '', fp.name).lower()
                    if clean_target in clean_fp or clean_fp in clean_target:
                        best_file = f
                        break
            if not best_file:
                # Pick largest video file (or first valid file)
                video_files = [f for f in files if any(f.get('path', '').lower().endswith(ext) for ext in ['.mkv', '.mp4', '.avi', '.webm'])]
                best_file = max(video_files, key=lambda x: int(x.get('length', 0))) if video_files else files[0]

            if best_file and best_file.get('path'):
                cand_path = Path(best_file['path'])
                if not cand_path.name.startswith('[METADATA]'):
                    cand_name = cand_path.name
                    cand_len = int(best_file.get('length', 0))
                    cand_completed = int(best_file.get('completedLength', 0))
                    
                    # Prioritize this single file in season packs. changeOption restarts
                    # the torrent, so only apply it when the selection actually differs.
                    others_selected = any(f is not best_file and f.get('selected') == 'true' for f in files)
                    if len(files) > 1 and matched_task.get('gid') and others_selected:
                        try:
                            aria2.change_option(matched_task['gid'], {'select-file': str(best_file.get('index', '1'))})
                        except Exception:
                            pass

        resolved_name = cand_name or target_name or "video.mkv"
        encoded = urllib.parse.quote(resolved_name)
        pct = round((cand_completed / max(1, cand_len)) * 100, 1) if cand_len > 0 else 0

        # Check if actual file already exists on disk without .aria2 sidecar
        actual_file_on_disk = None
        if cand_path and cand_path.exists() and cand_path.stat().st_size > 512 * 1024:
            if not Path(str(cand_path) + ".aria2").exists():
                actual_file_on_disk = cand_path

        if not actual_file_on_disk and target_name:
            clean_target_base = Path(target_name).name
            for root, dirs, f_list in os.walk(str(downloads_dir)):
                for f in f_list:
                    if (f == clean_target_base or (cand_name and f == cand_name)) and not f.endswith('.aria2'):
                        chk = Path(root) / f
                        if chk.stat().st_size > 512 * 1024 and not Path(str(chk) + ".aria2").exists():
                            actual_file_on_disk = chk
                            break
                if actual_file_on_disk: break

        is_ready = False
        if actual_file_on_disk:
            is_ready = True
        elif action == "download":
            is_ready = (task_status == 'complete') or (cand_len > 0 and cand_completed >= cand_len)
        elif task_status == 'complete':
            is_ready = True
        elif files and best_file and matched_task.get('bitfield'):
            # Ready once the start of the file is contiguous; the streamer waits
            # for later pieces itself, so playback never reads unfilled gaps.
            is_ready = _head_ready(matched_task, best_file)
        else:
            is_ready = cand_completed >= 8 * 1024 * 1024

        final_file_name = actual_file_on_disk.name if actual_file_on_disk else resolved_name
        encoded_final = urllib.parse.quote(final_file_name)

        if is_ready:
            return {
                "status": "ready",
                "progress": 100 if action == "download" else pct,
                "bufferedBytes": cand_len if actual_file_on_disk else cand_completed,
                "totalBytes": cand_len or total,
                "speed": format_bytes(dl_speed) + "/s" if dl_speed > 0 else "Ready",
                "seeds": num_seeds,
                "fileName": final_file_name,
                "streamUrl": f"{API_ORIGIN}/api/stream_file/{encoded_final}",
                "downloadUrl": f"{API_ORIGIN}/api/stream_file/{encoded_final}?download=1"
            }
        else:
            msg = f"Downloading {final_file_name}: {format_bytes(cand_completed)} / {format_bytes(cand_len or total)} ({pct}%) • {num_seeds} seeds" if action == "download" else f"Buffering stream: {format_bytes(cand_completed)} ({pct}%) • {num_seeds} seeds"
            return {
                "status": "buffering",
                "progress": pct,
                "bufferedBytes": cand_completed,
                "totalBytes": cand_len or total,
                "speed": format_bytes(dl_speed) + "/s" if dl_speed > 0 else "Connecting...",
                "seeds": num_seeds,
                "fileName": final_file_name,
                "message": msg
            }

    return {
        "status": "buffering",
        "progress": 0,
        "bufferedBytes": 0,
        "totalBytes": 0,
        "speed": "Connecting...",
        "seeds": 0,
        "message": "Contacting tracker swarm..."
    }

@app.get("/api/stream")
def stream_magnet(magnet: str, request: Request):
    downloads_dir = str(DOWNLOADS_DIR)
    os.makedirs(downloads_dir, exist_ok=True)
    try:
        target_name = None
        for d in aria2.all_tasks():
            if d.get('files') and len(d['files']) > 0 and d['files'][0].get('path'):
                fpath = d['files'][0]['path']
                if not fpath.startswith('[METADATA]'):
                    if d.get('infoHash') and d['infoHash'].lower() in magnet.lower():
                        target_name = os.path.basename(fpath)
                        break
        if not target_name:
            aria2.add_uri(magnet, downloads_dir)
            time.sleep(1)
            for d in aria2.snapshot(max_age=0)[0]:
                if d.get('infoHash') and d['infoHash'].lower() in magnet.lower():
                    if d.get('files') and len(d['files']) > 0 and d['files'][0].get('path'):
                        fpath = d['files'][0]['path']
                        if not fpath.startswith('[METADATA]'):
                            target_name = os.path.basename(fpath)
                            break
        
        if target_name and (Path(downloads_dir) / target_name).exists():
            return stream_file(target_name, request)
        
        return {"status": "buffering", "message": "Stream is buffering from torrent swarm. Download started.", "magnet": magnet}
    except Exception as e:
        return {"status": "error", "message": str(e)}


@app.get("/api/searchMovie")
def search_movie(imdb_id: str, type: str = None, background: bool = False):
    kind = type if type in ("movie", "series") else _imdb_kind(imdb_id)
    if background and kind == "series":
        # Home-page warm-up: a series costs one request per episode, which gets the
        # app rate-limited by Torrentio. Only serve what's cached; fetch on open.
        hit = _torrent_cache.get(f"series:{imdb_id}")
        return {"torrents": hit[1]["torrents"] if hit else [], "source": "skipped"}
    cache_id = f"{kind}_{imdb_id}"
    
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
            
    t_data = get_movie_torrents(imdb_id, kind)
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

@app.on_event("shutdown")
def _save_aria2_session():
    # Flush the resume list now rather than relying on the 30s interval
    try:
        if aria2_port_open():
            aria2.server.aria2.saveSession()
    except Exception:
        pass


@app.get("/api/health")
def health():
    # "service" lets the UI tell NightFlix apart from other apps on the same port
    return {"status": "ok", "mode": "torrent", "service": "nightflix", "port": API_PORT}

# ==============================================================================
# OmniSave / VideoDownloader Direct CDN MP4 Downloader
# ==============================================================================
_omnisave_cached_token = None
_omnisave_token_time = 0
_omni_cache = {}

def get_omnisave_token():
    global _omnisave_cached_token, _omnisave_token_time
    if _omnisave_cached_token and (time.time() - _omnisave_token_time < 3600):
        return _omnisave_cached_token

    headers = {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        'X-Source': 'downloader',
        'Origin': 'https://videodownloader.site',
        'Referer': 'https://videodownloader.site/'
    }
    req = urllib.request.Request('https://h5-api.aoneroom.com/wefeed-h5api-bff/country-code', headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            x_user_str = resp.headers.get('x-user')
            if x_user_str:
                x_user = json.loads(x_user_str)
                _omnisave_cached_token = x_user.get('token')
                _omnisave_token_time = time.time()
                return _omnisave_cached_token
    except Exception as e:
        print(f"OmniSave token acquisition error: {e}")

    return None

def fetch_omnisave_options(title: str, season: int = 1, episode: int = 1, year=None, kind=None,
                           subject=None, detail_path_in=None):
    token = get_omnisave_token()
    if not token:
        return None

    headers = {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        'X-Source': 'downloader',
        'Origin': 'https://videodownloader.site',
        'Referer': 'https://videodownloader.site/',
        'auth_token': token,
        'Cookie': f'token={token}',
        'Authorization': f'Bearer {token}'
    }

    clean_title = re.sub(r'\(?\b(19\d\d|20\d\d)\b\)?', '', title).strip()
    if not clean_title:
        clean_title = title

    def norm(s):
        # "One Piece [netflix] S1-S2" -> "one piece"
        s = re.sub(r'\[[^\]]*\]|\([^)]*\)|\bS\d+(-S?\d+)?\b|\bseason\s*\d+', ' ', s or '', flags=re.I)
        return re.sub(r'[^a-z0-9]+', ' ', s.lower()).strip()

    def get_json(path, data=None):
        req = urllib.request.Request(f'https://h5-api.aoneroom.com/wefeed-h5api-bff/{path}', headers={**headers, 'Content-Type': 'application/json'},
                                     data=json.dumps(data).encode('utf-8') if data is not None else None)
        with urllib.request.urlopen(req, timeout=20) as r:
            return json.loads(r.read().decode('utf-8')).get('data') or {}

    try:
        if subject and detail_path_in:
            # A specific audio version (dub) picked by the user
            best_item = {'subjectId': subject, 'detailPath': detail_path_in, 'title': title}
        else:
            items = get_json('subject/search', {'keyword': clean_title, 'page': 1, 'perPage': 10}).get('items', [])
            # 1 = movie, 2 = series; music videos and shorts share the search
            want_type = {'movie': 1, 'series': 2}.get(kind)
            target = norm(clean_title)

            def score(it):
                s = 0
                t = norm(it.get('title'))
                if t == target: s += 50
                elif t.startswith(target) or target.startswith(t): s += 25
                elif target in t: s += 10
                if want_type and it.get('subjectType') == want_type: s += 30
                elif it.get('subjectType') not in (1, 2): s -= 100
                if year and str(year)[:4] == str(it.get('releaseDate') or '')[:4]: s += 20
                return s
            items = [it for it in items if score(it) > 0]
            if not items:
                return None
            best_item = max(items, key=score)

        sub_id = best_item.get('subjectId')
        detail_path = best_item.get('detailPath', '')

        seasons_info, dubs = [], []
        if detail_path:
            try:
                d_res = get_json(f'detail?detailPath={urllib.parse.quote(detail_path)}')
                for s in (d_res.get('resource') or {}).get('seasons', []):
                    se_num = s.get('se', 1)
                    max_ep = s.get('maxEp', 1)
                    seasons_info.append({
                        'season': se_num,
                        'maxEpisode': max_ep,
                        'episodes': list(range(1, max_ep + 1))
                    })
                for d in (d_res.get('subject') or {}).get('dubs') or []:
                    name = d.get('lanName') or d.get('lanCode') or '?'
                    dubs.append({
                        'subjectId': d.get('subjectId'),
                        'detailPath': d.get('detailPath'),
                        'name': name,
                        'lang': d.get('lanCode'),
                        # type 1 = original audio + burned-in subtitles in that language
                        'kind': 'original' if d.get('original') else ('sub' if d.get('type') == 1 or name.lower().endswith(' sub') else 'dub'),
                        'active': d.get('subjectId') == sub_id,
                    })
            except Exception as ex:
                print(f"OmniSave detail error: {ex}")

        params = urllib.parse.urlencode({
            'id': sub_id,
            'se': season,
            'ep': episode,
            'detailPath': detail_path,
            'supportCodecs[h264]': 1
        })
        dl_res = get_json(f'subject/download?{params}')
        downloads = dl_res.get('downloads', [])
        captions = dl_res.get('captions', [])

        active = next((d for d in dubs if d['active']), None)
        lang_tag = '' if not active or active['kind'] == 'original' else '_' + re.sub(r'[^A-Za-z]+', '', re.sub(r'\s*\b(dub|sub)$', '', active['name'], flags=re.I)) + ('Dub' if active['kind'] == 'dub' else 'Sub')
        safe_title = re.sub(r'[^a-zA-Z0-9_\-\.]', '_', norm(best_item.get('title') or title) or 'video').strip('_')
        ep_tag = '' if kind == 'movie' or not seasons_info else f"_S{season:02d}E{episode:02d}"
        formatted_downloads, seen_urls = [], set()
        for d in sorted(downloads, key=lambda x: int(x.get('resolution') or 0), reverse=True):
            raw_url = d.get('url', '')
            # 480p and 720p are sometimes the same file; list it once
            if raw_url and raw_url.split('?')[0] in seen_urls:
                continue
            seen_urls.add(raw_url.split('?')[0])
            raw_size = int(d.get('size') or 0)
            size_mb = round(raw_size / (1024 * 1024), 2)
            size_str = f"{size_mb:.2f} MB" if size_mb < 1000 else f"{size_mb/1024:.2f} GB"
            res = d.get('resolution')
            filename = f"{safe_title}{ep_tag}{lang_tag}_{res}P.mp4"
            download_url = f"/api/omnisave/download?url={urllib.parse.quote(raw_url, safe='')}&filename={urllib.parse.quote(filename)}" if raw_url else ""
            formatted_downloads.append({
                'resolution': res,
                'label': f"{res}P",
                'format': d.get('format', 'MP4'),
                'size': size_str,
                'rawSize': raw_size,
                'url': download_url,
                'rawUrl': raw_url,
                'vipLocked': d.get('vipLocked', False),
                'filename': filename,
                'star': (res == 1080),
                # Site files are H.264 + AAC MP4: plays with sound everywhere
                'audioOk': True,
            })

        return {
            'status': 'success',
            'title': best_item.get('title'),
            'subjectId': sub_id,
            'detailPath': detail_path,
            'season': season,
            'episode': episode,
            'seasons': seasons_info,
            'dubs': dubs,
            'audio': active['name'] if active else 'Original Audio',
            'downloads': formatted_downloads,
            'captions': captions
        }
    except Exception as e:
        print(f"OmniSave search/download error: {e}")
        return None

def _require_local_saved_links_client(request: Request):
    # This store is device-local, not an authenticated cloud account store.
    # Refuse remote callers so a hosted backend cannot expose one shared JSON file
    # to every NightFlix user.
    client_host = request.client.host if request.client else ""
    if not is_local_client_host(client_host):
        raise HTTPException(status_code=403, detail="Saved links are available only on this device.")


@app.get("/api/saved-links")
def list_saved_links(request: Request):
    _require_local_saved_links_client(request)
    return {"status": "success", "links": SAVED_LINKS_STORE.list()}


@app.post("/api/saved-links")
async def create_saved_link(request: Request):
    _require_local_saved_links_client(request)
    try:
        payload = await request.json()
        link = SAVED_LINKS_STORE.create(payload)
        return JSONResponse({"status": "success", "link": link}, status_code=201)
    except FileExistsError as exc:
        raise HTTPException(status_code=409, detail=str(exc))
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    except RuntimeError as exc:
        raise HTTPException(status_code=500, detail="Saved links storage is unavailable.") from exc


@app.patch("/api/saved-links/{link_id}")
async def update_saved_link(link_id: str, request: Request):
    _require_local_saved_links_client(request)
    try:
        payload = await request.json()
        link = SAVED_LINKS_STORE.update(link_id, payload)
        return {"status": "success", "link": link}
    except KeyError:
        raise HTTPException(status_code=404, detail="Saved link not found.")
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    except RuntimeError as exc:
        raise HTTPException(status_code=500, detail="Saved links storage is unavailable.") from exc


@app.delete("/api/saved-links/{link_id}")
def delete_saved_link(link_id: str, request: Request):
    _require_local_saved_links_client(request)
    try:
        SAVED_LINKS_STORE.delete(link_id)
        return {"status": "success", "deleted": True}
    except KeyError:
        raise HTTPException(status_code=404, detail="Saved link not found.")
    except RuntimeError as exc:
        raise HTTPException(status_code=500, detail="Saved links storage is unavailable.") from exc


@app.get("/api/omnisave/options")
def omnisave_options_endpoint(title: str, season: int = 1, episode: int = 1, year: str = None,
                              kind: str = None, subject: str = None, detailPath: str = None):
    global _omnisave_cached_token
    key = f"omni:{title}:{season}:{episode}:{year}:{kind}:{subject}"
    hit = _omni_cache.get(key)
    # CDN links are signed and expire; reuse them for 10 minutes only
    if hit and time.time() - hit[0] < 600:
        return hit[1]
    data = None
    for attempt in range(2):
        data = fetch_omnisave_options(title, season, episode, year=year, kind=kind,
                                      subject=subject, detail_path_in=detailPath)
        if data:
            break
        _omnisave_cached_token = None  # an expired guest token is the usual cause; retry with a fresh one
    if data:
        if len(_omni_cache) > 300:
            _omni_cache.clear()
        _omni_cache[key] = (time.time(), data)
        return data
    return {"status": "not_found", "downloads": [], "captions": [], "seasons": [], "dubs": []}

@app.get("/api/omnisave/download")
# Sync on purpose: urlopen blocks, so FastAPI runs this on a worker thread
def omnisave_download_endpoint(url: str, filename: str = "video.mp4", request: Request = None):
    if not url:
        raise HTTPException(status_code=400, detail="Missing cdn url")

    headers = {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        'Referer': 'https://videodownloader.site/'
    }

    range_header = request.headers.get("range") if request else None
    if range_header:
        headers["Range"] = range_header

    req = urllib.request.Request(url, headers=headers)
    try:
        remote_resp = urllib.request.urlopen(req, timeout=20)
    except urllib.error.HTTPError as e:
        raise HTTPException(status_code=e.code, detail=f"CDN error: {e.reason}")
    except Exception as e:
        raise HTTPException(status_code=502, detail=f"CDN connection failed: {str(e)}")

    def iterfile():
        try:
            while chunk := remote_resp.read(1024 * 1024):
                yield chunk
        finally:
            remote_resp.close()

    status_code = remote_resp.status
    response_headers = {
        "Content-Type": remote_resp.headers.get("Content-Type", "video/mp4"),
        "Content-Disposition": f'attachment; filename="{filename}"',
        "Accept-Ranges": "bytes",
    }
    if "Content-Length" in remote_resp.headers:
        response_headers["Content-Length"] = remote_resp.headers["Content-Length"]
    if "Content-Range" in remote_resp.headers:
        response_headers["Content-Range"] = remote_resp.headers["Content-Range"]

    return StreamingResponse(
        iterfile(),
        status_code=status_code,
        headers=response_headers
    )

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
    # Local only: the API can start downloads and open files, so it must not be
    # reachable from other devices on the network
    def _port_free(p):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            try:
                s.bind(("127.0.0.1", p))
                return True
            except OSError:
                return False
    # Another app may hold 8000; the UI probes 8000-8009 for us (8002 = stream engine)
    wanted = int(os.environ.get("NIGHTFLIX_PORT", "0")) or next(
        (p for p in (8000, 8001, 8003, 8004, 8005, 8006, 8007, 8008, 8009) if _port_free(p)), 8000)
    API_PORT, API_ORIGIN = wanted, f"http://127.0.0.1:{wanted}"
    if wanted != 8000:
        print(f"Port 8000 is busy; NightFlix backend is using port {wanted}")
    uvicorn.run(app, host="127.0.0.1", port=wanted)
