// NightFlix stream engine: plays torrents while they download.
//
// aria2 (used for Downloads) can only prioritise the start and end of a file, so
// seeking into an undownloaded part stalls. WebTorrent fetches whatever byte range
// the player asks for first, so a seek pulls those pieces to the front of the queue.
//
// Started by the Python backend. HTTP API on 127.0.0.1:NF_STREAM_PORT (default 8002):
//   GET /health
//   GET /add?magnet=...&fileIdx=N&name=...   -> start (or reuse) a torrent, returns status
//   GET /status?hash=...                     -> progress / readiness of the chosen file
//   GET /stream/<infoHash>/<fileIndex>       -> Range-capable video stream
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import WebTorrent from 'webtorrent';

const PORT = Number(process.env.NF_STREAM_PORT || 8002);
const CACHE_DIR = process.env.NF_STREAM_CACHE || path.resolve('stream_cache');
const TRACKERS = (process.env.NF_TRACKERS || '').split(',').filter(Boolean);
const PARENT_PID = Number(process.env.NF_PARENT_PID || 0);
// Shared secret from the backend: only it may add torrents. Stream URLs need the
// info hash, which other pages don't know, so <video> can load them directly.
const TOKEN = process.env.NF_ENGINE_TOKEN || '';
const IDLE_MS = 10 * 60 * 1000;            // drop torrents nobody has streamed for 10 min
const CACHE_LIMIT = 8 * 1024 ** 3;         // match Android's 8 GB private stream cache
const HEAD_BYTES = 1 * 1024 * 1024;         // match Android's 1 MB playback startup threshold
const READ_AHEAD_BYTES = 24 * 1024 * 1024;  // match Android's 24 MB sliding read-ahead window
const VIDEO_EXT = /\.(mkv|mp4|webm|avi|m4v|mov|ts)$/i;
const MIME = { '.mp4': 'video/mp4', '.m4v': 'video/mp4', '.mov': 'video/mp4', '.webm': 'video/webm', '.mkv': 'video/x-matroska', '.ts': 'video/mp2t', '.avi': 'video/x-msvideo' };

fs.mkdirSync(CACHE_DIR, { recursive: true });

const entries = new Map(); // infoHash -> { torrent, fileIndex, wantIdx, wantName, lastUsed, streams }

// Created at startup so the DHT is already warm when the first stream starts:
// a cold client took ~100s to buffer, a warm one ~16s.
// Desktop can use more swarm connections than Android, but scale to the
// laptop's logical CPU count and keep a hard ceiling for stability.
const LOGICAL_CPUS = Math.max(2, os.cpus()?.length || 4);
const ADAPTIVE_PEER_LIMIT = Math.max(300, Math.min(600, LOGICAL_CPUS * 50));
const client = new WebTorrent({ maxConns: ADAPTIVE_PEER_LIMIT });
console.log(`[engine] adaptive peer limit: ${ADAPTIVE_PEER_LIMIT} (${LOGICAL_CPUS} logical CPUs)`);
client.on('error', (err) => console.error('[engine] client error:', err.message));
const getClient = () => client;

const hashOf = (magnet) => (magnet.match(/btih:([a-fA-F0-9]{40}|[a-zA-Z2-7]{32})/) || [])[1]?.toLowerCase();

function pickFile(entry) {
  const { torrent, wantIdx, wantName } = entry;
  const files = torrent.files;
  let idx = Number.isInteger(wantIdx) && files[wantIdx] ? wantIdx : -1;
  if (idx < 0 && wantName) {
    const clean = (s) => s.toLowerCase().replace(/[^a-z0-9]/g, '');
    const target = clean(wantName);
    idx = files.findIndex((f) => clean(f.name) === target || clean(f.name).includes(target));
  }
  if (idx < 0) {
    let best = -1;
    files.forEach((f, i) => {
      if (VIDEO_EXT.test(f.name) && (best < 0 || f.length > files[best].length)) best = i;
    });
    idx = best >= 0 ? best : 0;
  }
  return idx;
}

