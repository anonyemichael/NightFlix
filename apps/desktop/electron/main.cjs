const { app, BrowserWindow, ipcMain, shell, session } = require('electron');
const path = require('path');
const os = require('os');
const fs = require('fs');
const https = require('https');
const http = require('http');
const { spawn } = require('child_process');

// ─── FILE LOGGING SYSTEM ─────────────────────────────────────────────
const appDataDir = process.env.APPDATA ? path.join(process.env.APPDATA, 'NightFlix') : path.join(os.homedir(), '.nightflix');
const logsDir = path.join(appDataDir, 'logs');
try { fs.mkdirSync(logsDir, { recursive: true }); } catch (e) {}
const logFilePath = path.join(logsDir, 'nightflix.log');

function writeLog(level, message, extra = null) {
  const ts = new Date().toISOString();
  let text = typeof message === 'object' ? JSON.stringify(message) : String(message);
  if (extra) {
    text += ' ' + (typeof extra === 'object' ? JSON.stringify(extra) : String(extra));
  }
  const line = `[${ts}] [${level}] ${text}\n`;
  try {
    fs.appendFileSync(logFilePath, line, 'utf8');
  } catch (e) {}
  console.log(`[${level}]`, text);
}

const logger = {
  info: (msg, ex) => writeLog('INFO', msg, ex),
  warn: (msg, ex) => writeLog('WARN', msg, ex),
  error: (msg, ex) => writeLog('ERROR', msg, ex),
  getLogPath: () => logFilePath
};

process.on('uncaughtException', (err) => {
  logger.error('Uncaught Exception:', err ? (err.stack || err.message) : err);
});

process.on('unhandledRejection', (reason) => {
  logger.error('Unhandled Promise Rejection:', reason);
});

logger.info('=== NightFlix Desktop App Started ===');
logger.info(`Version: ${app.getVersion()}, Electron: ${process.versions.electron}, Node: ${process.versions.node}`);
logger.info(`Log File: ${logFilePath}`);
logger.info(`Downloads Dir: ${path.join(os.homedir(), 'Downloads', 'NightFlix')}`);


if (process.env.DISABLE_GPU) {
  app.disableHardwareAcceleration();
}

let mainWindow;
let WebTorrent;
let client;
let pyBackendProcess = null;
const downloadsDir = path.join(os.homedir(), 'Downloads', 'NightFlix');

// NightFlix uses the first of these ports that is free; the UI finds it the same way
// (8002 is skipped: the stream engine lives there)
const BACKEND_PORTS = [8000, 8001, 8003, 8004, 8005, 8006, 8007, 8008, 8009];

// Another app on the port (any HTTP server) must not count as our backend
function isNightflix(port) {
  return new Promise(resolve => {
    const req = http.get({ host: '127.0.0.1', port, path: '/api/health', timeout: 1500 }, res => {
      let body = '';
      res.on('data', c => { body += c; });
      res.on('end', () => {
        try { resolve(JSON.parse(body).service === 'nightflix'); } catch { resolve(false); }
      });
    });
    req.on('error', () => resolve(false));
    req.on('timeout', () => { req.destroy(); resolve(false); });
  });
}

function isFree(port) {
  return new Promise(resolve => {
    const srv = require('net').createServer();
    srv.once('error', () => resolve(false));
    srv.listen(port, '127.0.0.1', () => srv.close(() => resolve(true)));
  });
}

async function waitForBackend(port, timeoutMs = 20000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (await isNightflix(port)) return true;
    await new Promise(resolve => setTimeout(resolve, 300));
  }
  return false;
}

async function checkAndStartBackend() {
  for (const port of BACKEND_PORTS) {
    if (await isNightflix(port)) {
      logger.info(`NightFlix backend already running on port ${port}.`);
      return port;
    }
  }
  let port = null;
  for (const candidate of BACKEND_PORTS) {
    if (await isFree(candidate)) { port = candidate; break; }
  }
  if (!port) {
    logger.error('No free port for the NightFlix backend (8000-8009 are all taken).');
    return null;
  }

  logger.warn(`NightFlix backend not running, launching it on port ${port}...`);
  try {
    const rootDir = path.resolve(__dirname, '../../..');
    const backendCwd = app.isPackaged ? path.join(process.resourcesPath, 'backend') : rootDir;
    const backendModule = app.isPackaged ? 'api:app' : 'services.backend.api:app';
    const backendEnv = {
      ...process.env,
      NIGHTFLIX_DATA_DIR: app.getPath('userData'),
      NF_NODE_BINARY: process.execPath,
      NF_ELECTRON_RUN_AS_NODE: '1',
      NF_STREAM_ENGINE_SCRIPT: path.join(app.getAppPath(), 'scripts', 'stream-engine.mjs'),
      NF_NODE_CWD: app.getPath('userData'),
      ...(app.isPackaged ? { NF_ARIA2_BINARY: path.join(process.resourcesPath, 'aria2', 'aria2c.exe') } : {})
    };
    pyBackendProcess = spawn('python', ['-m', 'uvicorn', backendModule, '--host', '127.0.0.1', '--port', String(port)], {
      cwd: backendCwd,
      env: backendEnv,
      detached: false,
      stdio: 'ignore',
      windowsHide: true
    });
    pyBackendProcess.once('error', error => logger.error('Python backend process failed to start:', error.message));
    pyBackendProcess.unref();
    logger.info('Spawned Python backend process with PID: ' + (pyBackendProcess.pid || 'unknown'));
    if (await waitForBackend(port)) {
      logger.info(`NightFlix backend is ready on port ${port}.`);
      return port;
    }
    logger.error(`NightFlix backend did not become healthy on port ${port} within 20 seconds.`);
    return null;
  } catch (error) {
    logger.error('Failed to launch background python process:', error.message);
    return null;
  }
}

