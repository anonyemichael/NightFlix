const fs = require('fs');
const path = require('path');
const file = 'C:\\Users\\atubt\\OneDrive\\Desktop\\movie_bot\\web\\frontend\\electron\\main.cjs';

let content = fs.readFileSync(file, 'utf8');

const setupReplacement = `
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
  
  createWindow();`;

content = content.replace(`app.whenReady().then(async () => {
  const webtorrentModule = await import('webtorrent');
  WebTorrent = webtorrentModule.default || webtorrentModule;
  client = new WebTorrent();
  
  createWindow();`, setupReplacement);

const newIpcHandlers = `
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
        const streamUrl = \`http://localhost:\${wtPort}/\${t.infoHash}/\${maxIndex}\`;
        resolve({ status: 'success', url: streamUrl, name: maxFile.name });
      }
    } catch (e) {
      resolve({ status: 'error', message: e.message });
    }
  });
});
`;

if (!content.includes('api:stream')) {
    content += '\n' + newIpcHandlers;
}

// Ensure server is closed
content = content.replace(`    if (client) {
      client.destroy();
    }`, `    if (wtServer) {
      wtServer.destroy();
    }
    if (client) {
      client.destroy();
    }`);

fs.writeFileSync(file, content, 'utf8');
console.log('main.cjs patched for streaming.');
