import re

with open("index.html", "r", encoding="utf-8") as f:
    content = f.read()

# 1. Update Constants
content = content.replace("const API_URL = '/api';", "const API_URL = 'http://150.230.115.216:3000/api';")
content = content.replace("const CINEMETA_CATALOG = '/api/proxy/cinemeta';", "const CINEMETA_CATALOG = 'https://v3-cinemeta.strem.io/catalog';")

# 2. Update ApiCache to fetch directly
content = content.replace(
    "const targetUrl = url.startsWith('http') ? url : `${API_URL}/proxy/cinemeta${url.replace(CINEMETA_CATALOG, '')}`;",
    "const targetUrl = url;"
)

# 3. Update handleDownload
download_func = """const handleDownload = async (torrent) => {
          try {
            if (window.electronAPI) {
                await window.electronAPI.download(torrent.magnet);
            } else {
                await fetch(`${API_URL}/download`, {
                  method: 'POST',
                  headers: { 'Content-Type': 'application/json' },
                  body: JSON.stringify({
                    magnet: torrent.magnet,
                    name: torrent.name,
                    year: torrent.year,
                    size: torrent.size,
                    infohash: torrent.infohash
                  })
                });
            }
            showToast(`Started downloading: ${torrent.name}`);
            setActiveTab('downloads');
            window.scrollTo(0, 0);
          } catch (e) {
            console.error(e);
            showToast("Failed to start download.");
          }
        };"""

content = re.sub(
    r"const handleDownload = async \(torrent\) => \{.*?showToast\(\"Failed to start download\.\"\);\s*\}\s*\};",
    download_func,
    content,
    flags=re.DOTALL
)

# 4. Update fetchDownloads
fetch_downloads_func = """const fetchDownloads = async () => {
          try {
            if (window.electronAPI) {
                const data = await window.electronAPI.getDownloads();
                setDownloads(data.downloads || []);
            } else {
                const res = await fetch(`${API_URL}/downloads`);
                const data = await res.json();
                setDownloads(data.downloads || []);
            }
          } catch (e) { console.error(e); }
        };"""

content = re.sub(
    r"const fetchDownloads = async \(\) => \{.*?catch \(e\) \{ console\.error\(e\); \}\s*\};",
    fetch_downloads_func,
    content,
    flags=re.DOTALL
)