function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1240,
    height: 820,
    minWidth: 900,
    minHeight: 600,
    backgroundColor: '#0a0f16',
    icon: path.join(app.getAppPath(), 'dist', 'app_icon.ico'),
    webPreferences: {
      preload: path.join(__dirname, 'preload.cjs'),
      nodeIntegration: false,
      contextIsolation: true,
      webSecurity: false
    },
    autoHideMenuBar: true
  });

  // Check if we are in dev mode (Vite server) or production (built files)
  const isDev = process.env.NODE_ENV === 'development' || !app.isPackaged;
  
  if (isDev) {
    mainWindow.loadURL('http://localhost:5173');
    mainWindow.webContents.openDevTools();
  } else {
    logger.info('Loading production bundle from dist/index.html');
    mainWindow.loadFile(path.join(__dirname, '../dist/index.html'));
  }
}


let wtServer;
let wtPort = 0;


// Electron's file:// origin does not send an HTTP Referer. YouTube rejects
// otherwise valid embeds with player error 153, so identify the official
// NightFlix embedder just as the Android WebView does.
app.whenReady().then(() => {
  session.defaultSession.webRequest.onBeforeSendHeaders(
    { urls: ['https://www.youtube.com/*', 'https://www.youtube-nocookie.com/*'] },
    (details, callback) => {
      const requestHeaders = { ...details.requestHeaders };
      if (details.url.includes('/embed/')) {
        requestHeaders.Referer = 'https://com.nightflix.app/';
        requestHeaders.Origin = 'https://com.nightflix.app';
      }
      callback({ requestHeaders });
    }
  );
});

app.whenReady().then(async () => {
  // Wait for the relocated backend before the UI discovers its API port.
  // Streaming and downloads run in Python (aria2 + the WebTorrent stream engine).
  await checkAndStartBackend();

  createWindow();

  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) {
      createWindow();
    }
  });
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') {
    if (wtServer) {
      wtServer.destroy();
    }
    if (client) {
      client.destroy();
    }
    app.quit();
  }
});

// IPC Handlers for API endpoints

// 1. Search (Cinemeta)
ipcMain.handle('api:search', async (event, query, type, page) => {
  // Simple fetch to strem.io cinemeta
  return new Promise((resolve) => {
    const searchPath = encodeURIComponent(`search=${query}`);
    const url = `https://v3-cinemeta.strem.io/catalog/movie/top/${searchPath}.json`;
    
    https.get(url, { headers: { 'User-Agent': 'Mozilla/5.0' } }, (res) => {
      let data = '';
      res.on('data', chunk => data += chunk);
      res.on('end', () => {
        try {
          const parsed = JSON.parse(data);
          resolve({ results: parsed.metas || [], has_more: false });
        } catch (e) {
          resolve({ results: [], has_more: false });
        }
      });
    }).on('error', () => {
      resolve({ results: [], has_more: false });
    });
  });
});

// 2. Trending
ipcMain.handle('api:trending', async (event, page) => {
  return new Promise((resolve) => {
    https.get('https://v3-cinemeta.strem.io/catalog/movie/top.json', { headers: { 'User-Agent': 'Mozilla/5.0' } }, (res) => {
      let data = '';
      res.on('data', chunk => data += chunk);
      res.on('end', () => {
        try {
          const parsed = JSON.parse(data);
          resolve({ results: parsed.metas || [], has_more: false });
        } catch (e) {
          resolve({ results: [], has_more: false });
        }
      });
    }).on('error', () => {
      resolve({ results: [], has_more: false });
    });
  });
});

