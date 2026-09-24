const fs = require('fs');
const file = 'C:\\Users\\atubt\\OneDrive\\Desktop\\movie_bot\\web\\frontend\\src\\index.css';
let content = fs.readFileSync(file, 'utf8');

const newStyles = `
/* Details Page Redesign */
.details-page {
  position: fixed;
  top: 0;
  left: 0;
  right: 0;
  bottom: 0;
  background: #0f0f0f;
  z-index: 1000;
  overflow-y: auto;
  overflow-x: hidden;
}

.details-backdrop {
  position: relative;
  width: 100%;
  height: 60vh;
  background-size: cover;
  background-position: center top;
}

.details-backdrop-gradient {
  position: absolute;
  inset: 0;
  background: linear-gradient(to bottom, transparent 30%, #0f0f0f 100%);
}

.details-close-btn {
  position: absolute;
  top: 30px;
  left: 30px;
  background: rgba(20, 20, 20, 0.6);
  backdrop-filter: blur(10px);
  border: 1px solid rgba(255, 255, 255, 0.1);
  color: white;
  width: 50px;
  height: 50px;
  border-radius: 50%;
  cursor: pointer;
  z-index: 10;
  display: flex;
  align-items: center;
  justify-content: center;
  transition: all 0.3s ease;
}
.details-close-btn:hover {
  background: rgba(229, 9, 20, 0.8);
  transform: scale(1.1);
}

.details-content-wrapper {
  padding: 0 5%;
  max-width: 1400px;
  margin: -150px auto 50px auto;
  position: relative;
  z-index: 5;
}

.details-header-layout {
  display: flex;
  gap: 40px;
  align-items: flex-end;
  margin-bottom: 50px;
}

.details-poster-wrap {
  flex-shrink: 0;
}
.details-poster {
  width: 250px;
  border-radius: 12px;
  box-shadow: 0 20px 40px rgba(0, 0, 0, 0.8);
  border: 1px solid rgba(255,255,255,0.1);
}

.details-meta-wrap {
  padding-bottom: 20px;
}
.details-title {
  font-size: 4rem;
  font-weight: 800;
  margin: 0 0 15px 0;
  line-height: 1.1;
  text-shadow: 2px 2px 8px rgba(0,0,0,0.9);
}
.details-badges {
  display: flex;
  gap: 15px;
  align-items: center;
  font-size: 1.1rem;
  margin-bottom: 25px;
  text-shadow: 1px 1px 3px rgba(0,0,0,0.8);
}
.badge-match {
  color: #46d369;
  font-weight: 700;
}
.badge-year, .badge-rating {
  color: #ddd;
}
.badge-genre {
  background: rgba(255,255,255,0.1);
  backdrop-filter: blur(5px);
  padding: 4px 12px;
  border-radius: 20px;
  font-size: 0.9rem;
  border: 1px solid rgba(255,255,255,0.05);
}
.details-plot {
  max-width: 700px;
  font-size: 1.15rem;
  line-height: 1.6;
  color: #ccc;
  text-shadow: 1px 1px 2px rgba(0,0,0,0.8);
}

.details-downloads-section {
  background: rgba(20, 20, 20, 0.7);
  backdrop-filter: blur(20px);
  border: 1px solid rgba(255,255,255,0.05);
  border-radius: 16px;
  padding: 30px;
}

.downloads-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
  margin-bottom: 25px;
  border-bottom: 1px solid rgba(255,255,255,0.1);
  padding-bottom: 15px;
}
.downloads-header h2 {
  margin: 0;
  font-size: 1.5rem;
  font-weight: 600;
}
.source-badge {
  padding: 5px 12px;
  border-radius: 15px;
  font-size: 0.85rem;
  font-weight: bold;
}
.source-badge.cached { background: #1db954; color: black; }
.source-badge.live { background: #e50914; color: white; }

.torrent-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(350px, 1fr));
  gap: 20px;
}

.torrent-card {
  background: rgba(40, 40, 40, 0.4);
  border: 1px solid rgba(255,255,255,0.05);
  border-radius: 12px;
  padding: 20px;
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  transition: all 0.3s ease;
}
.torrent-card:hover {
  background: rgba(60, 60, 60, 0.6);
  transform: translateY(-2px);
  border-color: rgba(229, 9, 20, 0.3);
}

.torrent-title {
  font-weight: 600;
  font-size: 1rem;
  margin-bottom: 15px;
  display: block;
  word-break: break-all;
  color: #eee;
}

.torrent-stats {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
  margin-bottom: 20px;
  align-items: center;
  font-size: 0.85rem;
  color: #aaa;
}

.torrent-actions {
  display: flex;
  gap: 10px;
}

.btn-play-small {
  flex: 1;
  background: var(--accent);
  color: white;
  border: none;
  padding: 10px;
  border-radius: 8px;
  cursor: pointer;
  font-weight: bold;
  display: flex;
  justify-content: center;
  align-items: center;
  gap: 8px;
  transition: all 0.2s;
}
.btn-play-small:hover:not(:disabled) {
  background: #f40612;
  transform: scale(1.02);
}
.btn-play-small:disabled {
  opacity: 0.5;
  cursor: not-allowed;
}
.btn-play-small svg {
  fill: white;
}

.btn-download-small {
  flex: 1;
  background: rgba(255,255,255,0.1);
  color: white;
  border: none;
  padding: 10px;
  border-radius: 8px;
  cursor: pointer;
  font-weight: bold;
  transition: all 0.2s;
}
.btn-download-small:hover {
  background: rgba(255,255,255,0.2);
}

.modern-select {
  background: rgba(40,40,40,0.8);
  border: 1px solid rgba(255,255,255,0.1);
  color: white;
  padding: 10px 15px;
  border-radius: 8px;
  font-size: 1rem;
  cursor: pointer;
  outline: none;
}

/* Video Player Overlay */
.video-player-overlay {
  position: fixed;
  inset: 0;
  background: black;
  z-index: 9999;
  display: flex;
  flex-direction: column;
}
.video-player-header {
  position: absolute;
  top: 0; left: 0; right: 0;
  padding: 20px 30px;
  display: flex;
  align-items: center;
  gap: 20px;
  background: linear-gradient(to bottom, rgba(0,0,0,0.8), transparent);
  z-index: 10;
  opacity: 0;
  transition: opacity 0.3s ease;
}
.video-player-overlay:hover .video-player-header {
  opacity: 1;
}
.video-back-btn {
  background: transparent;
  border: none;
  cursor: pointer;
  padding: 10px;
  border-radius: 50%;
  display: flex;
  align-items: center;
  justify-content: center;
}
.video-back-btn:hover {
  background: rgba(255,255,255,0.1);
}
.video-title {
  font-size: 1.2rem;
  font-weight: 600;
  color: white;
}
.video-player-container {
  flex: 1;
  display: flex;
  align-items: center;
  justify-content: center;
}
.vds-poster {
  object-fit: cover;
  width: 100%;
  height: 100%;
}
vds-media {
  width: 100%;
  height: 100%;
}
`;

if (!content.includes('Details Page Redesign')) {
    content += '\n' + newStyles;
    fs.writeFileSync(file, content, 'utf8');
    console.log('index.css updated');
} else {
    console.log('Styles already applied');
}