# 5. Replace entire style tag to inject Liquid Glass CSS
glass_css = """    <style>
      :root { 
          font-family: 'Inter', system-ui, sans-serif; 
          line-height: 1.5; 
          color: #fff; 
          background: #0f172a; 
          --accent: #00f2fe; 
          --accent-hover: #4facfe;
          --glass-bg: rgba(255, 255, 255, 0.05);
          --glass-border: rgba(255, 255, 255, 0.1);
          --glass-blur: blur(16px);
          --glass-shadow: 0 8px 32px 0 rgba(0, 0, 0, 0.37);
      }
      body { 
          margin: 0; padding: 0; min-height: 100vh; overflow-x: hidden; 
          background: linear-gradient(-45deg, #0f172a, #1e1b4b, #0f172a, #312e81);
          background-size: 400% 400%;
          animation: gradientBG 15s ease infinite;
      }
      @keyframes gradientBG {
          0% { background-position: 0% 50%; }
          50% { background-position: 100% 50%; }
          100% { background-position: 0% 50%; }
      }
      ::-webkit-scrollbar { width: 8px; height: 8px; }
      ::-webkit-scrollbar-track { background: transparent; }
      ::-webkit-scrollbar-thumb { background: rgba(255,255,255,0.2); border-radius: 4px; }
      ::-webkit-scrollbar-thumb:hover { background: rgba(255,255,255,0.4); }

      #root { display: flex; flex-direction: column; min-height: 100vh; }
      nav { 
          position: fixed; top: 0; width: 100%; box-sizing: border-box; z-index: 1000; 
          display: flex; justify-content: space-between; align-items: center; 
          padding: 0.8rem 4%; height: 75px; 
          background: transparent; transition: all 0.4s ease; 
      }
      nav.scrolled { 
          background: rgba(15, 23, 42, 0.6); 
          backdrop-filter: var(--glass-blur); 
          -webkit-backdrop-filter: var(--glass-blur);
          border-bottom: 1px solid var(--glass-border);
          box-shadow: var(--glass-shadow);
      }
      .nav-left { display: flex; align-items: center; gap: 40px; }
      .logo { 
          font-family: 'Bebas Neue', cursive; font-size: 2.4rem; 
          background: linear-gradient(45deg, #00f2fe, #4facfe);
          -webkit-background-clip: text;
          -webkit-text-fill-color: transparent;
          cursor: pointer; letter-spacing: 2px; line-height: 1; 
          filter: drop-shadow(0 2px 4px rgba(0,242,254,0.3));
      }
      .nav-links { display: flex; gap: 10px; }
      .nav-links button { 
          background: transparent; border: 1px solid transparent; color: rgba(255,255,255,0.7); 
          font-size: 0.95rem; font-weight: 500; cursor: pointer; padding: 8px 16px; 
          border-radius: 12px; transition: all 0.3s; display: flex; align-items: center; gap: 8px; 
      }
      .nav-links button:hover { 
          background: var(--glass-bg); 
          border: 1px solid var(--glass-border);
          color: #fff; 
          transform: translateY(-2px);
      }
      .nav-links button.active { 
          background: rgba(255,255,255,0.1); 
          border: 1px solid var(--glass-border);
          color: #fff; font-weight: 600; 
          box-shadow: 0 4px 15px rgba(0,0,0,0.1);
      }
      .search-container { 
          display: flex; align-items: center; 
          background: rgba(0,0,0,0.2); 
          backdrop-filter: blur(10px);
          -webkit-backdrop-filter: blur(10px);
          border: 1px solid var(--glass-border); 
          border-radius: 20px; padding: 6px 15px; 
          transition: all 0.3s cubic-bezier(0.4, 0, 0.2, 1); gap: 8px; 
          box-shadow: 0 4px 15px rgba(0,0,0,0.1);
      }
      .search-container:focus-within { 
          border-color: rgba(255,255,255,0.5); 
          background: rgba(0,0,0,0.4); 
          box-shadow: 0 0 20px rgba(0, 242, 254, 0.2);
          transform: translateY(-1px);
      }
      .search-container input { background: none; border: none; color: white; outline: none; padding: 6px 4px; width: 180px; font-size: 0.95rem; }
      .search-container input::placeholder { color: rgba(255,255,255,0.5); }
      .search-container select { 
          background: transparent; color: rgba(255,255,255,0.9); border: none; outline: none; cursor: pointer; 
          font-size: 0.9rem; border-left: 1px solid rgba(255,255,255,0.2); padding-left: 10px; 
      }
      .search-container select option { background: #1e293b; color: white; }
      
      .hero { position: relative; width: 100%; height: 85vh; background-size: cover; background-position: top center; background-repeat: no-repeat; display: flex; align-items: center; padding-left: 4%; transition: background-image 0.5s ease; }
      .hero-vignette { 
          position: absolute; top: 0; left: 0; right: 0; bottom: 0; 
          background: linear-gradient(77deg, rgba(15,23,42,0.9) 0%, rgba(15,23,42,0.4) 50%, transparent 100%), 
                      linear-gradient(180deg, transparent 0%, rgba(15,23,42,0.4) 70%, #0f172a 100%); 
          pointer-events: none; 
      }
      .hero-content { position: relative; z-index: 10; max-width: 650px; margin-top: 50px; }
      .hero-title { font-size: 4.5rem; font-weight: 800; margin: 0 0 15px 0; line-height: 1.1; text-shadow: 0 10px 30px rgba(0,0,0,0.8); }
      .hero-meta { display: flex; gap: 15px; align-items: center; font-size: 1.05rem; color: rgba(255,255,255,0.8); margin-bottom: 25px; font-weight: 500; }
      .hero-desc { font-size: 1.15rem; line-height: 1.6; color: rgba(255,255,255,0.9); margin-bottom: 35px; text-shadow: 0 2px 10px rgba(0,0,0,0.5); display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; }
      .btn-play { 
          background: linear-gradient(135deg, var(--accent), var(--accent-hover)); 
          color: #fff; border: none; border-radius: 25px; padding: 12px 30px; 
          font-size: 1.1rem; font-weight: 600; cursor: pointer; display: flex; align-items: center; gap: 10px; 
          transition: all 0.3s; box-shadow: 0 10px 20px rgba(0, 242, 254, 0.3);
      }
      .btn-play:hover { transform: translateY(-3px); box-shadow: 0 15px 25px rgba(0, 242, 254, 0.4); }
      .btn-more { 
          background: rgba(255,255,255,0.1); backdrop-filter: blur(10px);
          color: white; border: 1px solid rgba(255,255,255,0.2); border-radius: 25px; 
          padding: 12px 30px; font-size: 1.1rem; font-weight: 600; cursor: pointer; 
          display: flex; align-items: center; gap: 10px; transition: all 0.3s; 
      }
      .btn-more:hover { background: rgba(255,255,255,0.2); transform: translateY(-3px); }

      main { padding: 0 0 2rem; flex: 1; position: relative; z-index: 20; }
      .home-main { margin-top: -120px; }
      h2.row-title { font-size: 1.5rem; margin: 0 0 15px 4%; font-weight: 600; color: #fff; z-index: 10; position: relative; text-shadow: 0 2px 10px rgba(0,0,0,0.5); }
      
      .movie-row-container { position: relative; margin-bottom: 3.5rem; }
      .movie-row { display: flex; gap: 15px; padding: 15px 4%; overflow-x: auto; overflow-y: hidden; scroll-behavior: smooth; }
      .movie-row::-webkit-scrollbar { display: none; }
      .movie-row { -ms-overflow-style: none; scrollbar-width: none; padding-bottom: 25px; }
      
      .movie-card { 
          flex: 0 0 calc(100% / 6 - 15px); position: relative; border-radius: 12px; overflow: hidden; cursor: pointer; 
          background: rgba(255,255,255,0.02); backdrop-filter: blur(5px);
          border: 1px solid rgba(255,255,255,0.05);
          aspect-ratio: 2/3; display: flex; flex-direction: column; 
          transition: all 0.4s cubic-bezier(0.175, 0.885, 0.32, 1.275); 
          min-width: 160px; max-width: 250px; 
          box-shadow: 0 10px 20px rgba(0,0,0,0.2);
      }
      .movie-card:hover { 
          transform: scale(1.08) translateY(-10px); z-index: 10; 
          box-shadow: 0 20px 40px rgba(0,0,0,0.5), 0 0 20px rgba(0, 242, 254, 0.2);
          border-color: rgba(255,255,255,0.2);
      }
      .poster { width: 100%; height: 100%; object-fit: cover; opacity: 0; transition: opacity 0.5s ease; }
      .poster.loaded { opacity: 1; }
      .skeleton-poster { 
          width: 100%; height: 100%; 
          background: linear-gradient(90deg, rgba(255,255,255,0.02) 25%, rgba(255,255,255,0.05) 50%, rgba(255,255,255,0.02) 75%); 
          background-size: 200% 100%; animation: loading 1.5s infinite; position: absolute; top: 0; left: 0; z-index: 1; 
      }
      
      .modal-overlay { 
          position: fixed; top: 0; left: 0; right: 0; bottom: 0; 
          background: rgba(15,23,42,0.8); display: flex; align-items: center; justify-content: center; 
          z-index: 2000; backdrop-filter: blur(15px); -webkit-backdrop-filter: blur(15px);
          animation: fadeIn 0.3s ease-out;
      }
      @keyframes fadeIn { from { opacity: 0; } to { opacity: 1; } }
      .modal-content { 
          display: flex; width: 900px; max-width: 95vw; 
          background: rgba(30, 41, 59, 0.7); 
          backdrop-filter: blur(20px); -webkit-backdrop-filter: blur(20px);
          border: 1px solid rgba(255,255,255,0.1);
          border-radius: 20px; overflow: hidden; 
          box-shadow: 0 30px 60px rgba(0,0,0,0.6), inset 0 0 0 1px rgba(255,255,255,0.05); 
          position: relative; max-height: 90vh; 
          animation: slideUpModal 0.4s cubic-bezier(0.175, 0.885, 0.32, 1.275);
      }
      @keyframes slideUpModal { from { transform: translateY(50px) scale(0.95); opacity: 0; } to { transform: translateY(0) scale(1); opacity: 1; } }
      .modal-close { 
          position: absolute; top: 20px; right: 20px; 
          background: rgba(255,255,255,0.1); border-radius: 50%; border: 1px solid rgba(255,255,255,0.1); 
          color: #fff; width: 40px; height: 40px; font-size: 1.5rem; cursor: pointer; z-index: 10; 
          transition: all 0.3s; display: flex; align-items: center; justify-content: center; 
          backdrop-filter: blur(5px);
      }
      .modal-close:hover { background: rgba(255,255,255,0.2); transform: rotate(90deg); }
      .modal-poster-wrap { width: 340px; position: relative; flex-shrink: 0; }
      .modal-poster { width: 100%; height: 100%; object-fit: cover; }
      .modal-poster-vignette { position: absolute; inset: 0; background: linear-gradient(to right, transparent 80%, rgba(30,41,59,0.7) 100%); }
      .modal-details { padding: 3rem; flex: 1; display: flex; flex-direction: column; overflow-y: auto; }
      
      .torrent-item, .download-item { 
          background: rgba(255,255,255,0.03); 
          backdrop-filter: blur(10px);
          border: 1px solid rgba(255,255,255,0.05);
          padding: 15px 20px; border-radius: 12px; display: flex; justify-content: space-between; align-items: center; 
          transition: all 0.3s;
      }
      .torrent-item:hover, .download-item:hover { 
          background: rgba(255,255,255,0.08); 
          transform: translateY(-2px);
          box-shadow: 0 10px 20px rgba(0,0,0,0.2);
          border-color: rgba(255,255,255,0.1);
      }
      .badge { border: 1px solid rgba(255,255,255,0.2); background: rgba(255,255,255,0.05); color: #ddd; padding: 4px 8px; border-radius: 6px; font-size: 0.75rem; font-weight: 600; backdrop-filter: blur(5px); }
      .badge.green { color: #00f2fe; border-color: rgba(0,242,254,0.3); background: rgba(0,242,254,0.1); }
      
      .btn-play-small { 
          background: linear-gradient(135deg, var(--accent), var(--accent-hover)); 
          color: #fff; border: none; border-radius: 8px; padding: 8px 16px; 
          font-size: 0.9rem; font-weight: 600; cursor: pointer; display: flex; align-items: center; gap: 8px; 
          transition: all 0.3s; box-shadow: 0 4px 10px rgba(0,242,254,0.2);
      }
      .btn-play-small:hover { transform: translateY(-2px); box-shadow: 0 6px 15px rgba(0,242,254,0.4); }

      .modal-title { font-size: 2.2rem; margin: 0 0 0.5rem 0; font-weight: 800; line-height: 1.1; }
      .modal-meta { color: #aaa; margin-bottom: 1.5rem; font-size: 0.95rem; display: flex; gap: 15px; align-items: center; }
      .modal-plot { font-size: 1.05rem; color: #ccc; margin-bottom: 2rem; line-height: 1.6; font-weight: 400; }
      
      .torrent-list { display: flex; flex-direction: column; gap: 10px; margin-top: auto; }
      .torrent-info { display: flex; flex-direction: column; gap: 4px; }
      .torrent-title { font-weight: 600; font-size: 0.95rem; }
      .torrent-stats { font-size: 0.8rem; color: #aaa; display: flex; gap: 15px; }
      
      .downloads-list { display: flex; flex-direction: column; gap: 1rem; padding: 0 4%; }
      .dl-info { flex: 1; }
      .dl-header { display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px; }
      .dl-name { font-weight: 600; margin: 0; font-size: 1.1rem; }
      .dl-stats { font-size: 0.9rem; color: #aaa; display: flex; gap: 20px; }
      .progress-bar-bg { width: 250px; height: 6px; background: rgba(255,255,255,0.1); border-radius: 3px; overflow: hidden; margin-left: 20px; }
      .progress-bar-fill { height: 100%; background: linear-gradient(90deg, var(--accent), var(--accent-hover)); transition: width 1s ease; }
      
      .spinner { width: 40px; height: 40px; border: 3px solid rgba(255,255,255,0.1); border-top-color: var(--accent); border-radius: 50%; animation: spin 1s linear infinite; margin: 50px auto; }
      .small-spinner { 
          width: 24px; height: 24px; border: 3px dashed var(--accent); 
          border-radius: 50%; animation: spin 2s linear infinite, pulseGlow 1.5s ease-in-out infinite alternate; 
          box-shadow: 0 0 10px var(--accent);
      }
      @keyframes spin { 100% { transform: rotate(360deg); } }
      @keyframes pulseGlow { from { box-shadow: 0 0 5px var(--accent); } to { box-shadow: 0 0 20px var(--accent); } }
      
      .movie-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(180px, 1fr)); gap: 15px; padding: 0 4%; margin-bottom: 3rem; }
      
      .toast-notification {
          position: fixed;
          bottom: 30px;
          right: 30px;
          background: rgba(0, 242, 254, 0.2);
          backdrop-filter: blur(10px);
          border: 1px solid rgba(0, 242, 254, 0.4);
          color: white;
          padding: 12px 24px;
          border-radius: 8px;
          font-weight: 600;
          box-shadow: 0 5px 15px rgba(0,0,0,0.5);
          z-index: 3000;
          animation: slideUp 0.3s ease-out;
      }
      @keyframes slideUp { from { transform: translateY(100px); opacity: 0; } to { transform: translateY(0); opacity: 1; } }
    </style>"""

content = re.sub(
    r"<style>.*?</style>",
    glass_css,
    content,
    flags=re.DOTALL
)

with open("index.html", "w", encoding="utf-8") as f:
    f.write(content)
