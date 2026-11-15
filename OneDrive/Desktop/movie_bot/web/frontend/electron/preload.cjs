const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('electronAPI', {
  search: (query, type, page) => ipcRenderer.invoke('api:search', query, type, page),
  trending: (page) => ipcRenderer.invoke('api:trending', page),
  torrents: (imdbId) => ipcRenderer.invoke('api:torrents', imdbId),
  download: (magnet) => ipcRenderer.invoke('api:download', magnet),
  getDownloads: () => ipcRenderer.invoke('api:getDownloads'),
  stream: (magnet) => ipcRenderer.invoke('api:stream', magnet),
  openLogs: () => ipcRenderer.invoke('api:openLogs'),
  getLogPath: () => ipcRenderer.invoke('api:getLogPath')
});
