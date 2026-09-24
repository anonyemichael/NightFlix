import React, { useState, useEffect, useRef, useMemo } from 'react';
import { VideoPlayer } from "./VideoPlayer";
import './index.css';


      
      const BACKENDS = [
          
          'http://150.230.115.216:8000/api'
      ];
      const getApiUrl = () => BACKENDS[Math.floor(Math.random() * BACKENDS.length)];
      const CINEMETA_CATALOG = 'https://v3-cinemeta.strem.io/catalog';

      // Robust in-memory caching system to prevent redundant network requests
      const ApiCache = {
          data: {},
          TTL: 10 * 60 * 1000, // 10 minutes cache
          async get(url) {
              const now = Date.now();
              if (this.data[url] && (now - this.data[url].timestamp < this.TTL)) {
                  return this.data[url].payload;
              }
              const isKitsu = url.includes('kitsu.io');
              const targetUrl = url;
              
              const res = await fetch(targetUrl);
              if (!res.ok) throw new Error("Network response was not ok");
              const data = await res.json();
              
              let payload = data;
              if (isKitsu && data.data) {
                  payload = {
                      metas: data.data.map(k => ({
                          id: k.id,
                          name: k.attributes.canonicalTitle,
                          poster: k.attributes.posterImage ? k.attributes.posterImage.small || k.attributes.posterImage.original : '',
                          background: k.attributes.coverImage ? k.attributes.coverImage.original || k.attributes.coverImage.large : '',
                          year: k.attributes.startDate ? k.attributes.startDate.split('-')[0] : '',
                          description: k.attributes.synopsis || "No description available.",
                          genres: ["Animation"],
                          imdbRating: k.attributes.averageRating ? (k.attributes.averageRating / 10).toFixed(1) : null
                      }))
                  };
              }
              this.data[url] = { payload: payload, timestamp: now };
              return payload;
          }
      };

      const Preloader = {
          queue: [],
          add(movies) {
              if (!Array.isArray(movies)) return;
              for (const m of movies) {
                  if (m.poster && !this.queue.includes(m.poster)) {
                      this.queue.push(m.poster);
                  }
                  if (m.background && !this.queue.includes(m.background)) {
                      this.queue.push(m.background);
                  }
                  if (m.id || m.name) {
                      this.queue.push({ type: 'api', movie: m });
                  }
              }
              this.process();
          },
          process() {
              if (this.queue.length === 0) return;
              const item = this.queue.shift();
              
              if (typeof item === 'string') {
                  const img = new Image();
                  img.src = item;
                  img.onload = () => this.process();
                  img.onerror = () => this.process();
              } else if (item.type === 'api') {
                  const { movie } = item;
                  let url = '';
                  if (movie.id && movie.id.startsWith('tt')) {
                      url = `${getApiUrl()}/searchMovie?imdb_id=${movie.id}&background=true`;
                  } else {
                      url = `${getApiUrl()}/searchAnime?query=${encodeURIComponent(movie.name)}&background=true`;
                  }
                  fetch(url)
                      .then(() => this.process())
                      .catch(() => this.process());
              }
          }
      };

      const MovieCard = ({ movie, onClick }) => {
        const [isLoaded, setIsLoaded] = useState(false);
        const poster = movie.poster;
        return (
          <div className="movie-card" onClick={() => onClick(movie)}>
            <div className="movie-card-inner">
              {!isLoaded && <div className="skeleton-poster"></div>}
              {poster ? (
                <img src={poster} alt={movie.name} className={`poster ${isLoaded ? 'loaded' : ''}`} onLoad={() => setIsLoaded(true)} loading="lazy" />
              ) : (
                <div className="skeleton-poster" style={{animation: 'none', display:'flex', alignItems:'center', justifyContent:'center', padding:'16px', textAlign:'center'}}>
                  <span style={{color:'#555', fontWeight:'600', fontSize:'0.8rem', lineHeight:'1.3'}}>{movie.name}</span>
                </div>
              )}
              <div className="movie-card-overlay">
                <div className="card-play-btn">
                  <svg width="14" height="16" viewBox="0 0 14 16"><path d="M0 0l14 8-14 8z"/></svg>
                </div>
                <div className="card-title">{movie.name}</div>
                <div className="card-year">{movie.year || movie.releaseInfo || ''}</div>
              </div>
            </div>
          </div>
        );
      };

      const MovieGrid = ({ urls, onSelect }) => {
        const [movies, setMovies] = useState([]);
        const [loading, setLoading] = useState(true);

        useEffect(() => {
          setLoading(true);
          Promise.all(urls.map(url => ApiCache.get(url).catch(() => ({ metas: [] }))))
            .then(results => {
              const combined = [];
              const seen = new Set();
              for (const res of results) {
                if (res && res.metas) {
                  for (const m of res.metas) {
                    if (!seen.has(m.id)) {
                      seen.add(m.id);
                      combined.push(m);
                    }
                  }
                }
              }
              setMovies(combined);
              setLoading(false);
            })
            .catch(() => setLoading(false));
        }, [urls]);

        if (loading) return <div style={{padding: '50px', textAlign: 'center'}}><div className="small-spinner"></div></div>;
        if (movies.length === 0) return <p style={{padding: '0 4%', color: '#aaa'}}>No results found.</p>;

        return (
          <div className="movie-grid">
            {movies.map(m => (
              <MovieCard key={m.id} movie={m} onClick={onSelect} />
            ))}
          </div>
        );
      };

      const MovieRow = ({ title, fetchUrl, onSelect, forceNewOnly }) => {
        const [movies, setMovies] = useState([]);
        const [loading, setLoading] = useState(false);
        const [page, setPage] = useState(0);
        const [hasMore, setHasMore] = useState(true);
        const [hasIntersected, setHasIntersected] = useState(false);
        const rowRef = useRef(null);
        const containerRef = useRef(null);

        useEffect(() => {
          const observer = new IntersectionObserver(entries => {
            if (entries[0].isIntersecting) {
              setHasIntersected(true);
              observer.disconnect();
            }
          }, { rootMargin: '300px' });
          if (containerRef.current) observer.observe(containerRef.current);
          return () => observer.disconnect();
        }, []);

        useEffect(() => {
          setMovies([]);
          setPage(0);
          setHasMore(true);
        }, [fetchUrl]);

        useEffect(() => {
          if (!hasIntersected || !hasMore) return;
          setLoading(true);
          
          let url = fetchUrl;
          if (page > 0) {
            const skipStr = `skip=${page * 50}`;
            if (url.includes('=')) {
                url = url.replace('.json', `&${skipStr}.json`);
            } else {
                url = url.replace('.json', `/${skipStr}.json`);
            }
          }

          ApiCache.get(url)
            .then(data => {
              if (data && data.metas) {
                let m = data.metas;
                if (m.length === 0) setHasMore(false);
                if (forceNewOnly) {
                    const currentYear = new Date().getFullYear();
                    m = m.filter(x => {
                        const y = parseInt(x.year || x.releaseInfo);
                        return y >= currentYear - 1; // 2023 or 2024
                    });
                    if (page === 0) {
                        m = m.sort((a,b) => parseInt(b.year || b.releaseInfo || 0) - parseInt(a.year || a.releaseInfo || 0));
                    }
                }
                
                setMovies(prev => {
                    const existingIds = new Set(prev.map(p => p.id));
                    const newMovies = m.filter(x => !existingIds.has(x.id));
                    
                    // Queue new movies for background caching!
                    Preloader.add(newMovies);
                    
                    return [...prev, ...newMovies];
                });
              } else {
                setHasMore(false);
              }
              setLoading(false);
            }).catch(() => { setLoading(false); setHasMore(false); });
        }, [fetchUrl, forceNewOnly, page, hasMore, hasIntersected]);

        const handleScroll = () => {
            if (rowRef.current && hasMore && !loading) {
                const { scrollLeft, scrollWidth, clientWidth } = rowRef.current;
                if (scrollLeft + clientWidth >= scrollWidth - 400) {
                    setPage(prev => prev + 1);
                }
            }
        };

        if (!hasIntersected) return <div ref={containerRef} style={{height: '250px', margin: '20px 0'}}></div>;
        if (loading && page === 0) return <div ref={containerRef} style={{padding: '20px 4%', height: '250px'}}><div className="small-spinner"></div></div>;
        if (movies.length === 0 && !loading) {
            return (
                <div className="movie-row-container" ref={containerRef}>
                    <h2 className="row-title">{title}</h2>
                    <p style={{padding: '0 4%', color: '#aaa'}}>No results found.</p>
                </div>
            );
        }

        return (
          <div className="movie-row-container" ref={containerRef}>
            <h2 className="row-title">{title}</h2>
            <div className="movie-row" ref={rowRef} onScroll={handleScroll}>
              {movies.map(m => (
                <MovieCard key={m.id} movie={m} onClick={onSelect} />
              ))}
              {loading && page > 0 && <div style={{display:'flex', alignItems:'center', justifyContent:'center', minWidth: '150px'}}><div className="small-spinner"></div></div>}
            </div>
          </div>
        );
      };

      
      
      
      const InfiniteGrid = ({ fetchUrl, onSelect }) => {
        const [movies, setMovies] = useState([]);
        const [loading, setLoading] = useState(false);
        const [page, setPage] = useState(0);
        const [hasMore, setHasMore] = useState(true);
        const observerTarget = useRef(null);

        useEffect(() => {
          setMovies([]);
          setPage(0);
          setHasMore(true);
        }, [fetchUrl]);

        useEffect(() => {
          if (!hasMore) return;
          setLoading(true);
          
          let url = fetchUrl;
          if (page > 0) {
            const skipStr = `skip=${page * 50}`;
            if (url.includes('=')) {
                url = url.replace('.json', `&${skipStr}.json`);
            } else {
                url = url.replace('.json', `/${skipStr}.json`);
            }
          }

          ApiCache.get(url)
            .then(data => {
              if (data && data.metas) {
                let m = data.metas;
                if (m.length === 0) setHasMore(false);
                
                setMovies(prev => {
                    const existingIds = new Set(prev.map(p => p.id));
                    const newMovies = m.filter(x => !existingIds.has(x.id));
                    Preloader.add(newMovies);
                    return [...prev, ...newMovies];
                });
              } else {
                setHasMore(false);
              }
              setLoading(false);
            }).catch(() => { setLoading(false); setHasMore(false); });
        }, [fetchUrl, page, hasMore]);

        useEffect(() => {
          const observer = new IntersectionObserver(
            entries => {
              if (entries[0].isIntersecting && hasMore && !loading) {
                setPage(p => p + 1);
              }
            },
            { threshold: 0.1, rootMargin: '300px' }
          );

          if (observerTarget.current) {
            observer.observe(observerTarget.current);
          }

          return () => {
            if (observerTarget.current) {
              observer.unobserve(observerTarget.current);
            }
          };
        }, [hasMore, loading]);

        if (movies.length === 0 && !loading) {
            return <p style={{padding: '50px 4%', color: '#aaa', textAlign: 'center'}}>No results found.</p>;
        }

        return (
          <div style={{padding: '0 4%'}}>
            <div className="movie-grid" style={{
                display: 'grid', 
                gridTemplateColumns: 'repeat(auto-fill, minmax(180px, 1fr))', 
                gap: '20px',
                paddingTop: '20px'
            }}>
              {movies.map(m => (
                <MovieCard key={m.id} movie={m} onClick={onSelect} />
              ))}
            </div>
            
            <div ref={observerTarget} style={{height: '100px', display: 'flex', justifyContent: 'center', alignItems: 'center', margin: '20px 0'}}>
                {loading && <div className="small-spinner"></div>}
            </div>
          </div>
        );
      };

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
                    url = `${getApiUrl()}/searchMovie?imdb_id=${movie.id}`;
                } else {
                    url = `${getApiUrl()}/searchAnime?query=${encodeURIComponent(name)}`;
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
                        <span className="torrent-title">{t.name || `[${t.quality}] ${t.size} - ${t.seeds} Seeds`}</span>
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
                            {episodes.map(e => <option key={e} value={e}>{e === 'Pack' ? 'Full Season Pack' : `Episode ${e}`}</option>)}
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
            
            <div className="details-backdrop" style={{backgroundImage:`url(${movie.background || movie.poster})`}}>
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
                            <span className={`source-badge ${searchSource === 'database' ? 'cached' : 'live'}`}>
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


function App() {
        const [activeTab, setActiveTab] = useState('home');
        const [searchQuery, setSearchQuery] = useState('');
        const [filterGenre, setFilterGenre] = useState('All');
        const [downloads, setDownloads] = useState([]);
        const [selectedMovie, setSelectedMovie] = useState(null);
        const [scrolled, setScrolled] = useState(false);
        const [heroMovies, setHeroMovies] = useState([]);
        const [heroIndex, setHeroIndex] = useState(0);
        const [visibleRowCount, setVisibleRowCount] = useState(5);
        const [toastMessage, setToastMessage] = useState(null);

        const showToast = (msg) => {
            setToastMessage(msg);
            setTimeout(() => setToastMessage(null), 3000);
        };

        // Define row configurations for each tab
        const homeRows = [
          { title: "New Releases", url: `${CINEMETA_CATALOG}/movie/top.json`, newOnly: true },
          { title: "Trending Movies", url: `${CINEMETA_CATALOG}/movie/top.json` },
          { title: "Trending Series", url: `${CINEMETA_CATALOG}/series/top.json` },
          { title: "Action & Adventure", url: `${CINEMETA_CATALOG}/movie/top/genre=Action.json` },
          { title: "Sci-Fi & Fantasy", url: `${CINEMETA_CATALOG}/movie/top/genre=Sci-Fi.json` },
          { title: "Comedies", url: `${CINEMETA_CATALOG}/movie/top/genre=Comedy.json` },
          { title: "Crime & Thrillers", url: `${CINEMETA_CATALOG}/movie/top/genre=Crime.json` },
          { title: "Drama", url: `${CINEMETA_CATALOG}/movie/top/genre=Drama.json` },
          { title: "Horror", url: `${CINEMETA_CATALOG}/movie/top/genre=Horror.json` },
          { title: "Romance", url: `${CINEMETA_CATALOG}/movie/top/genre=Romance.json` },
          { title: "Family & Kids", url: `${CINEMETA_CATALOG}/movie/top/genre=Family.json` },
          { title: "Animation", url: `${CINEMETA_CATALOG}/movie/top/genre=Animation.json` },
          { title: "Mystery", url: `${CINEMETA_CATALOG}/movie/top/genre=Mystery.json` },
          { title: "Documentary", url: `${CINEMETA_CATALOG}/movie/top/genre=Documentary.json` },
          { title: "History", url: `${CINEMETA_CATALOG}/movie/top/genre=History.json` },
          { title: "Fantasy", url: `${CINEMETA_CATALOG}/movie/top/genre=Fantasy.json` },
          { title: "War", url: `${CINEMETA_CATALOG}/movie/top/genre=War.json` },
          { title: "Western", url: `${CINEMETA_CATALOG}/movie/top/genre=Western.json` },
          { title: "Sport", url: `${CINEMETA_CATALOG}/movie/top/genre=Sport.json` }
        ];

        const moviesRows = [
          { title: "New Releases", url: `${CINEMETA_CATALOG}/movie/top.json`, newOnly: true },
          { title: "Trending Movies", url: `${CINEMETA_CATALOG}/movie/top.json` },
          { title: "Action", url: `${CINEMETA_CATALOG}/movie/top/genre=Action.json` },
          { title: "Comedy", url: `${CINEMETA_CATALOG}/movie/top/genre=Comedy.json` },
          { title: "Horror", url: `${CINEMETA_CATALOG}/movie/top/genre=Horror.json` },
          { title: "Sci-Fi", url: `${CINEMETA_CATALOG}/movie/top/genre=Sci-Fi.json` },
          { title: "Thriller", url: `${CINEMETA_CATALOG}/movie/top/genre=Thriller.json` },
          { title: "Crime", url: `${CINEMETA_CATALOG}/movie/top/genre=Crime.json` },
          { title: "Drama", url: `${CINEMETA_CATALOG}/movie/top/genre=Drama.json` },
          { title: "Romance", url: `${CINEMETA_CATALOG}/movie/top/genre=Romance.json` },
          { title: "Family", url: `${CINEMETA_CATALOG}/movie/top/genre=Family.json` },
          { title: "Animation", url: `${CINEMETA_CATALOG}/movie/top/genre=Animation.json` },
          { title: "Documentary", url: `${CINEMETA_CATALOG}/movie/top/genre=Documentary.json` }
        ];

        const seriesRows = [
          { title: "New Series", url: `${CINEMETA_CATALOG}/series/top.json`, newOnly: true },
          { title: "Trending Series", url: `${CINEMETA_CATALOG}/series/top.json` },
          { title: "Action", url: `${CINEMETA_CATALOG}/series/top/genre=Action.json` },
          { title: "Drama", url: `${CINEMETA_CATALOG}/series/top/genre=Drama.json` },
          { title: "Comedy", url: `${CINEMETA_CATALOG}/series/top/genre=Comedy.json` },
          { title: "Crime", url: `${CINEMETA_CATALOG}/series/top/genre=Crime.json` },
          { title: "Sci-Fi", url: `${CINEMETA_CATALOG}/series/top/genre=Sci-Fi.json` },
          { title: "Animation", url: `${CINEMETA_CATALOG}/series/top/genre=Animation.json` },
          { title: "Documentary", url: `${CINEMETA_CATALOG}/series/top/genre=Documentary.json` }
        ];

        const animeRows = [
          { title: "Trending Anime", url: `https://kitsu.io/api/edge/anime?sort=-trending&page[limit]=20` },
          { title: "Most Popular", url: `https://kitsu.io/api/edge/anime?sort=-userCount&page[limit]=20` },
          { title: "Highest Rated", url: `https://kitsu.io/api/edge/anime?sort=-averageRating&page[limit]=20` },
          { title: "Action Anime", url: `https://kitsu.io/api/edge/anime?filter[categories]=action&sort=-userCount&page[limit]=20` },
          { title: "Fantasy Anime", url: `https://kitsu.io/api/edge/anime?filter[categories]=fantasy&sort=-userCount&page[limit]=20` },
          { title: "Comedy Anime", url: `https://kitsu.io/api/edge/anime?filter[categories]=comedy&sort=-userCount&page[limit]=20` },
          { title: "Sci-Fi Anime", url: `https://kitsu.io/api/edge/anime?filter[categories]=sci-fi&sort=-userCount&page[limit]=20` }
        ];

        // Loop rows infinitely by repeating the array if needed and appending pagination to fetch different results
        const getInfiniteRows = (rows, count) => {
            const result = [];
            for (let i = 0; i < count; i++) {
                const rowIndex = i % rows.length;
                const loopCount = Math.floor(i / rows.length);
                const row = rows[rowIndex];
                let url = row.url;
                
                if (loopCount > 0) {
                    const skipOffset = loopCount * 50;
                    if (url.includes('=')) {
                        url = url.replace('.json', `&skip=${skipOffset}.json`);
                    } else {
                        url = url.replace('.json', `/skip=${skipOffset}.json`);
                    }
                }
                
                result.push({ 
                    ...row, 
                    url: url,
                    id: `${row.title}-${i}`,
                    title: loopCount > 0 ? `${row.title} - More` : row.title 
                });
            }
            return result;
        };

        useEffect(() => {
          const handleScroll = () => { 
              setScrolled(window.scrollY > 50); 
              if (window.innerHeight + window.scrollY >= document.body.offsetHeight - 800) {
                  setVisibleRowCount(prev => prev + 2);
              }
          };
          window.addEventListener('scroll', handleScroll);
          
          

          const interval = setInterval(fetchDownloads, 2000);
return () => { window.removeEventListener('scroll', handleScroll); clearInterval(interval); };
        }, []);

        
        useEffect(() => {
            let cat = 'movie';
            let genreStr = '';
            if (activeTab === 'series') cat = 'series';
            else if (activeTab === 'anime') { cat = 'series'; genreStr = '/genre=Animation'; }
            
            if (filterGenre !== 'All' && activeTab !== 'anime') {
                genreStr = `/genre=${filterGenre}`;
            }

            ApiCache.get(`${CINEMETA_CATALOG}/${cat}/top${genreStr}.json`)
            .then(data => {
                if(data && data.metas && data.metas.length > 0) {
                    setHeroMovies(data.metas.slice(0, 5));
                    setHeroIndex(0);
                }
            }).catch(()=>{});
        }, [activeTab, filterGenre]);

        useEffect(() => {
            if (heroMovies.length <= 1) return;
            const interval = setInterval(() => {
                setHeroIndex(prev => (prev + 1) % heroMovies.length);
            }, 8000);
            return () => clearInterval(interval);
        }, [heroMovies]);

        const fetchDownloads = async () => {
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
        };

        const handleSearch = (e) => {
          e.preventDefault();
          if (searchQuery.trim() || filterGenre !== 'All') {
              setActiveTab('search');
              window.scrollTo(0,0);
          }
        };

        const handleDownload = async (torrent) => {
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
        };
        
        const handlePlay = async (index) => {
            try {
                await fetch(`${API_URL}/play`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ index })
                });
            } catch (e) { console.error("Play error", e); }
        };

        const handleCancel = async (index) => {
            try {
                await fetch(`${API_URL}/cancel`, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify({ index })
                });
                fetchDownloads();
            } catch (e) { console.error("Cancel error", e); }
        };

        // Genres list
        const genres = ['All', 'Action', 'Comedy', 'Drama', 'Horror', 'Sci-Fi', 'Thriller', 'Romance', 'Animation', 'Crime', 'Documentary'];

        
        if (selectedMovie) {
          return <DetailsPage 
            movie={selectedMovie} 
            onClose={() => setSelectedMovie(null)} 
            onDownload={handleDownload}
          />;
        }

        return (
          <React.Fragment>
            {toastMessage && (
                <div style={{
                    position: 'fixed', bottom: '20px', left: '50%', transform: 'translateX(-50%)',
                    background: '#46d369', color: 'white', padding: '12px 24px', borderRadius: '8px',
                    boxShadow: '0 4px 12px rgba(0,0,0,0.5)', zIndex: 9999, fontWeight: 'bold'
                }}>
                    {toastMessage}
                </div>
            )}
            <nav className={scrolled ? 'scrolled' : ''}>
              <div className="nav-left">
                <div className="logo" onClick={() => {setFilterGenre('All'); setSearchQuery(''); setActiveTab('home'); setVisibleRowCount(5); window.scrollTo(0,0);}}>MOVIE BOT</div>
                <div className="nav-links">
                  <button className={activeTab === 'home' ? 'active' : ''} onClick={() => {setActiveTab('home'); setVisibleRowCount(5); window.scrollTo(0,0);}}>Home</button>
                  <button className={activeTab === 'movies' ? 'active' : ''} onClick={() => {setActiveTab('movies'); setVisibleRowCount(5); window.scrollTo(0,0);}}>Movies</button>
                  <button className={activeTab === 'series' ? 'active' : ''} onClick={() => {setActiveTab('series'); setVisibleRowCount(5); window.scrollTo(0,0);}}>Series</button>
                  <button className={activeTab === 'anime' ? 'active' : ''} onClick={() => {setActiveTab('anime'); setVisibleRowCount(5); window.scrollTo(0,0);}}>Anime</button>
                  <button className={activeTab === 'downloads' ? 'active' : ''} onClick={() => {setActiveTab('downloads'); window.scrollTo(0,0);}}>
                    Downloads {downloads.filter(d => d.status !== 'complete').length > 0 && <span style={{background:'var(--accent)', borderRadius:'50%', width:'6px', height:'6px', display:'inline-block'}}></span>}
                  </button>
                </div>
              </div>
              <form className="search-container" onSubmit={handleSearch}>
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="#aaa" strokeWidth="2"><circle cx="11" cy="11" r="8"></circle><line x1="21" y1="21" x2="16.65" y2="16.65"></line></svg>
                <input type="text" placeholder="Search titles..." value={searchQuery} onChange={(e) => setSearchQuery(e.target.value)} />
                <select value={filterGenre} onChange={(e) => { setFilterGenre(e.target.value); setActiveTab('search'); window.scrollTo(0,0); }}>
                  {genres.map(g => <option key={g} value={g}>{g === 'All' ? 'Filter Genre' : g}</option>)}
                </select>
              </form>
            </nav>

            <div style={{ display: (activeTab !== 'downloads' && activeTab !== 'search') ? 'block' : 'none' }}>
              <React.Fragment>
                {heroMovies.length > 0 ? (
                  <div className="hero" style={{position:'relative', height:'80vh', overflow:'hidden'}}>
                      {heroMovies.map((movie, index) => (
                          <div 
                              key={movie.id}
                              className="hero-slide"
                              style={{
                                  position: 'absolute',
                                  top: 0, left: 0, right: 0, bottom: 0,
                                  backgroundImage: `url(${movie.background || movie.poster})`, 
                                  backgroundSize: 'cover', 
                                  backgroundPosition: 'center',
                                  opacity: index === heroIndex ? 1 : 0,
                                  transition: 'opacity 1.5s ease-in-out',
                                  zIndex: index === heroIndex ? 1 : 0
                              }}>
                              <div className="hero-vignette"></div>
                              <div className="hero-content" style={{
                                  position: 'absolute', bottom: '100px', left: '4%', zIndex: 2, 
                                  opacity: index === heroIndex ? 1 : 0,
                                  transform: index === heroIndex ? 'translateY(0)' : 'translateY(20px)',
                                  transition: 'all 1.5s ease-in-out', transitionDelay: '0.2s'
                              }}>
                                  <h1 className="hero-title" style={{textShadow:'2px 2px 4px rgba(0,0,0,0.8)'}}>{movie.name}</h1>
                                  <div className="hero-meta" style={{textShadow:'1px 1px 2px rgba(0,0,0,0.8)'}}>
                                      <span style={{color: '#46d369', fontWeight: 'bold'}}>Top Pick</span>
                                      <span>{movie.year || movie.releaseInfo}</span>
                                      {movie.genres && <span className="badge">{movie.genres[0]}</span>}
                                  </div>
                                  <p className="hero-desc" style={{textShadow:'1px 1px 2px rgba(0,0,0,0.8)'}}>{movie.description ? movie.description.substring(0, 200) + '...' : ''}</p>
                                  <div className="hero-buttons">
                                      <button className="btn-play" onClick={() => setSelectedMovie(movie)}>
                                          <svg width="24" height="24" viewBox="0 0 24 24" fill="black"><polygon points="5 3 19 12 5 21 5 3"></polygon></svg> Watch Now
                                      </button>
                                  </div>
                              </div>
                          </div>
                      ))}
                  </div>
                ) : (
                  <div className="hero" style={{background: '#141414'}}></div>
                )}
                
                                <main className="home-main">
                    <div style={{ display: activeTab === 'home' ? 'block' : 'none' }}>
                        <InfiniteGrid fetchUrl={`${CINEMETA_CATALOG}/movie/top${filterGenre !== 'All' ? '/genre=' + filterGenre : ''}.json`} onSelect={setSelectedMovie} />
                    </div>

                    <div style={{ display: activeTab === 'movies' ? 'block' : 'none' }}>
                        <InfiniteGrid fetchUrl={`${CINEMETA_CATALOG}/movie/top${filterGenre !== 'All' ? '/genre=' + filterGenre : ''}.json`} onSelect={setSelectedMovie} />
                    </div>

                    <div style={{ display: activeTab === 'series' ? 'block' : 'none' }}>
                        <InfiniteGrid fetchUrl={`${CINEMETA_CATALOG}/series/top${filterGenre !== 'All' ? '/genre=' + filterGenre : ''}.json`} onSelect={setSelectedMovie} />
                    </div>

                    <div style={{ display: activeTab === 'anime' ? 'block' : 'none' }}>
                        <InfiniteGrid fetchUrl={`${CINEMETA_CATALOG}/series/top/genre=Animation.json`} onSelect={setSelectedMovie} />
                    </div>
                </main>
              </React.Fragment>
            </div>

            <div style={{ display: activeTab === 'search' ? 'block' : 'none' }}>
              <main style={{marginTop: '100px', padding: '0 4%'}}>
                <div style={{display:'flex', justifyContent:'space-between', alignItems:'center', marginBottom:'20px'}}>
                    <h2 className="section-title" style={{margin:0}}>
                        {searchQuery ? `Search Results for "${searchQuery}"` : `Browse: ${filterGenre}`}
                    </h2>
                    {filterGenre !== 'All' && <span className="badge green">{filterGenre}</span>}
                </div>
                
                {filterGenre !== 'All' && !searchQuery ? (
                    <MovieGrid 
                        urls={[
                            `${CINEMETA_CATALOG}/movie/top/genre=${filterGenre}.json`,
                            `${CINEMETA_CATALOG}/series/top/genre=${filterGenre}.json`
                        ]} 
                        onSelect={setSelectedMovie} 
                    />
                ) : (
                    <MovieGrid 
                        urls={[
                            `${CINEMETA_CATALOG}/movie/top/search=${encodeURIComponent(searchQuery)}.json`,
                            `${CINEMETA_CATALOG}/series/top/search=${encodeURIComponent(searchQuery)}.json`,
                            `https://kitsu.io/api/edge/anime?filter[text]=${encodeURIComponent(searchQuery)}`
                        ]} 
                        onSelect={setSelectedMovie} 
                    />
                )}
              </main>
            </div>

            <div style={{ display: activeTab === 'downloads' ? 'block' : 'none' }}>
              <main style={{marginTop: '100px'}}>
                <h2 className="row-title" style={{marginBottom:'20px'}}>Downloads & Activity</h2>
                {downloads.length === 0 ? <p style={{color:'#aaa', padding:'0 4%'}}>No active downloads.</p> : <div className="downloads-list">{downloads.map((d, i) => (
                  <div className="download-item" key={i}>
                    <div className="dl-info">
                      <div className="dl-header">
                        <h4 className="dl-name">{d.name}</h4>
                        <div style={{display:'flex', gap:'10px'}}>
                          {(d.status === 'complete' || (d.progress && d.progress.pct > 5)) && (
                              <button className="btn-play-small" onClick={() => handlePlay(d.index)}>
                                <svg width="14" height="14" viewBox="0 0 24 24" fill="black"><polygon points="5 3 19 12 5 21 5 3"></polygon></svg> Play / Watch
                              </button>
                          )}
                          {d.status !== 'complete' && d.status !== 'cancelled' && (
                              <button className="btn-play-small" style={{background:'#f44336', color:'white', minWidth: '60px', padding: '0 12px'}} onClick={() => handleCancel(d.index)}>
                                Cancel
                              </button>
                          )}
                        </div>
                      </div>
                      <div className="dl-stats">
                        {d.status === 'complete' ? <span style={{color: '#4caf50', fontWeight:'600'}}>Completed</span> : d.status === 'error' ? <span style={{color: '#f44336', fontWeight:'600'}}>Error</span> : d.status === 'cancelled' ? <span style={{color: '#aaa', fontWeight:'600'}}>Cancelled</span> : <React.Fragment><span>{d.progress?.comp || '0'} / {d.progress?.total || '0'}</span><span>{d.progress?.speed || '0 B/s'}</span><span>{d.progress?.eta || '?'} remaining</span><span>{Math.round(d.progress?.pct || 0)}%</span></React.Fragment>}
                      </div>
                    </div>
                    {d.status !== 'complete' && d.status !== 'error' && d.status !== 'cancelled' && <div className="progress-bar-bg"><div className="progress-bar-fill" style={{width: `${d.progress?.pct || 0}%`}}></div></div>}
                  </div>
                ))}</div>}
              </main>
            </div>

            
            {toastMessage && (
              <div className="toast-notification">
                {toastMessage}
              </div>
            )}
          </React.Fragment>
        );
      }
      
export default App;