// 3. Torrents (Torrentio + YTS fallback)
ipcMain.handle('api:torrents', async (event, imdbId) => {
  return new Promise((resolve) => {
    let torrents = [];
    
    // Step 1: Try Torrentio via Proxy to avoid blocks
    const torrentioUrl = `https://torrentio.strem.fun/stream/movie/${imdbId}.json`;
    const proxyUrl = `https://api.allorigins.win/raw?url=${encodeURIComponent(torrentioUrl)}`;
    
    https.get(proxyUrl, { headers: { 'User-Agent': 'Mozilla/5.0' } }, (res) => {
      let data = '';
      res.on('data', chunk => data += chunk);
      res.on('end', () => {
        try {
          const parsed = JSON.parse(data);
          if (parsed.streams && parsed.streams.length > 0) {
            torrents = parsed.streams.map(stream => {
              let magnet = stream.url;
              if (!magnet && stream.infoHash) {
                magnet = `magnet:?xt=urn:btih:${stream.infoHash}&dn=${encodeURIComponent(stream.title || 'Movie')}&tr=udp://open.demonii.com:1337/announce`;
              }
              
              let quality = "Unknown";
              const titleLower = (stream.title || "").toLowerCase();
              if (titleLower.includes("1080p")) quality = "1080p";
              else if (titleLower.includes("720p")) quality = "720p";
              else if (titleLower.includes("2160p") || titleLower.includes("4k")) quality = "4K";
              
              const sizeMatch = (stream.title || "").match(/([0-9\.]+)\s*(GB|MB)/i);
              const size = sizeMatch ? sizeMatch[0] : "Unknown";
              
              const seedMatch = (stream.title || "").match(/👤\s*(\d+)/);
              const seeds = seedMatch ? parseInt(seedMatch[1]) : "?";
              
              return {
                quality,
                size,
                seeds,
                peers: "?",
                magnet: magnet || ""
              };
            }).filter(t => t.magnet);
          }
        } catch (e) {
          // ignore error
        }
        
        // If Torrentio gave results, return them
        if (torrents.length > 0) {
          resolve({ torrents });
          return;
        }
        
        // Step 2: Fallback to YTS
        fetchYtsFallback();
      });
    }).on('error', () => {
      fetchYtsFallback();
    });
    
    function fetchYtsFallback() {
      https.get(`https://yts.mx/api/v2/list_movies.json?query_term=${imdbId}`, { headers: { 'User-Agent': 'Mozilla/5.0' } }, (res) => {
        let data = '';
        res.on('data', chunk => data += chunk);
        res.on('end', () => {
          try {
            const parsed = JSON.parse(data);
            const movies = parsed.data?.movies;
            if (movies && movies.length > 0) {
              const ytsTorrents = movies[0].torrents.map(t => {
                const title = encodeURIComponent(movies[0].title);
                const magnet = `magnet:?xt=urn:btih:${t.hash}&dn=${title}&tr=udp://open.demonii.com:1337/announce`;
                return {
                  quality: t.quality,
                  size: t.size,
                  seeds: t.seeds,
                  peers: t.peers,
                  magnet: magnet
                };
              });
              resolve({ torrents: ytsTorrents });
            } else {
              resolve({ torrents: [] });
            }
          } catch (e) {
            resolve({ torrents: [] });
          }
        });
      }).on('error', () => resolve({ torrents: [] }));
    }
  });
});

// 4. Download (WebTorrent)
ipcMain.handle('api:download', async (event, magnet) => {
  if (!client) return { status: 'error', message: 'Use the backend /api/download endpoint' };
  return new Promise((resolve) => {
    try {
      client.add(magnet, { path: downloadsDir }, (torrent) => {
        resolve({ status: 'success', gid: torrent.infoHash });
      });
    } catch (e) {
      resolve({ status: 'error', message: e.message });
    }
  });
});

// 5. Get Downloads
ipcMain.handle('api:getDownloads', async () => {
  if (!client) return { downloads: [] };
  
  const downloads = client.torrents.map(t => ({
    gid: t.infoHash,
    name: t.name || 'Fetching Metadata...',
    progress: t.progress * 100,
    downloadSpeed: t.downloadSpeed,
    status: t.done ? 'complete' : (t.paused ? 'paused' : 'active')
  }));
  
  return { downloads };
});


// 6. Stream (WebTorrent)
ipcMain.handle('api:stream', async (event, magnet) => {
  if (!client) return { status: 'error', message: 'Use the backend /api/prepare_stream endpoint' };
  return new Promise((resolve) => {
    try {
      let torrent = client.get(magnet);
      if (torrent && torrent.ready) {
        handleReady(torrent);
      } else if (torrent) {
        torrent.on('ready', () => handleReady(torrent));
      } else {
        torrent = client.add(magnet, { path: downloadsDir }, (t) => {
          handleReady(t);
        });
      }

      function handleReady(t) {
        let maxFile = t.files[0];
        let maxIndex = 0;
        for (let i = 1; i < t.files.length; i++) {
          if (t.files[i].length > maxFile.length) {
            maxFile = t.files[i];
            maxIndex = i;
          }
        }
        
        // Return stream URL using WebTorrent's internal server
        const streamUrl = `http://localhost:${wtPort}/${t.infoHash}/${maxIndex}`;
        resolve({ status: 'success', url: streamUrl, name: maxFile.name });
      }
    } catch (e) {
      resolve({ status: 'error', message: e.message });
    }
  });
});

// 7. Log Management IPC
ipcMain.handle('api:getLogPath', () => {
  return logFilePath;
});

ipcMain.handle('api:openLogs', () => {
  try {
    shell.openPath(logFilePath);
    return { status: 'success', path: logFilePath };
  } catch (err) {
    return { status: 'error', message: err.message };
  }
});
