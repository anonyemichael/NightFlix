const { app, BrowserWindow, ipcMain } = require('electron');
const path = require('path');
const os = require('os');
const https = require('https');

app.disableHardwareAcceleration(); // Fix for black screenshots

let mainWindow;
let WebTorrent;
let client;
const downloadsDir = path.join(os.homedir(), 'Downloads', 'MovieBot');

function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1200,
    height: 800,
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
    mainWindow.loadFile(path.join(__dirname, '../dist/index.html'));
  }
}


let wtServer;
let wtPort = 0;

app.whenReady().then(async () => {
  const webtorrentModule = await import('webtorrent');
  WebTorrent = webtorrentModule.default || webtorrentModule;
  client = new WebTorrent();
  
  wtServer = client.createServer();
  wtServer.server.listen(0, () => {
    wtPort = wtServer.server.address().port;
    console.log('WebTorrent HTTP Server listening on port', wtPort);
  });
  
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
