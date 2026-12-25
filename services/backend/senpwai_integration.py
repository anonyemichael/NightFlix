import sys
import os
import json
import shutil
import subprocess
import threading
import time
from pathlib import Path

# Connect to the integrated Dart Movie & Anime Engine
ENGINE_DIR = Path(__file__).parent.parent.parent / "packages" / "download_engine"
if not ENGINE_DIR.exists():
    # Check parent repo level
    ENGINE_DIR = Path(__file__).parent.parent.parent.parent / "packages" / "download_engine"

ENGINE_ENTRY = "bin/movie_downloader.dart"
ENGINE_SNAPSHOT = ENGINE_DIR / "build" / "movie_downloader.dill"
_NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)


def _find_dart_exe():
    """Prefer the SDK's dart.exe over Flutter's dart.bat wrapper: no cmd.exe
    shell per call and no Flutter version checks."""
    found = shutil.which('dart')
    if found and found.lower().endswith('.bat'):
        sdk_exe = Path(found).parent / "cache" / "dart-sdk" / "bin" / "dart.exe"
        if sdk_exe.exists():
            return str(sdk_exe)
    return found or shutil.which('dart.exe')


DART_EXE = _find_dart_exe()
_build_lock = threading.Lock()


def _snapshot_is_fresh():
    if not ENGINE_SNAPSHOT.exists():
        return False
    built = ENGINE_SNAPSHOT.stat().st_mtime
    for sub in ("bin", "lib"):
        for src in (ENGINE_DIR / sub).rglob("*.dart"):
            if src.stat().st_mtime > built:
                return False
    pubspec = ENGINE_DIR / "pubspec.lock"
    return not (pubspec.exists() and pubspec.stat().st_mtime > built)


def build_engine_snapshot():
    """`dart run` recompiles the engine on every call (~25s). Compile it once to a
    kernel snapshot instead. (A native `dart compile exe` binary is blocked by
    Windows Smart App Control because it is unsigned; dart.exe is signed.)"""
    if not DART_EXE or not ENGINE_DIR.exists():
        return False
    with _build_lock:
        if _snapshot_is_fresh():
            return True
        ENGINE_SNAPSHOT.parent.mkdir(exist_ok=True)
        try:
            proc = subprocess.run(
                [DART_EXE, "compile", "kernel", ENGINE_ENTRY, "-o", str(ENGINE_SNAPSHOT)],
                cwd=str(ENGINE_DIR), capture_output=True, text=True, timeout=240,
                creationflags=_NO_WINDOW,
            )
            if proc.returncode != 0:
                print(f"Engine snapshot build failed: {proc.stderr.strip()[:300]}")
                return False
            print("Engine snapshot built.")
            return True
        except Exception as e:
            print(f"Engine snapshot build error: {e}")
            return False


# Build in the background at import so the first search doesn't pay for it
threading.Thread(target=build_engine_snapshot, daemon=True).start()

_results_cache = {}
_results_lock = threading.Lock()
RESULTS_TTL = 30 * 60


def get_senpwai_direct_links(query: str):
    key = query.strip().lower()
    with _results_lock:
        hit = _results_cache.get(key)
        if hit and time.time() - hit[0] < RESULTS_TTL:
            return hit[1]
    result = _search_engine(query)
    if result.get("torrents"):
        with _results_lock:
            if len(_results_cache) > 300:
                _results_cache.clear()
            _results_cache[key] = (time.time(), result)
    return result