function prioritizeReadAhead(torrent, file, byteOffset) {
  if (!torrent.pieceLength || !file.length) return;
  const fileStart = file.offset;
  const fileEnd = file.offset + file.length - 1;
  const start = Math.max(fileStart, Math.min(fileEnd, fileStart + byteOffset));
  const end = Math.min(fileEnd, start + READ_AHEAD_BYTES - 1);
  const firstPiece = Math.floor(start / torrent.pieceLength);
  const lastPiece = Math.floor(end / torrent.pieceLength);
  torrent.critical(firstPiece, lastPiece);
}

function onReady(entry) {
  const { torrent } = entry;
  entry.fileIndex = pickFile(entry);
  // Only fetch the episode being watched, not the whole season pack
  torrent.deselect(0, torrent.pieces.length - 1);
  torrent.files.forEach((f) => f.deselect());
  const file = torrent.files[entry.fileIndex];
  file.select();
  // Start and end first: containers keep their index at one of the two
  const p0 = Math.floor(file.offset / torrent.pieceLength);
  const pN = Math.floor((file.offset + file.length - 1) / torrent.pieceLength);
  const headPieces = Math.ceil(HEAD_BYTES / torrent.pieceLength);
  torrent.critical(p0, Math.min(pN, p0 + headPieces));
  torrent.critical(Math.max(p0, pN - 1), pN);
  prioritizeReadAhead(torrent, file, 0);
  console.log(`[engine] ready ${torrent.infoHash} -> ${file.name}`);
}

function addTorrent(magnet, wantIdx, wantName) {
  const hash = hashOf(magnet);
  if (!hash) throw new Error('Not a magnet link');
  let entry = entries.get(hash);
  if (entry) {
    entry.lastUsed = Date.now();
    return entry;
  }
  entry = { torrent: null, fileIndex: -1, wantIdx, wantName, lastUsed: Date.now(), streams: 0, error: null };
  entries.set(hash, entry);
  const torrent = getClient().add(magnet, { path: CACHE_DIR, announce: TRACKERS });
  entry.torrent = torrent;
  torrent.on('ready', () => onReady(entry));
  torrent.on('error', (err) => { entry.error = err.message; console.error('[engine] torrent error:', err.message); });
  return entry;
}

function headReady(torrent, file) {
  const len = Math.min(HEAD_BYTES, file.length);
  const first = Math.floor(file.offset / torrent.pieceLength);
  const last = Math.floor((file.offset + len - 1) / torrent.pieceLength);
  for (let i = first; i <= last; i++) if (!torrent.bitfield.get(i)) return false;
  return true;
}

function statusOf(hash) {
  const entry = entries.get(hash);
  if (!entry) return { state: 'unknown' };
  const { torrent } = entry;
  if (entry.error) return { state: 'error', error: entry.error };
  const base = { state: 'metadata', infoHash: hash, peers: torrent.numPeers, speed: torrent.downloadSpeed };
  if (!torrent.ready || entry.fileIndex < 0) return base;
  const file = torrent.files[entry.fileIndex];
  return {
    ...base,
    state: 'ready',
    name: file.name,
    fileIndex: entry.fileIndex,
    length: file.length,
    downloaded: file.downloaded,
    progress: file.length ? file.downloaded / file.length : 0,
    headReady: headReady(torrent, file),
    url: `http://127.0.0.1:${PORT}/stream/${hash}/${entry.fileIndex}`,
  };
}

function serveStream(req, res, hash, index) {
  const entry = entries.get(hash);
  const file = entry?.torrent?.ready ? entry.torrent.files[index] : null;
  if (!file) {
    res.writeHead(404).end();
    return;
  }
  entry.lastUsed = Date.now();
  const size = file.length;
  const headers = {
    'Accept-Ranges': 'bytes',
    'Content-Type': MIME[path.extname(file.name).toLowerCase()] || 'application/octet-stream',
  };
  let start = 0;
  let end = size - 1;
  let status = 200;
  const m = /^bytes=(\d*)-(\d*)/.exec(req.headers.range || '');
  if (m) {
    if (m[1]) {
      start = Number(m[1]);
      if (m[2]) end = Math.min(Number(m[2]), size - 1);
    } else if (m[2]) {
      start = Math.max(0, size - Number(m[2]));
    }
    if (start >= size || start > end) {
      res.writeHead(416, { ...headers, 'Content-Range': `bytes */${size}` }).end();
      return;
    }
    status = 206;
    headers['Content-Range'] = `bytes ${start}-${end}/${size}`;
  }
  headers['Content-Length'] = String(end - start + 1);
  res.writeHead(status, headers);
  if (req.method === 'HEAD') {
    res.end();
    return;
  }
  // Keep a 24 MB window ahead of the current read/seek, matching Android's
  // parallel read-ahead behavior while createReadStream prioritizes exact bytes.
  prioritizeReadAhead(entry.torrent, file, start);
  entry.streams++;
  const stream = file.createReadStream({ start, end });
  const done = () => {
    entry.streams = Math.max(0, entry.streams - 1);
    entry.lastUsed = Date.now();
    stream.destroy();
  };
  res.on('close', done);
  stream.on('error', () => res.destroy());
  stream.pipe(res);
}

