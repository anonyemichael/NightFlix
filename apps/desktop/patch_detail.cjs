const fs = require('fs');
const file = 'C:\\Users\\atubt\\OneDrive\\Desktop\\movie_bot\\web\\frontend\\src\\App.jsx';
let content = fs.readFileSync(file, 'utf8');

// 1. Add import for VideoPlayer
if (!content.includes('import { VideoPlayer }')) {
    content = content.replace('import React', 'import React\nimport { VideoPlayer } from "./VideoPlayer";');
}

// 2. Replace DetailsPage completely
const oldDetailsStart = 'const DetailsPage = ({ movie, onClose, onDownload }) => {';
const oldDetailsEndStr = '</div>\n          </div>\n        );\n      };'; // We need to be careful

// We'll use a regex to find DetailsPage up to the next component (App)
const detailsRegex = /const DetailsPage = \(\{ movie, onClose, onDownload \}\) => \{[\s\S]*?return \([\s\S]*?<\//; // fuzzy, better to do index based

const startIndex = content.indexOf('const DetailsPage = ({ movie, onClose, onDownload }) => {');
const endIndex = content.indexOf('function App() {');

if (startIndex > -1 && endIndex > -1) {
    const newDetailsPage = `
      const DetailsPage = ({ movie, onClose, onDownload }) => {
        const [results, setResults] = React.useState(null);
        const [searching, setSearching] = React.useState(true);
        const [searchSource, setSearchSource] = React.useState('');
        const [streamUrl, setStreamUrl] = React.useState(null);
        const [streamLoading, setStreamLoading] = React.useState(false);

        // Series states
        const [selectedSeason, setSelectedSeason] = React.useState("1");
        const [selectedEpisode, setSelectedEpisode] = React.useState(null);
        const [audioFilter, setAudioFilter] = React.useState("All");

        React.useEffect(() => {
            const movieName = movie.name || '';
            const movieYear = movie.year || movie.releaseInfo || '';
            window.scrollTo(0, 0);

            const doSearch = (name, year, isRetry = false) => {
                setSearching(true);
                if (window.electronAPI && movie.id && movie.id.startsWith('tt')) {
                    window.electronAPI.torrents(movie.id)
                        .then(data => {
                            setResults({ type: 'movie', qualities: data.torrents || [] });
                            setSearchSource('local');
                            setSearching(false);
                        })
                        .catch(() => {
                            setResults(null);
                            setSearching(false);
                        });
                    return;
                }
                
                let url = '';
                if (movie.id && movie.id.startsWith('tt')) {
                    url = \`\${getApiUrl()}/searchMovie?imdb_id=\${movie.id}\`;
                } else {
                    url = \`\${getApiUrl()}/searchAnime?query=\${encodeURIComponent(name)}\`;
                }

                fetch(url)
                    .then(res => res.json())
                    .then(data => {
                        setResults({ type: 'movie', qualities: data.torrents || [] });
                        setSearchSource('live');
                        setSearching(false);
                    })
                    .catch(() => {
                        setResults(null);
                        setSearching(false);
                    });
            };
            doSearch(movieName, movieYear);
        }, [movie]);

        const handlePlay = (torrent) => {
            if (!window.electronAPI) {
                alert("Streaming is only available in the desktop app.");
                return;
            }
            setStreamLoading(true);
            window.electronAPI.stream(torrent.magnet).then(res => {
                setStreamLoading(false);
                if (res.status === 'success') {
                    setStreamUrl(res.url);
                } else {
                    alert('Error starting stream: ' + res.message);
                }
            });
        };

        const renderTorrents = (torrents) => {
            if (!torrents || torrents.length === 0) return <p style={{color:'#aaa'}}>No downloads found.</p>;
            let filtered = torrents;
            if (audioFilter !== 'All') {
                filtered = torrents.filter(t => t.audio === audioFilter || t.audio === 'Dual Audio');
            }
            if (filtered.length === 0) return <p style={{color:'#aaa'}}>No downloads match your filter.</p>;

            return filtered.map((t, i) => (
                <div className="torrent-card" key={i}>
                    <div className="torrent-info">
                        <span className="torrent-title">{t.name || \`[\${t.quality}] \${t.size} - \${t.seeds} Seeds\`}</span>
                        <div className="torrent-stats">
                            <span className="badge green">{t.quality}</span>
                            <span>{t.size}</span>
                            <span>👤 {t.seeds}</span>
                            {t.audio && t.audio !== 'Unknown' && <span className="badge" style={{background:'#5e5ce6'}}>{t.audio}</span>}
                            {t.source && <span className="badge" style={{background:'#333', fontSize:'0.65rem'}}>{t.source}</span>}
                        </div>
                    </div>
                    <div className="torrent-actions">
                        <button className="btn-play-small" onClick={() => handlePlay(t)} disabled={streamLoading}>
                            <svg width="14" height="14" viewBox="0 0 24 24" fill="black"><polygon points="5 3 19 12 5 21 5 3"></polygon></svg> Watch
                        </button>
                        <button className="btn-download-small" onClick={() => onDownload(t)}>
                            Download
                        </button>
                    </div>
                </div>
            ));
        };

        const renderSeriesUI = (group) => {
            // Simplified for brevity, matching previous style but upgraded
            if (!group || !group.seasons) return null;
            const seasons = Object.keys(group.seasons).sort((a,b) => parseInt(a) - parseInt(b));
            if (seasons.length === 0) return <p>No seasons found.</p>;
            const episodes = group.seasons[selectedSeason] ? Object.keys(group.seasons[selectedSeason]).sort((a,b) => (a==='Pack'?-1:b==='Pack'?1:parseInt(a)-parseInt(b))) : [];
            const hasAudio = Object.values(group.seasons).some(s => Object.values(s).some(ep => ep.some(t => t.audio && t.audio !== 'Unknown')));

            return (
                <div className="series-ui">
                    <div className="series-selectors">
                        <select value={selectedSeason} onChange={e => {
                            const newS = e.target.value;
                            setSelectedSeason(newS);
                            const newEps = Object.keys(group.seasons[newS] || {}).sort((a,b) => parseInt(a) - parseInt(b));
                            setSelectedEpisode(newEps[0]);
                        }} className="modern-select">
                            {seasons.map(s => <option key={s} value={s}>Season {s}</option>)}
                        </select>
                        <select value={selectedEpisode} onChange={e => setSelectedEpisode(e.target.value)} className="modern-select">
                            {episodes.map(e => <option key={e} value={e}>{e === 'Pack' ? 'Full Season Pack' : \`Episode \${e}\`}</option>)}
                        </select>
                        {hasAudio && (
                            <select value={audioFilter} onChange={e => setAudioFilter(e.target.value)} className="modern-select">
                                <option value="All">All Audio</option>
                                <option value="Subbed">Subbed Only</option>
                                <option value="Dubbed">Dubbed Only</option>
                            </select>
                        )}
                    </div>
                    <div className="torrent-list">
                        {selectedSeason && selectedEpisode && group.seasons[selectedSeason][selectedEpisode] && 
                            renderTorrents(group.seasons[selectedSeason][selectedEpisode])}
                    </div>
                </div>
            );
        };

        return (
          <div className="details-page">
            {streamUrl && (
                <VideoPlayer 
                    url={streamUrl} 
                    title={movie.name} 
                    poster={movie.background || movie.poster} 
                    onClose={() => setStreamUrl(null)} 
                />
            )}
            
            <div className="details-backdrop" style={{backgroundImage:\`url(\${movie.background || movie.poster})\`}}>
                <div className="details-backdrop-gradient"></div>
                <button className="details-close-btn" onClick={onClose}>
                    <svg width="24" height="24" viewBox="0 0 24 24" fill="white"><path d="M19 6.41L17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z"/></svg>
                </button>
            </div>
            
            <div className="details-content-wrapper">
                <div className="details-header-layout">
                    <div className="details-poster-wrap">
                        <img src={movie.poster} className="details-poster" alt={movie.name} />
                    </div>
                    <div className="details-meta-wrap">
                        <h1 className="details-title">{movie.name}</h1>
                        <div className="details-badges">
                            <span className="badge-match">98% Match</span>
                            <span className="badge-year">{movie.year || movie.releaseInfo}</span>
                            {movie.imdbRating && <span className="badge-rating">⭐ {movie.imdbRating}</span>}
                            {movie.genres && movie.genres.map(g => <span key={g} className="badge-genre">{g}</span>)}
                        </div>
                        <p className="details-plot">{movie.description || "No plot available."}</p>
                    </div>
                </div>

                <div className="details-downloads-section">
                    <div className="downloads-header">
                        <h2>Available Streams & Downloads</h2>
                        {searchSource && !searching && (
                            <span className={\`source-badge \${searchSource === 'database' ? 'cached' : 'live'}\`}>
                                {searchSource === 'database' ? '⚡ Cached' : '🌐 Live'}
                            </span>
                        )}
                    </div>
                    
                    {searching ? (
                        <div className="loading-state">
                            <div className="small-spinner"></div>
                            <span>Searching sources...</span>
                        </div>
                    ) : !results ? (
                        <div className="empty-state">No sources found for this title.</div>
                    ) : results.type === 'series_group' ? (
                        renderSeriesUI(results)
                    ) : (
                        <div className="torrent-grid">
                            {renderTorrents(results.qualities || results.torrents)}
                        </div>
                    )}
                </div>
            </div>
          </div>
        );
      };
`;

    content = content.slice(0, startIndex) + newDetailsPage + '\n\n' + content.slice(endIndex);
    fs.writeFileSync(file, content, 'utf8');
    console.log('App.jsx DetailsPage patched');
} else {
    console.log('Could not find start or end index for DetailsPage');
}