def _search_engine(query: str):
    """
    Search anime torrents and direct streams using the integrated
    Dart Movie/Anime Engine (Nyaa, AniList, OmniSave, Internet Archive).
    """
    torrents = []
    if not ENGINE_DIR.exists():
        print(f"Movie download engine not found at {ENGINE_DIR}")
        return {"torrents": []}

    PUBLIC_TRACKERS_QS = (
        "tr=udp%3A//tracker.opentrackr.org%3A1337/announce"
        "&tr=udp%3A//open.stealth.si%3A80/announce"
        "&tr=udp%3A//tracker.torrent.eu.org%3A451/announce"
        "&tr=udp%3A//explodie.org%3A6969/announce"
        "&tr=udp%3A//tracker.openbittorrent.com%3A6969/announce"
    )

    try:
        from concurrent.futures import ThreadPoolExecutor, as_completed

        # Search primary query and also ensure Dubbed releases are fetched
        search_queries = [query]
        q_lower = query.lower()
        if not any(k in q_lower for k in ['dub', 'dual audio', 'english']):
            search_queries.append(f"{query} Dual Audio")
            search_queries.append(f"{query} Dub")

        if not DART_EXE:
            print("Dart SDK not found; skipping engine search")
            return {"torrents": []}
        if _snapshot_is_fresh():
            base_cmd = [DART_EXE, str(ENGINE_SNAPSHOT)]
        else:
            base_cmd = [DART_EXE, "run", ENGINE_ENTRY]

        def run_search(sq):
            # Argument list, no shell: the query can't be interpreted by cmd.exe
            proc = subprocess.run(
                base_cmd + ["json-search", sq],
                cwd=str(ENGINE_DIR),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding='utf-8',
                timeout=45,
                creationflags=_NO_WINDOW,
            )
            if proc.returncode == 0 and proc.stdout.strip():
                try:
                    return json.loads(proc.stdout)
                except Exception:
                    pass
            return []

        all_items = []
        with ThreadPoolExecutor(max_workers=len(search_queries)) as pool:
            futures = [pool.submit(run_search, sq) for sq in search_queries]
            for f in as_completed(futures):
                try:
                    res = f.result()
                    if res:
                        all_items.extend(res)
                except Exception:
                    pass

        seen_keys = set()
        for idx, item in enumerate(all_items):
                    source = item.get('source', '')
                    detail_path = item.get('detailPath', '')
                    title = item.get('title', 'Unknown')
                    info_hash = item.get('id', '')
                    t_lower = title.lower()

                    # Deduplication key
                    dedup_key = info_hash if (info_hash and len(info_hash) >= 10) else f"{source}:{title}"
                    if dedup_key in seen_keys:
                        continue
                    seen_keys.add(dedup_key)
                    
                    # Quality detection (supporting 4K, 1080p, 720p, 480p)
                    quality = "HD"
                    if "2160p" in t_lower or "4k" in t_lower:
                        quality = "4K"
                    elif "1080p" in t_lower:
                        quality = "1080p"
                    elif "720p" in t_lower:
                        quality = "720p"
                    elif "480p" in t_lower or "420p" in t_lower or "576p" in t_lower or "360p" in t_lower:
                        quality = "480p"

                    # Audio Dub vs Sub detection
                    is_dub = any(x in t_lower for x in [
                        'dual audio', 'dual-audio', 'english dub', 'eng dub', 
                        'dubbed', '[dub]', 'english', '[eng]', 'en dub', 'multi-audio'
                    ])
                    audio = "DUB" if is_dub else "SUB"

                    # Season / Episode parsing
                    season = None
                    episode = None
                    import re
                    se_match = re.search(r'S(\d+)E(\d+)', title, re.I) or re.search(r'(\d+)x(\d+)', title)
                    if se_match:
                        season = int(se_match.group(1))
                        episode = int(se_match.group(2))
                    else:
                        ep_match = re.search(r'(?:Episode|\bEP?\b| -)\s*(\d{1,3})\b', title, re.I)
                        if ep_match:
                            episode = int(ep_match.group(1))
                            season = 1

                    # Nyaa releases or archive torrents
                    if source == 'nyaa' or (detail_path and detail_path.endswith('.torrent')):
                        desc = item.get('description', '')
                        size = "Unknown"
                        seeds = "50+"
                        if '|' in desc:
                            parts = desc.split('|')
                            for p in parts:
                                if 'Size:' in p:
                                    size = p.replace('Size:', '').strip()
                                elif 'Seeds:' in p:
                                    seeds = p.replace('Seeds:', '').strip()
                        
                        magnet = detail_path
                        if re.match(r'^[a-fA-F0-9]{40}$', info_hash):
                            import urllib.parse
                            magnet = f"magnet:?xt=urn:btih:{info_hash}&dn={urllib.parse.quote(title)}&{PUBLIC_TRACKERS_QS}"

                        torrents.append({
                            "name": title,
                            "title": title,
                            "quality": quality,
                            "size": size,
                            "seeds": seeds,
                            "peers": "10+",
                            "url": magnet,
                            "magnet": magnet,
                            "infoHash": info_hash if re.match(r'^[a-fA-F0-9]{40}$', info_hash) else None,
                            "season": season,
                            "episode": episode,
                            "source": source,
                            "audio": audio,
                            "isDub": is_dub
                        })
                    # Direct media stream candidates (Archive, Wikimedia, NASA)
                    elif source in ['archive', 'wikimedia', 'nasa'] and detail_path:
                        # Ensure only genuine HTTP/HTTPS direct playable streams
                        stream_url = detail_path
                        if not stream_url.startswith(('http://', 'https://')):
                            if source == 'archive':
                                stream_url = f"https://archive.org/embed/{detail_path}"
                            else:
                                continue

                        torrents.append({
                            "name": title,
                            "title": title,
                            "quality": quality if quality != "HD" else "720p",
                            "size": "Direct Stream",
                            "seeds": "100+",
                            "peers": "100+",
                            "url": stream_url,
                            "magnet": stream_url,
                            "season": season,
                            "episode": episode,
                            "source": source,
                            "audio": audio,
                            "isDub": is_dub
                        })
    except Exception as e:
        print(f"Engine anime search failed: {e}")

    return {"torrents": torrents}