function json(res, code, body) {
  res.writeHead(code, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(body));
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://127.0.0.1:${PORT}`);
  try {
    if (url.pathname === '/health') {
      return json(res, 200, { ok: true, torrents: entries.size });
    }
    if ((url.pathname === '/add' || url.pathname === '/status') && TOKEN && url.searchParams.get('token') !== TOKEN) {
      return json(res, 403, { error: 'forbidden' });
    }
    if (url.pathname === '/add') {
      const magnet = url.searchParams.get('magnet') || '';
      const idxRaw = url.searchParams.get('fileIdx');
      const wantIdx = idxRaw === null || idxRaw === '' ? null : Number(idxRaw);
      const entry = addTorrent(magnet, Number.isInteger(wantIdx) ? wantIdx : null, url.searchParams.get('name'));
      return json(res, 200, statusOf(entry.torrent.infoHash || hashOf(magnet)));
    }
    if (url.pathname === '/status') {
      return json(res, 200, statusOf((url.searchParams.get('hash') || '').toLowerCase()));
    }
    const sm = /^\/stream\/([a-f0-9]{40})\/(\d+)/i.exec(url.pathname);
    if (sm) return serveStream(req, res, sm[1].toLowerCase(), Number(sm[2]));
    json(res, 404, { error: 'not found' });
  } catch (err) {
    json(res, 400, { error: err.message });
  }
});

// Housekeeping: drop idle torrents, keep the cache bounded, exit with the backend.
function dirSize(p) {
  let total = 0;
  for (const d of fs.readdirSync(p, { withFileTypes: true })) {
    const full = path.join(p, d.name);
    total += d.isDirectory() ? dirSize(full) : fs.statSync(full).size;
  }
  return total;
}

setInterval(() => {
  const now = Date.now();
  for (const [hash, entry] of entries) {
    if (entry.streams === 0 && now - entry.lastUsed > IDLE_MS) {
      entries.delete(hash);
      entry.torrent.destroy();
      console.log(`[engine] idle, dropped ${hash}`);
    }
  }
  try {
    const active = new Set([...entries.values()].map((e) => e.torrent?.name).filter(Boolean));
    const items = fs.readdirSync(CACHE_DIR)
      .filter((n) => !active.has(n))
      .map((n) => {
        const full = path.join(CACHE_DIR, n);
        const st = fs.statSync(full);
        return { full, mtime: st.mtimeMs, size: st.isDirectory() ? dirSize(full) : st.size };
      })
      .sort((a, b) => a.mtime - b.mtime);
    let total = items.reduce((s, i) => s + i.size, 0);
    for (const item of items) {
      if (total <= CACHE_LIMIT) break;
      fs.rmSync(item.full, { recursive: true, force: true });
      total -= item.size;
    }
  } catch (err) {
    console.error('[engine] cache prune failed:', err.message);
  }
}, 60 * 1000).unref();

if (PARENT_PID) {
  setInterval(() => {
    try {
      process.kill(PARENT_PID, 0);
    } catch {
      process.exit(0);
    }
  }, 5000).unref();
}

server.on('error', (err) => {
  console.error('[engine] server error:', err.message);
  process.exit(1);
});
server.listen(PORT, '127.0.0.1', () => console.log(`[engine] listening on ${PORT}, cache ${CACHE_DIR}`));
