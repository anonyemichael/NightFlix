import React, { useState, useEffect, useRef, useMemo } from 'react';
import { VideoPlayer } from "./VideoPlayer";
import DownloadsPage from "./DownloadsPage";
import OmniSavePage from "./OmniSavePage";
import { API_URL } from './api.js';
import { useLibrary, removeFromHistory, toggleList, inList, lastWatched } from './library.js';
import './index.css';


      
      const getApiUrl = () => API_URL;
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
                          type: 'anime',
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

      // Warms the source cache for a few titles in the background. Deliberately small:
      // on a slow line, preloading every poster, backdrop and source list starved
      // the title the user actually opened. Pauses while a details page is open.
      const PRELOAD_API_LIMIT = 12;
      const Preloader = {
          queue: [],
          seen: new Set(),
          apiQueued: 0,
          paused: false,
          busy: false,
          add(movies) {
              if (!Array.isArray(movies)) return;
              for (const m of movies) {
                  const id = m.imdb_id || m.id;
                  if (!id || !String(id).startsWith('tt') || this.seen.has(id)) continue;
                  if (this.apiQueued >= PRELOAD_API_LIMIT) break;
                  this.seen.add(id);
                  this.apiQueued++;
                  this.queue.push({ type: 'api', movie: m });
              }
              this.process();
          },
          pause() { this.paused = true; },
          resume() { this.paused = false; this.process(); },
          process() {
              if (this.paused || this.busy || this.queue.length === 0) return;
              this.busy = true;
              const item = this.queue.shift();
              const next = () => { this.busy = false; setTimeout(() => this.process(), 1500); };
              
              const { movie } = item;
              const id = movie.imdb_id || movie.id;
              const kind = movie.type === 'series' || movie.type === 'movie' ? `&type=${movie.type}` : '';
              fetch(`${getApiUrl()}/searchMovie?imdb_id=${id}&background=true${kind}`)
                  .then(next, next);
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

      const MovieGrid = ({ urls, onSelect, sort = 'Relevance', year = 'Any', kind = 'All' }) => {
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

        const filtered = movies.filter(m => {
          const y = String(m.year || m.releaseInfo || '').match(/\d{4}/)?.[0] || '';
          const type = m.type === 'series' ? 'Series' : m.type === 'movie' ? 'Movies' : 'Anime';
          return (year === 'Any' || y === year) && (kind === 'All' || type === kind);
        });
        const ordered = [...filtered];
        if (sort === 'Newest') ordered.sort((a,b) => Number(String(b.year || b.releaseInfo || '').match(/\d{4}/)?.[0] || 0) - Number(String(a.year || a.releaseInfo || '').match(/\d{4}/)?.[0] || 0));
        if (sort === 'Top rated') ordered.sort((a,b) => (Number(b.imdbRating) || 0) - (Number(a.imdbRating) || 0));
        if (loading) return <div style={{padding: '50px', textAlign: 'center'}}><div className="small-spinner"></div></div>;
        if (ordered.length === 0) return <p style={{padding: '0 4%', color: '#aaa'}}>No results found.</p>;

        const sections = kind === 'All' ? [
          ['Movies', ordered.filter(m => m.type === 'movie')],
          ['Series', ordered.filter(m => m.type === 'series')],
          ['Anime', ordered.filter(m => m.type !== 'movie' && m.type !== 'series')]
        ].filter(([, items]) => items.length) : [['', ordered]];
        return (
          <div>
            {sections.map(([label, items]) => (
              <section key={label || 'results'} style={{marginBottom: label ? 28 : 0}}>
                {label && <h3 style={{margin:'18px 0 14px',fontSize:'1.05rem',fontWeight:800}}>{label} <span style={{color:'#888',fontSize:'.8rem'}}>({items.length})</span></h3>}
                <div className="movie-grid">
                  {items.map(m => <MovieCard key={m.id} movie={m} onClick={onSelect} />)}
                </div>
              </section>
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

      // Several catalogs merged by taking one from each in turn (movies and series
      // alternate in "Trending Now"), without duplicates.
      const fetchInterleaved = async (urls, limit = 50) => {
        const lists = await Promise.all(urls.map(u => ApiCache.get(u).then(d => d?.metas || []).catch(() => [])));
        const out = [], seen = new Set();
        for (let i = 0; out.length < limit && lists.some(l => i < l.length); i++) {
          for (const l of lists) {
            const m = l[i];
            if (m && m.poster && !seen.has(m.id)) { seen.add(m.id); out.push(m); }
          }
        }
        return out.slice(0, limit);
      };

      const THIS_YEAR = new Date().getFullYear();
      const TRENDING_SOURCES = {
        all: [`${CINEMETA_CATALOG}/movie/top.json`, `${CINEMETA_CATALOG}/series/top.json`],
        movie: [`${CINEMETA_CATALOG}/movie/top.json`],
        series: [`${CINEMETA_CATALOG}/series/top.json`],
        anime: ['https://kitsu.io/api/edge/anime?sort=-trending&page[limit]=20', 'https://kitsu.io/api/edge/anime?sort=-trending&page[limit]=20&page[offset]=20'],
        new: [`${CINEMETA_CATALOG}/movie/year/genre=${THIS_YEAR}.json`, `${CINEMETA_CATALOG}/series/year/genre=${THIS_YEAR}.json`],
      };

      // Real "trending today / this week" from TMDB (via the backend, when it has a
      // TMDB key); otherwise Cinemeta's popularity lists. Anime/new use their own.
      const loadTrending = async (kind, limit = 50, window = 'day') => {
        if (kind === 'all' || kind === 'movie' || kind === 'series') {
          try {
            const d = await ApiCache.get(`${API_URL}/trending?kind=${kind}&window=${window}`);
            if (d?.metas?.length) return { items: d.metas.slice(0, limit), live: true };
          } catch { /* backend offline or no key: fall back */ }
        }
        return { items: await fetchInterleaved(TRENDING_SOURCES[kind], limit), live: false };
      };

      // One horizontal row; loads when it scrolls near the screen.
      const CatalogRow = ({ title, urls = [], trending = null, onSelect, ranked = false, limit = 30 }) => {
        const [items, setItems] = useState(null);
        const ref = useRef(null);
        const key = trending ? `trending:${trending}` : urls.join('|');
        useEffect(() => {
          setItems(null);
          const el = ref.current;
          if (!el) return;
          let done = false;
          const obs = new IntersectionObserver(entries => {
            if (done || !entries[0].isIntersecting) return;
            done = true;
            obs.disconnect();
            if (trending) loadTrending(trending, limit).then(r => setItems(r.items));
            else fetchInterleaved(urls, limit).then(setItems);
          }, { rootMargin: '400px' });
          obs.observe(el);
          return () => obs.disconnect();
          // eslint-disable-next-line react-hooks/exhaustive-deps
        }, [key, limit]);
        if (items && items.length === 0) return null;
        return (
          <section className="movie-row-container" ref={ref}>
            <h2 className="row-title">{title}</h2>
            <div className={`movie-row ${ranked ? 'movie-row--ranked' : ''}`}>
              {items ? items.map((m, i) => (
                ranked ? (
                  <div key={m.id} className="rank-card">
                    <span className="rank-num" aria-hidden="true">{i + 1}</span>
                    <MovieCard movie={m} onClick={onSelect} />
                  </div>
                ) : <MovieCard key={m.id} movie={m} onClick={onSelect} />
              )) : Array.from({ length: 8 }, (_, i) => (
                <div key={i} className="movie-card"><div className="movie-card-inner"><div className="skeleton-poster"></div></div></div>
              ))}
            </div>
          </section>
        );
      };

      // Continue Watching (with progress) and My List, from this device's library
      const LibraryRows = ({ onSelect }) => {
        const { history, list } = useLibrary(React);
        const label = (h) => h.season != null && h.episode != null ? `S${h.season} · E${h.episode}` : (h.year || '');
        return (
          <>
            {history.length > 0 && (
              <section className="movie-row-container">
                <h2 className="row-title">Continue Watching</h2>
                <div className="movie-row">
                  {history.map(h => (
                    <div key={h.id} className="cw-card">
                      <MovieCard movie={h} onClick={() => onSelect(h)} />
                      <div className="cw-meta">
                        <span>{label(h)}</span>
                        <button className="cw-remove" title="Remove from Continue Watching" aria-label={`Remove ${h.name} from Continue Watching`}
                                onClick={() => removeFromHistory(h.id)}>✕</button>
                      </div>
                      {h.dur > 0 && <div className="cw-bar"><span style={{ width: `${Math.min(100, (h.pos / h.dur) * 100)}%` }} /></div>}
                    </div>
                  ))}
                </div>
              </section>
            )}
            {list.length > 0 && (
              <section className="movie-row-container">
                <h2 className="row-title">My List</h2>
                <div className="movie-row">
                  {list.map(m => <MovieCard key={m.id} movie={m} onClick={() => onSelect(m)} />)}
                </div>
              </section>
            )}
          </>
        );
      };

      const HOME_ROWS = [
        { title: '🔥 Top 10 Today', trending: 'all', ranked: true, limit: 10 },
        { title: 'Trending Movies', trending: 'movie' },
        { title: 'Trending Series', trending: 'series' },
        { title: `New in ${THIS_YEAR}`, urls: TRENDING_SOURCES.new },
        { title: 'Trending Anime', urls: TRENDING_SOURCES.anime },
        { title: 'Featured Movies', urls: [`${CINEMETA_CATALOG}/movie/imdbRating.json`] },
        { title: 'Featured Series', urls: [`${CINEMETA_CATALOG}/series/imdbRating.json`] },
        { title: 'Action & Adventure', urls: [`${CINEMETA_CATALOG}/movie/top/genre=Action.json`, `${CINEMETA_CATALOG}/series/top/genre=Action.json`] },
        { title: 'Sci-Fi & Fantasy', urls: [`${CINEMETA_CATALOG}/movie/top/genre=Sci-Fi.json`, `${CINEMETA_CATALOG}/series/top/genre=Sci-Fi.json`] },
        { title: 'Comedy', urls: [`${CINEMETA_CATALOG}/movie/top/genre=Comedy.json`, `${CINEMETA_CATALOG}/series/top/genre=Comedy.json`] },
        { title: 'Crime & Thrillers', urls: [`${CINEMETA_CATALOG}/movie/top/genre=Crime.json`, `${CINEMETA_CATALOG}/movie/top/genre=Thriller.json`] },
        { title: 'Horror', urls: [`${CINEMETA_CATALOG}/movie/top/genre=Horror.json`] },
        { title: 'Animation & Family', urls: [`${CINEMETA_CATALOG}/movie/top/genre=Animation.json`, `${CINEMETA_CATALOG}/movie/top/genre=Family.json`] },
        { title: 'Drama', urls: [`${CINEMETA_CATALOG}/movie/top/genre=Drama.json`, `${CINEMETA_CATALOG}/series/top/genre=Drama.json`] },
        { title: 'Romance', urls: [`${CINEMETA_CATALOG}/movie/top/genre=Romance.json`] },
        { title: 'Documentaries', urls: [`${CINEMETA_CATALOG}/movie/top/genre=Documentary.json`, `${CINEMETA_CATALOG}/series/top/genre=Documentary.json`] },
      ];

      // Trending tab: ranked chart with its own tabs
      const TRENDING_TABS = [
        { id: 'all', label: '🔥 All' },
        { id: 'movie', label: '🎬 Movies' },
        { id: 'series', label: '📺 Series' },
        { id: 'anime', label: '🌸 Anime' },
        { id: 'new', label: `🆕 New in ${THIS_YEAR}` },
      ];
      const TrendingChart = ({ onSelect }) => {
        const [tab, setTab] = useState(() => {
          try { return localStorage.getItem('nf_trending_tab') || 'all'; } catch { return 'all'; }
        });
        const [items, setItems] = useState(null);
        const [window_, setWindow] = useState('day');
        const [isLive, setIsLive] = useState(false); // TMDB charts (today / this week) available
        useEffect(() => {
          let active = true;
          setItems(null);
          try { localStorage.setItem('nf_trending_tab', tab); } catch { /* private mode */ }
          loadTrending(tab, 50, window_).then(r => { if (active) { setItems(r.items); setIsLive(r.live); } });
          return () => { active = false; };
        }, [tab, window_]);
        return (
          <div className="trending-page">
            <div className="trending-tabs" role="tablist">
              {TRENDING_TABS.map(t => (
                <button key={t.id} role="tab" aria-selected={tab === t.id}
                        className={`trending-tab ${tab === t.id ? 'active' : ''}`} onClick={() => setTab(t.id)}>
                  {t.label}
                </button>
              ))}
              {isLive && (
                <span className="trending-window">
                  {[['day', 'Today'], ['week', 'This week']].map(([id, label]) => (
                    <button key={id} className={`trending-tab ${window_ === id ? 'active' : ''}`} onClick={() => setWindow(id)}>{label}</button>
                  ))}
                </span>
              )}
            </div>
            {!items ? (
              <div style={{display:'flex', justifyContent:'center', padding:'60px'}}><div className="small-spinner"></div></div>
            ) : items.length === 0 ? (
              <p style={{padding:'50px 4%', color:'#aaa', textAlign:'center'}}>Couldn't load the chart. Check your connection and try again.</p>
            ) : (
              <ol className="trending-grid">
                {items.map((m, i) => (
                  <li key={m.id} className="trending-item" onClick={() => onSelect(m)}>
                    <span className={`trending-rank ${i < 3 ? 'trending-rank--top' : ''}`}>{i + 1}</span>
                    <img src={m.poster} alt="" loading="lazy" className="trending-poster" />
                    <div className="trending-info">
                      <div className="trending-name">{m.name}</div>
                      <div className="trending-meta">
                        {[m.type === 'series' ? 'Series' : m.type === 'movie' ? 'Movie' : 'Anime', m.year || m.releaseInfo, m.imdbRating && `⭐ ${m.imdbRating}`].filter(Boolean).join(' · ')}
                      </div>
                      {m.genres?.length > 0 && <div className="trending-genres">{m.genres.slice(0, 3).join(' · ')}</div>}
                    </div>
                  </li>
                ))}
              </ol>
            )}
          </div>
        );
      };

const DetailsPage = ({ movie: baseMovie, onClose, onDownload, onOpenDownloads }) => {
        // Full details (plot, cast, trailer, episode titles) from /api/meta, layered
        // over the catalog item so the page renders instantly and fills in after.
        const [meta, setMeta] = React.useState(null);
        // Give this title the whole connection while it's open
        React.useEffect(() => {
            Preloader.pause();
            return () => Preloader.resume();
        }, []);
        const [showTrailer, setShowTrailer] = React.useState(false);
        const [selectedTrailerIndex, setSelectedTrailerIndex] = React.useState(0);
        const [trailerEmbedFailed, setTrailerEmbedFailed] = React.useState(false);
        const [logoFailed, setLogoFailed] = React.useState(false);
        React.useEffect(() => {
            setMeta(null);
            setLogoFailed(false);
            const id = baseMovie?.imdb_id || baseMovie?.id;
            if (!id || !String(id).startsWith('tt')) return;
            const ctrl = new AbortController();
            const kind = baseMovie.type === 'series' ? 'series' : 'movie';
            fetch(`${API_URL}/meta/${kind}/${id}`, { signal: ctrl.signal })
                .then(r => (r.ok ? r.json() : null))
                .then(d => d && setMeta(d))
                .catch(() => {});
            return () => ctrl.abort();
        }, [baseMovie?.id, baseMovie?.imdb_id, baseMovie?.type]);
        const movie = React.useMemo(() => {
            // Ignore details still held from a previously opened title
            if (!meta || meta.id !== (baseMovie?.imdb_id || baseMovie?.id)) return baseMovie;
            const merged = { ...baseMovie };
            for (const [k, v] of Object.entries(meta)) {
                if (v != null && (merged[k] == null || merged[k] === '' || k === 'description' || k === 'logo' || k === 'trailer')) merged[k] = v;
            }
            return merged;
        }, [baseMovie, meta]);
        const trailerVideos = React.useMemo(() => {
            const candidates = [
                ...(Array.isArray(movie.trailerVideos) ? movie.trailerVideos : []),
                ...(Array.isArray(movie.trailers) ? movie.trailers : []),
                ...(movie.trailer ? [movie.trailer] : []),
            ];
            const parseTrailer = (value) => {
                const item = value && typeof value === 'object' ? value : { key: value };
                const site = String(item.site || 'youtube').toLowerCase();
                if (site && site !== 'youtube') return null;
                const raw = String(item.key || item.id || item.source || item.url || '').trim();
                if (!raw) return null;
                let key = raw;
                try {
                    const url = new URL(raw);
                    if (url.hostname.includes('youtu.be')) key = url.pathname.split('/').filter(Boolean)[0] || '';
                    else if (url.hostname.includes('youtube.com')) key = url.searchParams.get('v') || url.pathname.split('/embed/')[1]?.split(/[?&/]/)[0] || '';
                    else return null;
                } catch { /* raw YouTube video id */ }
                if (!/^[A-Za-z0-9_-]{6,}$/.test(key)) return null;
                return {
                    key, name: item.name || item.type || 'Trailer',
                    type: item.type || 'Trailer', official: Boolean(item.official),
                };
            };
            const seen = new Set();
            const normalized = candidates.map(parseTrailer).filter(v => {
                if (!v || seen.has(v.key)) return false;
                seen.add(v.key);
                return true;
            });
            // Match Android: official trailers first, then other trailers, then teasers.
            normalized.sort((a, b) =>
                ((a.type === 'Trailer' ? 0 : 2) + (a.official ? 0 : 1)) -
                ((b.type === 'Trailer' ? 0 : 2) + (b.official ? 0 : 1)));
            return normalized.slice(0, 10);
        }, [movie.trailerVideos, movie.trailers, movie.trailer]);
        const activeTrailer = trailerVideos[selectedTrailerIndex] || trailerVideos[0] || null;
        useLibrary(React); // re-render when My List changes
        const saved = inList(baseMovie?.imdb_id || baseMovie?.id);
        const episodeInfo = React.useCallback((s, ep) =>
            (meta?.episodes || []).find(e => String(e.season) === String(s) && String(e.episode) === String(ep)), [meta]);

        const [results, setResults] = React.useState(null);
        const [retryKey, setRetryKey] = React.useState(0);
        const [searching, setSearching] = React.useState(true);
        const [searchSource, setSearchSource] = React.useState('');
        const [streamInfo, setStreamInfo] = React.useState(null);
        const [streamLoading, setStreamLoading] = React.useState(false);

        // Series states
        const [selectedSeason, setSelectedSeason] = React.useState("1");
        const [selectedEpisode, setSelectedEpisode] = React.useState(null);
        const [audioFilter, setAudioFilter] = React.useState("All");
        const [qualityFilter, setQualityFilter] = React.useState("All");
        const [selectedQualityTier, setSelectedQualityTier] = React.useState("1080P");
        const [showAdvancedSwarm, setShowAdvancedSwarm] = React.useState(false);
        const [showDownloadModal, setShowDownloadModal] = React.useState(false);
        const [omniData, setOmniData] = React.useState(null);
        const [omniLoading, setOmniLoading] = React.useState(false);
        const [bufferModal, setBufferModal] = React.useState(null);
        const bufferPollRef = React.useRef(null);
        const bufferGenRef = React.useRef(0); // bumps on every new/cancelled poll run
        const isSeries = movie?.type === 'series' || Boolean(results?.seasons) || Boolean(results?.type === 'series_group');
        // Site (MovieBox) audio version picked in the download modal: null = best match
        const [omniDub, setOmniDub] = React.useState(null);
        const [epLoading, setEpLoading] = React.useState({}); // "s:e" -> loading | done | empty | failed

        // Every aired episode from the metadata, with sources where we have them.
        // The bulk search only covers recent episodes; the rest load on demand.
        const seriesGroup = React.useMemo(() => {
            const metaEps = movie?.type === 'series' ? (meta?.episodes || []) : [];
            if (results?.type !== 'series_group' && metaEps.length === 0) return results;
            const seasons = {};
            const now = Date.now();
            metaEps.forEach(e => {
                if (!e.season || !e.episode) return;
                if (e.released && Date.parse(e.released) > now) return;
                (seasons[String(e.season)] ||= {})[String(e.episode)] = [];
            });
            Object.entries(results?.seasons || {}).forEach(([s, eps]) =>
                Object.entries(eps).forEach(([ep, list]) => { (seasons[s] ||= {})[ep] = list; }));
            if (Object.keys(seasons).length === 0) return results;
            return { type: 'series_group', seasons, allTorrents: results?.allTorrents || [] };
        }, [results, meta, movie?.type]);

        const sortEps = (eps) => eps.sort((a,b) => (a==='Pack'?-1:b==='Pack'?1:parseInt(a)-parseInt(b)));
        const currentSel = () => {
            const seasons = seriesGroup?.seasons || {};
            const sKeys = Object.keys(seasons).sort((a,b) => parseInt(a) - parseInt(b));
            const s = selectedSeason && seasons[selectedSeason] ? selectedSeason : sKeys[0];
            const eps = sortEps(Object.keys(seasons[s] || {}));
            const ep = selectedEpisode && seasons[s]?.[selectedEpisode] ? selectedEpisode : eps[0];
            return { s, ep };
        };

        // Load sources for the selected episode when the bulk search didn't cover it
        React.useEffect(() => {
            if (seriesGroup?.type !== 'series_group') return;
            const id = movie.imdb_id || movie.id;
            if (!id || !String(id).startsWith('tt')) return;
            const { s, ep } = currentSel();
            if (!s || !ep || ep === 'Pack') return;
            const key = `${s}:${ep}`;
            if ((seriesGroup.seasons[s]?.[ep] || []).length || (epLoading[key] && epLoading[key] !== 'failed')) return;
            setEpLoading(p => ({ ...p, [key]: 'loading' }));
            fetch(`${API_URL}/episodeSources?imdb_id=${id}&season=${s}&episode=${ep}`)
                .then(r => r.json())
                .then(d => {
                    const list = (d.torrents || []).map(t => ({ ...t, season: parseInt(s), episode: parseInt(ep) }));
                    setResults(prev => {
                        const base = prev?.type === 'series_group' ? prev : { type: 'series_group', seasons: {}, allTorrents: [] };
                        return { ...base, seasons: { ...base.seasons, [s]: { ...(base.seasons[s] || {}), [ep]: list } } };
                    });
                    setEpLoading(p => ({ ...p, [key]: list.length ? 'done' : 'empty' }));
                })
                .catch(() => setEpLoading(p => ({ ...p, [key]: 'failed' })));
            // eslint-disable-next-line react-hooks/exhaustive-deps
        }, [selectedSeason, selectedEpisode, seriesGroup]);

        React.useEffect(() => { setOmniDub(null); }, [baseMovie]);

        // OpenSubtitles (free Stremio addon) for torrent downloads, which ship without subtitles
        const [extSubs, setExtSubs] = React.useState([]);
        React.useEffect(() => {
            setExtSubs([]);
            const id = String(movie.imdb_id || movie.id || '');
            if (!showDownloadModal || !id.startsWith('tt')) return;
            const ctrl = new AbortController();
            const path = isSeries ? `series/${id}:${parseInt(selectedSeason) || 1}:${parseInt(selectedEpisode) || 1}` : `movie/${id}`;
            fetch(`https://opensubtitles-v3.strem.io/subtitles/${path}.json`, { signal: ctrl.signal })
                .then(r => r.json())
                .then(d => {
                    const byLang = new Map();
                    for (const s of d.subtitles || []) if (s.url && !byLang.has(s.lang)) byLang.set(s.lang, s);
                    setExtSubs([...byLang.values()].sort((a, b) => (a.lang === 'eng' ? -1 : b.lang === 'eng' ? 1 : 0)));
                })
                .catch(() => {});
            return () => ctrl.abort();
            // eslint-disable-next-line react-hooks/exhaustive-deps
        }, [showDownloadModal, selectedSeason, selectedEpisode, movie.id]);

        React.useEffect(() => {
            if (!showDownloadModal) return;
            let isCancelled = false;
            const fetchOmni = async () => {
                setOmniLoading(true);
                setOmniData(null);
                try {
                    const s = parseInt(selectedSeason) || 1;
                    const ep = parseInt(selectedEpisode) || 1;
                    const year = String(movie.year || movie.releaseInfo || '').slice(0, 4);
                    const kind = movie.type === 'series' ? 'series' : movie.type === 'movie' ? 'movie' : '';
                    const dub = omniDub ? `&subject=${encodeURIComponent(omniDub.subjectId)}&detailPath=${encodeURIComponent(omniDub.detailPath)}` : '';
                    const res = await fetch(`${API_URL}/omnisave/options?title=${encodeURIComponent(movie.name || '')}&season=${s}&episode=${ep}&year=${year}&kind=${kind}${dub}`);
                    const data = await res.json();
                    if (!isCancelled && data && data.status === 'success') {
                        setOmniData(data);
                    }
                } catch (e) {
                    console.error("OmniSave options fetch error:", e);
                } finally {
                    if (!isCancelled) setOmniLoading(false);
                }
            };
            fetchOmni();
            return () => { isCancelled = true; };
        }, [showDownloadModal, selectedSeason, selectedEpisode, movie.name, omniDub]);

        React.useEffect(() => {
            return () => {
                bufferGenRef.current++;
                clearTimeout(bufferPollRef.current);
            };
        }, []);

        React.useEffect(() => {
            const movieName = movie.name || '';
            const movieYear = movie.year || movie.releaseInfo || '';
            window.scrollTo(0, 0);

            const processTorrents = (torrents, source = 'live') => {
                if (!torrents || torrents.length === 0) {
                    setResults({ empty: true });
                    setSearching(false);
                    return;
                }
                const hasEpisodes = torrents.some(t => (t.season != null && t.episode != null) || /S\d+E\d+/i.test(t.name || t.title || ''));
                const isSeries = movie.type === 'series' || hasEpisodes;

                if (isSeries && torrents.length > 0) {
                    const seasons = {};
                    torrents.forEach(t => {
                        let s = t.season != null ? String(t.season) : null;
                        let ep = t.episode != null ? String(t.episode) : null;
                        const title = t.name || t.title || '';
                        if (!s || !ep) {
                            const seMatch = title.match(/S(\d+)E(\d+)/i) || title.match(/(\d+)x(\d+)/i);
                            if (seMatch) {
                                s = String(parseInt(seMatch[1], 10));
                                ep = String(parseInt(seMatch[2], 10));
                            } else if (/S(\d+)\s*(Complete|Season|Pack)/i.test(title)) {
                                const pm = title.match(/S(\d+)\s*(Complete|Season|Pack)/i);
                                s = String(parseInt(pm[1], 10));
                                ep = 'Pack';
                            } else {
                                s = '1';
                                ep = '1';
                            }
                        }
                        if (!seasons[s]) seasons[s] = {};
                        if (!seasons[s][ep]) seasons[s][ep] = [];
                        seasons[s][ep].push({ ...t, season: parseInt(s) || 1, episode: ep === 'Pack' ? 'Pack' : parseInt(ep) || 1 });
                    });

                    const sortedSeasons = Object.keys(seasons).sort((a,b) => parseInt(a) - parseInt(b));
                    const firstSeason = sortedSeasons[0] || '1';
                    // Pick up where the viewer left off (that episode loads on demand if needed)
                    const last = lastWatched(movie.imdb_id || movie.id);
                    if (last?.season != null && last?.episode != null) {
                        setSelectedSeason(String(last.season));
                        setSelectedEpisode(String(last.episode));
                    } else {
                        setSelectedSeason(firstSeason);
                        const eps = Object.keys(seasons[firstSeason] || {}).sort((a,b) => (a==='Pack'?-1:b==='Pack'?1:parseInt(a)-parseInt(b)));
                        setSelectedEpisode(eps[0] || '1');
                    }

                    setResults({
                        type: 'series_group',
                        seasons,
                        allTorrents: torrents
                    });
                } else {
                    setResults({ type: 'movie', qualities: torrents });
                }
                setSearchSource(source);
                setSearching(false);
            };

            const doSearch = (name, year, isRetry = false) => {
                setSearching(true);
                // Electron runs the same backend, which handles series episodes,
                // de-duplication and ranking, so both modes use it.
                let url = '';
                if (movie.id && movie.id.startsWith('tt')) {
                    const kind = movie.type === 'series' ? '&type=series' : movie.type === 'movie' ? '&type=movie' : '';
                    url = `${getApiUrl()}/searchMovie?imdb_id=${movie.id}${kind}`;
                } else {
                    url = `${getApiUrl()}/searchAnime?query=${encodeURIComponent(name)}`;
                }

                fetch(url)
                    .then(res => res.json())
                    .then(data => {
                        processTorrents(data.torrents || [], 'live');
                    })
                    .catch(() => {
                        setResults(null);
                        setSearching(false);
                    });
            };
            doSearch(movieName, movieYear);
            // baseMovie, not the merged movie: details arriving must not re-run the search
            // eslint-disable-next-line react-hooks/exhaustive-deps
        }, [baseMovie, retryKey]);

        const startStreamAction = async (torrent, action = 'watch', fallbackCandidates = []) => {
            if (!torrent) return;
            const targetUrl = torrent.url || torrent.magnet || '';
            const tName = torrent.name || torrent.title || 'video.mkv';

            // Match Android: open the player immediately. Source preparation and
            // parallel read-ahead happen behind the player, never in a blocking modal.
            if (action === 'watch') {
                setStreamInfo({
                    url: (targetUrl.startsWith('http://') || targetUrl.startsWith('https://')) ? targetUrl : null,
                    streamCandidate: targetUrl.startsWith('magnet:') ? torrent : null,
                    streamCandidates: fallbackCandidates.length ? fallbackCandidates : [torrent],
                    streamRequest: {
                        imdbId: movie.imdb_id || movie.id,
                        mediaType: movie.type || 'movie',
                        title: movie.name,
                        season: torrent.season ?? selectedSeason,
                        episode: torrent.episode ?? selectedEpisode
                    },
                    title: movie.name,
                    fileName: tName,
                    movie,
                    season: torrent.season ?? selectedSeason,
                    episode: torrent.episode ?? selectedEpisode
                });
                return;
            }

            // Downloads (torrent or direct link) stay in the managed background queue.
            if (action === 'download') {
                setBufferModal({ status: 'queued', pending: true, fileName: tName, title: movie.name, action });
                const data = await Promise.resolve(onDownload?.(torrent)).catch(() => null);
                setBufferModal(prev => prev && prev.status === 'queued' ? {
                    ...prev,
                    pending: false,
                    ok: data?.status === 'success',
                    existing: Boolean(data?.existing),
                    message: data?.message || '',
                } : prev);
            }
        };

        const cancelBufferModal = () => {
            bufferGenRef.current++;
            clearTimeout(bufferPollRef.current);
            setBufferModal(null);
        };

        const getSizeBytes = (t) => {
            const s = t.size || '';
            const m = s.match(/([0-9\.]+)\s*(GB|MB|GiB|MiB|KB|KiB)/i);
            if (m) {
                const val = parseFloat(m[1]);
                const unit = m[2].toUpperCase();
                if (unit.startsWith('G')) return val * 1024;
                if (unit.startsWith('M')) return val;
                if (unit.startsWith('K')) return val / 1024;
            }
            if (t.sizeNumGB) return t.sizeNumGB * 1024;
            return 999999;
        };

        // Match Android SourceSelector.filterForDownload + rankAll:
        // discard junk/dead/oversized and bloated audio options where possible,
        // then pick the highest-ranked healthy source in each quality group.
        const getQualityTiers = (torrentsList) => {
            if (!torrentsList?.length) return [];
            const isEpisode = movie.type === 'series';
            const isAnime = movie.type === 'anime' || String(movie.id || '').startsWith('anilist:');
            const preferredAudio = audioFilter === 'Dub' ? 'Dub' : (isAnime ? 'Sub' : 'Original');
            const maxBytes = isEpisode ? 1.2 * 1024 ** 3 : 3.2 * 1024 ** 3;
            const junk = /^(readme|sample|trailer|teaser|password|pass|info|install|setup|bonus|extras?|featurette)\\b|\\b(sample|readme|password[\\s._-]?protected)\\.(mkv|mp4|avi|mov|wmv)$/i;
            const multiAudio = (name) => /\\b(multi[\\s._-]?audio|multi)\\b/i.test(name) && !/\\bmulti[\\s._-]?subs?\\b/i.test(name);
            const foreignDub = /\\b(french|arabic|hindi|tamil|telugu|russian|spanish|german|italian|portuguese|urdu|turkish|persian|tagalog|vietnamese|thai|polish|korean|chinese|japanese)\\b.*\\b(dub|dubbed|sub|subbed)\\b|\\b(dub|dubbed)\\b.*\\b(french|arabic|hindi|tamil|telugu|russian|spanish|german|italian|portuguese|urdu|turkish|persian|tagalog|vietnamese|thai|polish)\\b/i;
            const sizeBytes = (t) => {
                const n = Number(t.sizeBytes || t.size_bytes || 0);
                return n > 0 ? n : getSizeBytes(t) * 1024 * 1024;
            };
            const qualityOf = (t) => {
                const raw = `${t.quality || ''} ${t.name || t.title || ''}`.toLowerCase();
                if (/2160p?|4k|uhd/.test(raw)) return '2160p';
                for (const q of ['1080','720','480','420','360','320']) {
                    if (new RegExp('\\\\b' + q + 'p?\\\\b').test(raw)) return q + 'p';
                }
                return 'Other';
            };
            const eligible = torrentsList.filter(t => {
                const name = String(t.name || t.title || '');
                const seeds = Number.parseInt(String(t.seeds ?? t.seeders ?? 0).match(/\\d+/)?.[0] || '0', 10);
                const bytes = sizeBytes(t);
                return String(t.magnet || t.url || '').startsWith('magnet:') &&
                    seeds > 0 && !junk.test(name) &&
                    (bytes <= maxBytes || multiAudio(name) || (!isAnime && foreignDub.test(name)) || bytes === 0);
            });
            // Android keeps a fallback list if every source is large/multi-audio.
            const pool = eligible.length ? eligible : torrentsList;
            const ranked = rankStreamSources(pool);
            const byQuality = new Map();
            for (const t of ranked) {
                const q = qualityOf(t);
                if (!byQuality.has(q)) byQuality.set(q, t);
            }
            const order = ['480p','720p','1080p','360p','420p','320p','2160p','Other'];
            const labels = {'480p':'480P','720p':'720P','1080p':'1080P','360p':'360P','420p':'420P','320p':'320P','2160p':'4K UHD','Other':'Other'};
            const ids = {'480p':'480P','720p':'720P','1080p':'1080P','360p':'360P','420p':'420P','320p':'320P','2160p':'4K','Other':'OTHER'};
            const foundTiers = [...byQuality.entries()]
                .sort((a,b) => order.indexOf(a[0]) - order.indexOf(b[0]))
                .map(([quality, best]) => {
                    const raw = best.name || best.title || '';
                    return {
                        tierId: ids[quality], label: labels[quality], star: quality === '1080p',
                        format: /\\.mkv/i.test(raw) ? 'MKV' : 'MP4',
                        audioOk: best.audioOk !== false, audioCodec: best.audioCodec, seeds: best.seeds,
                        size: best.size && best.size !== 'Unknown' ? best.size : 'Size unknown',
                        torrent: best
                    };
                });
            if (foundTiers.length && !foundTiers.some(t => t.tierId === '1080P')) foundTiers[0].star = true;
            return foundTiers;
        };

        // Dubbed = a second-language audio track (dub, dual or multi audio).
        // "Original" = original-language audio, usually with subtitles.
        const isDubTorrent = (t) => {
            if (typeof t.isDub === 'boolean') return t.isDub;
            const raw = (t.name || t.title || '').toLowerCase();
            return /dual[\s._-]*audio|\bmulti[\s._-]*audio|\bdub(bed)?\b|eng[\s._-]?dub|\[dub\]/.test(raw);
        };
        const matchesAudioFilter = (t) =>
            audioFilter === 'All' || (audioFilter === 'Dub' ? isDubTorrent(t) : !isDubTorrent(t));

        const getSubAudioChips = (selectedTorrent) => {
            if (!selectedTorrent) return [];
            const raw = selectedTorrent.name || selectedTorrent.title || '';
            const chips = [];
            if (/multi-?subs?/i.test(raw)) chips.push('Multi-Subs');
            if (/dual[\s\.]*audio/i.test(raw) || selectedTorrent.audio === 'Dual Audio') chips.push('Dual Audio');
            if (/eng-?subs?|english/i.test(raw)) chips.push('English Subs');
            if (/dub|dubbed/i.test(raw) || selectedTorrent.audio === 'Dubbed') chips.push('Dubbed');
            if (/subfrench|vostfr/i.test(raw)) chips.push('VOSTFR (French)');
            if (/latino|español|spanish/i.test(raw)) chips.push('Latino / Spanish');
            if (/jpn|japanese/i.test(raw)) chips.push('Japanese Audio');
            return chips;
        };

        // Port Android SourceSelector.scoreCandidate/rankAll so desktop Watch
        // chooses the same compact, reliable first source and keeps ranked backups.
        const rankStreamSources = (list) => {
            const isEpisode = movie.type === 'series';
            const isAnime = movie.type === 'anime' || String(movie.id || '').startsWith('anilist:');
            const preferredAudio = isAnime ? 'Sub' : 'Original';
            const junk = /^(readme|sample|trailer|teaser|password|pass|info|install|setup|bonus|extras?|featurette)\b|\b(sample|readme|password[\s._-]?protected)\.(mkv|mp4|avi|mov|wmv)$/i;
            const seen = new Set();
            const scored = (list || [])
                .filter(t => String(t.magnet || t.url || '').startsWith('magnet:'))
                .map(t => {
                    const name = String(t.name || t.title || '');
                    const lower = name.toLowerCase();
                    const qualityRaw = String(t.quality || name).toLowerCase();
                    const quality = /2160p?|4k|uhd/.test(qualityRaw) ? '2160p'
                        : /1080p/.test(qualityRaw) ? '1080p'
                        : /720p/.test(qualityRaw) ? '720p'
                        : /480p/.test(qualityRaw) ? '480p'
                        : /420p/.test(qualityRaw) ? '420p'
                        : /360p/.test(qualityRaw) ? '360p'
                        : /320p/.test(qualityRaw) ? '320p' : 'Other';
                    const seeds = Number.parseInt(String(t.seeds ?? t.seeders ?? 0).match(/\d+/)?.[0] || '0', 10);
                    const sizeMB = getSizeBytes(t);
                    const sizeGB = sizeMB < 999999 ? sizeMB / 1024 : 0;
                    const sizeBytes = sizeGB > 0 ? sizeGB * 1024 * 1024 * 1024 : 0;
                    const multiAudio = /\b(multi[\s._-]?audio|multi)\b/i.test(name) && !/\bmulti[\s._-]?subs?\b/i.test(name);
                    const foreignDub = /\b(french|arabic|hindi|tamil|telugu|russian|spanish|german|italian|portuguese|urdu|turkish|persian|tagalog|vietnamese|thai|polish|korean|chinese|japanese)\b.*\b(dub|dubbed|sub|subbed)\b|\b(dub|dubbed)\b.*\b(french|arabic|hindi|tamil|telugu|russian|spanish|german|italian|portuguese|urdu|turkish|persian|tagalog|vietnamese|thai|polish)\b/i.test(name);
                    const audioBucket = t.audioBucket || (/dual[\s._-]*audio/i.test(name) ? 'Dual' : /\b(dub|dubbed|eng[\s._-]?dub)\b/i.test(name) ? 'Dub' : /\b(sub|subbed|eng[\s._-]?sub)\b/i.test(name) ? 'Sub' : 'Original');
                    let score = ({'480p':460,'420p':460,'720p':440,'360p':400,'320p':400,'1080p':300,'2160p':80})[quality] ?? -100;
                    if (sizeBytes > 0) {
                        if (isEpisode) {
                            if (sizeGB >= .05 && sizeGB <= .35) score += 200;
                            else if (sizeGB > .35 && sizeGB <= .65) score += 120;
                            else if (sizeGB > .65 && sizeGB <= 1.2) score -= 20;
                            else if (sizeGB > 1.2 && sizeGB <= 2) score -= 200;
                            else if (sizeGB > 2) score -= 480 + (sizeGB - 2) * 60;
                        } else {
                            if (sizeGB >= .15 && sizeGB <= .9) score += 200;
                            else if (sizeGB > .9 && sizeGB <= 1.6) score += 110;
                            else if (sizeGB > 1.6 && sizeGB <= 2.8) score -= 40;
                            else if (sizeGB > 2.8 && sizeGB <= 4) score -= 180;
                            else if (sizeGB > 4) score -= 460 + (sizeGB - 4) * 40;
                        }
                    } else score -= 40;
                    score += seeds <= 0 ? -1000 : Math.min(seeds, 150) * 1.4 + (seeds >= 10 ? 100 : 0) + (seeds >= 30 ? 60 : 0);
                    if (t.audioOk !== false) score += 55;
                    if (audioBucket === preferredAudio || audioBucket === 'Dual') score += 45;
                    if (junk.test(name)) score -= 2000;
                    if (multiAudio) score -= 260;
                    if (preferredAudio === 'Original' && foreignDub) score -= 1500;
                    if (/\b(cam|camrip|hdcam|ts|hdts|telesync|tc|telecine|screener|scr|workprint|hdtc|dvdscr)\b/i.test(lower)) score -= 800;
                    if (/\b(remux|bluray[\s._-]?remux)\b/i.test(lower)) score -= 350;
                    if (/\bav1\b/i.test(lower)) score -= 220;
                    else if (/\b(hevc|x265|h\.?265)\b/i.test(lower)) score -= /\b10[\s._-]?bit\b/i.test(lower) ? 140 : 50;
                    if (/\b(x264|h\.?264|avc)\b/i.test(lower)) score += 60;
                    const hash = String(t.magnet || '').match(/btih:([a-f0-9]{40}|[a-z2-7]{32})/i)?.[1]?.toLowerCase();
                    const key = hash ? `bt:${hash}:${t.fileIdx ?? 'a'}` : String(t.magnet || '').split('&')[0];
                    return { t, score, seeds, key };
                })
                .filter(x => (x.seeds > 0 || x.t.seeds === '?') && !seen.has(x.key) && seen.add(x.key));
            scored.sort((a, b) => b.score - a.score);
            return scored.map(x => x.t);
        };

        const handleWatchOnline = (targetEp = null) => {
            let torrents = [];
            const s = selectedSeason || '1';
            const ep = targetEp || selectedEpisode || '1';
            if (targetEp) setSelectedEpisode(targetEp);

            if (seriesGroup?.type === 'series_group' && seriesGroup.seasons) {
                torrents = seriesGroup.seasons[s]?.[ep] || [];
            } else if (results?.qualities || results?.torrents) {
                torrents = results.qualities || results.torrents || [];
            }

            // Direct Playable Web Video (MP4 / WebM / M3U8) if available
            const directVideo = torrents.find(t => 
                t.url && 
                (t.url.startsWith('http://') || t.url.startsWith('https://')) && 
                (t.url.endsWith('.mp4') || t.url.endsWith('.webm') || t.url.includes('.m3u8'))
            );

            // Match Android's compact/fast auto-selection and keep ranked backups
            // ready for automatic failover if the first swarm cannot start.
            const rankedSources = !directVideo ? rankStreamSources(torrents) : [];
            const best = rankedSources[0];
            if (best) {
                startStreamAction(best, 'watch', rankedSources);
                return;
            }

            // Instant Online Stream without downloading
            setStreamInfo({
                url: directVideo ? directVideo.url : null,
                streamRequest: {
                    imdbId: movie.imdb_id || movie.id,
                    mediaType: movie.type || 'movie',
                    title: movie.name,
                    season: s,
                    episode: ep
                },
                title: movie.name,
                fileName: directVideo?.name || movie.name,
                season: s,
                episode: ep,
                movie: movie
            });
        };

        const renderDownloadOptionsModal = (torrentsList, isSeries = false, seasonsObj = null, currentSeason = null, currentEpisode = null, onSelectSeason = null, onSelectEpisode = null) => {
            if (!showDownloadModal) return null;

            const filteredTorrents = (torrentsList || []).filter(matchesAudioFilter);
            // An empty filter result means "none of that kind", not "show everything"
            const activeList = audioFilter === 'All' ? (torrentsList || []) : filteredTorrents;
            const torrentQualityTiers = getQualityTiers(activeList);

            // Direct site files (H.264 + AAC MP4, sound plays everywhere) and torrents
            // side by side; the site one is the fast choice when it exists.
            const cdnTiers = (omniData?.downloads || []).map(d => ({
                tierId: `cdn-${d.label}`,
                label: d.label,
                format: d.format || 'MP4',
                size: d.size,
                rawSize: d.rawSize,
                star: d.star,
                url: d.url,
                vipLocked: d.vipLocked,
                filename: d.filename,
                audioOk: true,
                source: 'Direct',
                isCdn: true
            }));
            const torTiers = torrentQualityTiers.map(q => ({ ...q, tierId: `tor-${q.tierId}`, source: 'Torrent', isCdn: false }));
            let displayTiers = [...cdnTiers, ...torTiers];

            // Placeholder tiers while sources load. Sizes used to be invented
            // ("1.2 GB"); show the real state instead.
            if (displayTiers.length === 0) {
                const pending = searching || omniLoading ? 'Finding sources…' : 'Not available';
                displayTiers = ['1080P', '720P', '480P'].map((id, i) => (
                    { tierId: id, label: id, format: 'MP4', size: pending, star: i === 0 }
                ));
            }

            // Direct first, then highest quality
            const tierRank = (t) => {
                const s = String(t.label || t.tierId || '').toUpperCase();
                if (/2160|4K/.test(s)) return 2160;
                const m = s.match(/(\d{3,4})P?/);
                return m ? parseInt(m[1], 10) : 0;
            };
            displayTiers = [...displayTiers].sort((a, b) => (b.isCdn ? 1 : 0) - (a.isCdn ? 1 : 0) || tierRank(b) - tierRank(a));

            const activeTier = displayTiers.find(q => q.tierId === selectedQualityTier)
                || displayTiers.find(q => q.isCdn && /1080/.test(q.label))
                || displayTiers.find(q => /1080/.test(q.label)) || displayTiers[0] || null;
            const activeTorrent = activeTier && !activeTier.isCdn ? activeTier.torrent : null;
            const inApp = typeof window !== 'undefined' && Boolean(window.flutter_inappwebview);

            const handleModalDownload = () => {
                const cdnTier = activeTier?.isCdn && activeTier?.url ? activeTier
                    : activeTier?.isCdn && activeTier?.vipLocked ? displayTiers.find(t => t.isCdn && t.url) : null;
                if (cdnTier) {
                    setShowDownloadModal(false);
                    const name = cdnTier.filename || `${movie.name}_${cdnTier.label}.mp4`;
                    const href = `${API_URL.replace(/\/api$/, '')}${cdnTier.url}`;
                    if (inApp) {
                        // Phone: Android's own download manager fetches it (no PC involved)
                        startStreamAction({ url: href, name, filename: cdnTier.filename }, 'download');
                        return;
                    }
                    // Desktop uses the same managed download queue as Android:
                    // progress, pause, resume, retry and file location stay in NightFlix.
                    setBufferModal({ status: 'queued', pending: true, fileName: name, title: movie.name, action: 'download' });
                    Promise.resolve(onDownload?.({ url: href, name, filename: name }))
                        .catch(() => null)
                        .then(data => setBufferModal(prev => prev && prev.status === 'queued' ? {
                            ...prev,
                            pending: false,
                            ok: data?.status === 'success',
                            existing: Boolean(data?.existing),
                            message: data?.message || '',
                        } : prev));
                    return;
                }

                if (activeTorrent) {
                    setShowDownloadModal(false);
                    startStreamAction(activeTorrent, 'download');
                    return;
                }

                // No source for this quality (yet). Previously this queued a fake
                // "btih:dummy" magnet, which can only fail in the engine.
                setShowDownloadModal(false);
                setBufferModal({
                    status: 'queued',
                    pending: false,
                    ok: false,
                    fileName: movie.name,
                    message: searching
                        ? 'Sources are still loading. Give it a few seconds and try again.'
                        : 'No download source was found for this quality. Try a different quality.'
                });
            };

            return (
                <div className="dl-modal-overlay" onClick={(e) => { if (e.target === e.currentTarget) setShowDownloadModal(false); }}>
                    <div className="dl-modal-dialog">
                        {/* Header: Title & Close Button (matches Image 1) */}
                        <div className="dl-options-header">
                            <span className="dl-options-title">Download Options</span>
                            <button className="dl-modal-close" onClick={() => setShowDownloadModal(false)} title="Close">✕</button>
                        </div>

                        {/* Section 1: Select Episode */}
                        {isSeries && seasonsObj && (
                            <div className="dl-section-block">
                                <div className="dl-section-header">
                                    <div className="dl-section-title-wrap">
                                        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.4">
                                            <line x1="3" y1="6" x2="21" y2="6"/>
                                            <line x1="3" y1="12" x2="21" y2="12"/>
                                            <line x1="3" y1="18" x2="21" y2="18"/>
                                        </svg>
                                        <span>Select Episode</span>
                                    </div>
                                    <button 
                                        type="button" 
                                        className="dl-pill-btn" 
                                        onClick={async () => {
                                            const eps = seasonsObj[currentSeason] || {};
                                            const id = movie.imdb_id || movie.id;
                                            setShowDownloadModal(false);
                                            setBufferModal({ status: 'queued', pending: true, fileName: `Season ${currentSeason}`, title: movie.name, action: 'download' });
                                            let queued = 0, missing = 0;
                                            for (const ep of sortEps(Object.keys(eps)).filter(e => e !== 'Pack')) {
                                                let list = eps[ep] || [];
                                                if (!list.length && String(id).startsWith('tt')) {
                                                    list = await fetch(`${API_URL}/episodeSources?imdb_id=${id}&season=${currentSeason}&episode=${ep}`)
                                                        .then(r => r.json()).then(d => d.torrents || []).catch(() => []);
                                                }
                                                const pool = list.filter(matchesAudioFilter);
                                                const tiers = getQualityTiers(pool.length ? pool : list);
                                                const best = (tiers.find(t => t.tierId === '1080P') || tiers.find(t => t.tierId === '720P') || tiers[0])?.torrent;
                                                if (!best) { missing++; continue; }
                                                const r = await Promise.resolve(onDownload?.(best)).catch(() => null);
                                                if (r?.status === 'success') queued++; else missing++;
                                            }
                                            setBufferModal(prev => prev && prev.status === 'queued' ? {
                                                ...prev, pending: false, ok: queued > 0,
                                                message: `${queued} episode${queued === 1 ? '' : 's'} of season ${currentSeason} queued${missing ? `, ${missing} had no source` : ''}.`,
                                            } : prev);
                                        }}
                                        title="Queue every episode of this season (best 1080p/720p source each)"
                                    >
                                        <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><rect x="3" y="3" width="18" height="18" rx="2" ry="2"/><polyline points="9 11 12 14 22 4"/></svg>
                                        Download season
                                    </button>
                                </div>

                                <div className="dl-season-container">
                                    <span className="dl-season-label">Season</span>
                                    <select 
                                        className="dl-season-select"
                                        value={currentSeason}
                                        onChange={(e) => onSelectSeason(e.target.value)}
                                    >
                                        {Object.keys(seasonsObj).sort((a,b) => parseInt(a) - parseInt(b)).map(s => (
                                            <option key={s} value={s}>Season {s}</option>
                                        ))}
                                    </select>
                                    <div className="dl-season-pills">
                                        <button className="dl-season-chip active" style={{cursor:'default'}}>
                                            Season {currentSeason}
                                        </button>
                                    </div>
                                </div>

                                <div className="dl-episodes-grid">
                                    {Object.keys(seasonsObj[currentSeason] || {}).sort((a,b) => (a==='Pack'?-1:b==='Pack'?1:parseInt(a)-parseInt(b))).map(ep => (
                                        <button
                                            key={ep}
                                            className={`dl-ep-btn ${currentEpisode === ep ? 'active' : ''}`}
                                            onClick={() => onSelectEpisode(ep)}
                                        >
                                            {ep}
                                        </button>
                                    ))}
                                </div>
                            </div>
                        )}

                        {/* Audio: site versions (Original / dubs) and the torrent dub filter */}
                        <div className="dl-section-block">
                            <div className="dl-section-header">
                                <div className="dl-section-title-wrap">
                                    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2"><path d="M11 5 6 9H2v6h4l5 4V5z"/><path d="M15.5 8.5a5 5 0 0 1 0 7"/></svg>
                                    <span>Audio</span>
                                </div>
                            </div>
                            {omniData?.dubs?.length > 0 && (
                                <div className="dl-sub-chips-wrap" style={{marginBottom:'10px'}}>
                                    {[...omniData.dubs].sort((a, b) => ({original:0, dub:1, sub:2}[a.kind] - {original:0, dub:1, sub:2}[b.kind])).map(d => (
                                        <button
                                            key={d.subjectId}
                                            type="button"
                                            className={`dl-sub-chip ${d.active ? 'active' : ''}`}
                                            onClick={() => !d.active && setOmniDub({ subjectId: d.subjectId, detailPath: d.detailPath })}
                                            title={d.kind === 'sub' ? 'Original audio with burned-in subtitles' : d.kind === 'dub' ? 'Dubbed audio' : 'Original audio'}
                                        >
                                            {d.kind === 'original' ? '🎬' : d.kind === 'dub' ? '🎙️' : '💬'} {d.name}
                                        </button>
                                    ))}
                                </div>
                            )}
                            <div className="audio-toggle-pills">
                                {[['All', 'All torrents'], ['Dub', '🎙️ Dubbed / Dual'], ['Sub', '💬 Original + Subs']].map(([id, label]) => (
                                    <button key={id} type="button" className={`audio-pill ${audioFilter === id ? 'active' : ''}`} onClick={() => setAudioFilter(id)}>
                                        {label} ({(torrentsList || []).filter(t => id === 'All' || (id === 'Dub' ? isDubTorrent(t) : !isDubTorrent(t))).length})
                                    </button>
                                ))}
                            </div>
                        </div>

                        {/* Section 2: Select Quality */}
                        <div className="dl-section-block">
                            <div className="dl-section-header">
                                <div className="dl-section-title-wrap">
                                    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2">
                                        <polygon points="23 7 16 12 23 17 23 7"/>
                                        <rect x="1" y="5" width="15" height="14" rx="2" ry="2"/>
                                    </svg>
                                    <span>Select Quality</span>
                                </div>
                                <span className="dl-pill-btn" style={{cursor:'default'}}>
                                    <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><polyline points="22 12 18 12 15 21 9 3 6 12 2 12"/></svg>
                                    Data Saver
                                </span>
                            </div>

                            <div className="dl-quality-grid">
                                {displayTiers.map(q => {
                                    const isSelected = activeTier?.tierId === q.tierId;
                                    return (
                                        <div 
                                            key={q.tierId}
                                            className={`dl-quality-card ${isSelected ? 'selected' : ''}`}
                                            onClick={() => setSelectedQualityTier(q.tierId)}
                                        >
                                            {q.star && <div className="dl-star-badge">⭐</div>}
                                            <div className="dl-q-name">{q.label}</div>
                                            <div className="dl-q-format">{q.source ? `${q.source} · ${q.format}` : q.format}</div>
                                            <div className="dl-q-size">{q.size}</div>
                                            {q.source === 'Torrent' && q.audioOk === false && (
                                                <div className="dl-q-format" style={{color:'#f5b942'}} title="Dolby/DTS audio is silent in Windows Media Player and browsers. NightFlix adds a stereo AAC track after the download finishes.">
                                                    🔊 {q.audioCodec?.replace('?', '') || 'Dolby'} · {inApp ? 'plays in app' : 'sound fixed after download'}
                                                </div>
                                            )}
                                        </div>
                                    );
                                })}
                            </div>
                            {searching && (
                                <div style={{display:'flex', alignItems:'center', gap:'6px', marginTop:'8px', fontSize:'0.78rem', color:'#00dfb6'}}>
                                    <div className="small-spinner" style={{width:'12px', height:'12px', borderWidth:'2px', borderColor:'rgba(0,223,182,0.3)', borderTopColor:'#00dfb6'}}></div>
                                    <span>Scanning high-speed seedbox sources in background...</span>
                                </div>
                            )}
                        </div>

                        {/* Section 3: Select Subtitle (matches Image 1) */}
                        <div className="dl-section-block">
                            <div className="dl-section-header">
                                <div className="dl-section-title-wrap">
                                    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2">
                                        <path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/>
                                    </svg>
                                    <span>Select Subtitle</span>
                                </div>
                            </div>

                            <div className="dl-sub-box">
                                {omniData?.captions && omniData.captions.length > 0 ? (
                                    <div className="dl-sub-chips-wrap">
                                        {omniData.captions.map((cap, idx) => (
                                            <a 
                                                key={idx} 
                                                href={cap.url} 
                                                target="_blank" 
                                                rel="noreferrer"
                                                className="dl-sub-chip active"
                                                title={`Download ${cap.lanName || cap.lan} Subtitles (.srt)`}
                                                style={{textDecoration:'none'}}
                                            >
                                                📝 {cap.lanName || cap.lan} (.srt)
                                            </a>
                                        ))}
                                    </div>
                                ) : extSubs.length > 0 ? (
                                    <div className="dl-sub-chips-wrap">
                                        {extSubs.slice(0, 24).map(s => (
                                            <a key={s.lang} href={s.url} target="_blank" rel="noreferrer" className="dl-sub-chip active"
                                               title={`OpenSubtitles · ${s.lang} (.srt) — save next to the video with the same name`} style={{textDecoration:'none'}}>
                                                📝 {s.lang.toUpperCase()} (.srt)
                                            </a>
                                        ))}
                                    </div>
                                ) : (
                                    <div className="dl-sub-empty">
                                        <svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8">
                                            <path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/>
                                        </svg>
                                        <span>No subtitles available</span>
                                    </div>
                                )}
                            </div>
                        </div>

                        {/* Section 4: Modal Action Button (1-Click Simple Download) */}
                        <div style={{marginTop: '22px'}}>
                            <button 
                                className="btn-dl-download"
                                style={{width:'100%', height:'52px', fontSize:'1.05rem', borderRadius:'12px', fontWeight:'700', letterSpacing:'0.3px'}}
                                onClick={handleModalDownload}
                                disabled={!activeTier}
                            >
                                <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5">
                                    <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/>
                                    <polyline points="7 10 12 15 17 10"/>
                                    <line x1="12" x2="12" y1="15" y2="3"/>
                                </svg>
                                Download MP4 {activeTier ? `(${activeTier.label} • ${activeTier.size})` : ''}
                            </button>
                        </div>
                    </div>
                </div>
            );
        };

        const parseStreamInfo = (t) => {
            const raw = t.name || t.title || '';
            
            // 1. Resolution / Quality (Supporting 4K, 1080p, 720p, 480p SD)
            let quality = 'HD';
            let qualityBadgeClass = 'q-hd';
            if (/2160p|4k|uhd/i.test(raw) || t.quality === '4K') {
                quality = '4K UHD';
                qualityBadgeClass = 'q-4k';
            } else if (/1080p|fhd/i.test(raw) || t.quality === '1080p') {
                quality = '1080p FHD';
                qualityBadgeClass = 'q-1080p';
            } else if (/720p/i.test(raw) || t.quality === '720p') {
                quality = '720p HD';
                qualityBadgeClass = 'q-720p';
            } else if (/480p|420p|360p|576p|\bsd\b|dvdrip/i.test(raw) || t.quality === '480p') {
                quality = '480p SD';
                qualityBadgeClass = 'q-sd';
            }

            // 2. Release Group
            let group = null;
            const leadingGroup = raw.match(/^\[([a-zA-Z0-9_\-\.\s]+)\]/);
            if (leadingGroup) {
                group = leadingGroup[1].trim();
            } else {
                const trailingBracket = raw.match(/\[([a-zA-Z0-9_\-\.\s]+)\]\s*(?:\.[a-zA-Z0-9]+)?$/);
                if (trailingBracket) {
                    group = trailingBracket[1].trim();
                } else {
                    const hyphenGroup = raw.match(/-([a-zA-Z0-9_\-]+)(?:\s*\(.*?\))?(?:\.[a-zA-Z0-9]+)?$/);
                    if (hyphenGroup) {
                        group = hyphenGroup[1].trim();
                    }
                }
            }
            if (group && /^(1080p|720p|4k|2160p|multi-subs|weekly|mkv|mp4|x264|x265|hevc|bluray|web-?dl)$/i.test(group)) {
                group = null;
            }

            // 3. Source Platform
            const sources = [];
            if (/bili/i.test(raw)) sources.push('Bilibili');
            else if (/\bcr\b|crunchyroll/i.test(raw)) sources.push('Crunchyroll');
            else if (/iqiyi/i.test(raw)) sources.push('iQIYI');
            else if (/hidive/i.test(raw)) sources.push('HIDIVE');
            else if (/amzn|prime/i.test(raw)) sources.push('Prime Video');
            else if (/\bnf\b|netflix/i.test(raw)) sources.push('Netflix');
            else if (/atvp|apple/i.test(raw)) sources.push('Apple TV+');
            else if (/dsnp|disney/i.test(raw)) sources.push('Disney+');

            if (/remux/i.test(raw)) sources.push('BluRay Remux');
            else if (/bluray|bdrip/i.test(raw)) sources.push('BluRay');
            else if (/web-?dl/i.test(raw)) sources.push('WEB-DL');
            else if (/webrip/i.test(raw)) sources.push('WebRip');
            else if (/hdtv/i.test(raw)) sources.push('HDTV');

            const sourceTag = sources.length > 0 ? sources.join(' • ') : (t.source || 'Web Stream');

            // 4. Video Codecs & Features
            const videoTags = [];
            if (/10bit|10-bit/i.test(raw)) videoTags.push('10-bit');
            if (/hevc|x265|h\.?265/i.test(raw)) videoTags.push('HEVC');
            else if (/x264|h\.?264|avc/i.test(raw)) videoTags.push('H.264');
            else if (/av1/i.test(raw)) videoTags.push('AV1');

            if (/dolby[\s\.]*vision|\bdv\b/i.test(raw)) videoTags.push('Dolby Vision');
            if (/hdr10\+/i.test(raw)) videoTags.push('HDR10+');
            else if (/hdr/i.test(raw)) videoTags.push('HDR');
            if (/ai[\s\.]*upscale/i.test(raw)) videoTags.push('AI Upscale');
            if (/unrated/i.test(raw)) videoTags.push('Unrated');

            // 5. Audio & Subtitles
            const audioTags = [];
            if (/atmos/i.test(raw)) audioTags.push('Dolby Atmos');
            if (/truehd/i.test(raw)) audioTags.push('TrueHD 7.1');
            else if (/7\.1/i.test(raw)) audioTags.push('7.1 Audio');
            else if (/ddp?5\.1|5\.1/i.test(raw)) audioTags.push('5.1 Surround');
            else if (/aac2?\.0|aac/i.test(raw)) audioTags.push('AAC 2.0');

            let audioCategory = 'Original';
            if (t.langs?.length) audioTags.push(t.langs.join(' / '));
            if (t.audioOk === false) audioTags.push(`${t.audioCodec || 'Dolby'} audio (no sound in some players)`);
            if (t.audio === 'Multi Audio') {
                audioTags.push('Multi Audio');
                audioCategory = 'Multi Audio';
            } else if (/dual[\s\.]*audio/i.test(raw) || t.audio === 'Dual Audio') {
                audioTags.push('Dual Audio');
                audioCategory = 'Dual Audio';
            } else if (/dub|dubbed/i.test(raw) || t.audio === 'Dubbed') {
                audioTags.push('Dubbed');
                audioCategory = 'Dubbed';
            } else if (/multi-?subs?/i.test(raw)) {
                audioTags.push('Multi-Subs');
                audioCategory = 'Multi-Subs';
            } else if (/eng-?subs?|english/i.test(raw)) {
                audioTags.push('English Subs');
                audioCategory = 'English';
            } else if (/subfrench|vostfr/i.test(raw)) {
                audioTags.push('VOSTFR (French)');
                audioCategory = 'French';
            } else if (/latino|español|spanish/i.test(raw)) {
                audioTags.push('Latino / Spanish');
                audioCategory = 'Latino/Spanish';
            }

            // 6. Seeds & Swarm Health
            let seedsNum = 0;
            if (typeof t.seeds === 'number') seedsNum = t.seeds;
            else if (typeof t.seeds === 'string') {
                const m = t.seeds.match(/\d+/);
                if (m) seedsNum = parseInt(m[0], 10);
            }

            let speedBadge = null;
            let speedClass = '';
            if (seedsNum >= 100) {
                speedBadge = '⚡ Ultra Fast';
                speedClass = 'speed-ultra';
            } else if (seedsNum >= 20) {
                speedBadge = '⚡ Fast';
                speedClass = 'speed-fast';
            }

            // 7. Size in Gigabytes & Streamability Rating
            let sizeNumGB = 0;
            const sizeStr = t.size || '';
            const sizeMatch = sizeStr.match(/([0-9\.]+)\s*(GB|MB|GiB|MiB)/i);
            if (sizeMatch) {
                const val = parseFloat(sizeMatch[1]);
                const unit = sizeMatch[2].toUpperCase();
                if (unit.startsWith('G')) sizeNumGB = val;
                else if (unit.startsWith('M')) sizeNumGB = val / 1024;
            }

            let sizeBadge = null;
            let sizeBadgeClass = '';
            if (sizeNumGB > 0 && sizeNumGB <= 2.8) {
                sizeBadge = '⚡ Fast Stream (< 3GB)';
                sizeBadgeClass = 'size-fast';
            } else if (sizeNumGB > 12.0) {
                sizeBadge = '⚠️ Heavy (20GB+)';
                sizeBadgeClass = 'size-heavy';
            }

            // 8. Clean Title Generation
            let cleanTitle = '';
            const seMatch = raw.match(/S(\d+)E(\d+)/i) || raw.match(/(\d+)x(\d+)/i);
            if (seMatch) {
                const epNum = parseInt(seMatch[2], 10);
                cleanTitle = `Episode ${epNum} • ${sourceTag}`;
            } else if (/S(\d+)\s*(Complete|Season|Pack)/i.test(raw)) {
                cleanTitle = `Full Season Batch • ${sourceTag}`;
            } else {
                const parts = [quality];
                if (sourceTag && sourceTag !== 'Web Stream') parts.push(sourceTag);
                if (videoTags.includes('Dolby Vision')) parts.push('Dolby Vision');
                else if (videoTags.includes('HDR10+')) parts.push('HDR10+');
                else if (videoTags.includes('HDR')) parts.push('HDR');
                if (videoTags.includes('AI Upscale')) parts.push('AI Upscale');
                if (videoTags.includes('Unrated')) parts.push('Unrated');
                
                cleanTitle = parts.join(' • ');
                if (cleanTitle === quality) {
                    cleanTitle = `${quality} • High Speed Swarm`;
                }
            }

            return {
                quality,
                qualityBadgeClass,
                group,
                sourceTag,
                videoTags,
                audioTags,
                audioCategory,
                seedsNum,
                speedBadge,
                speedClass,
                sizeNumGB,
                sizeBadge,
                sizeBadgeClass,
                cleanTitle,
                rawTitle: raw
            };
        };

        const renderTorrents = (torrents) => {
            if (!torrents || torrents.length === 0) {
                return <p style={{color:'#aaa', padding: '24px 0', textAlign: 'center'}}>No stream sources found for this selection.</p>;
            }

            // 1. Parse and extract structured metadata
            const parsedList = torrents.map(t => ({
                torrent: t,
                info: parseStreamInfo(t)
            }));

            // 2. Compute available counts
            const counts = {
                All: parsedList.length,
                Compact: parsedList.filter(item => item.info.sizeNumGB > 0 && item.info.sizeNumGB <= 3.0).length,
                '4K': parsedList.filter(item => item.info.quality.includes('4K')).length,
                '1080p': parsedList.filter(item => item.info.quality.includes('1080p')).length,
                '720p': parsedList.filter(item => item.info.quality.includes('720p')).length,
                '480p': parsedList.filter(item => item.info.quality.includes('480p') || item.info.quality === 'HD').length,
            };

            const availableAudios = Array.from(new Set(parsedList.map(item => item.info.audioCategory).filter(Boolean)));

            // 3. Filter
            let filtered = parsedList;
            if (qualityFilter === 'Compact') {
                filtered = filtered.filter(item => item.info.sizeNumGB > 0 && item.info.sizeNumGB <= 3.0);
            } else if (qualityFilter === '480p' || qualityFilter === 'SD') {
                filtered = filtered.filter(item => item.info.quality.includes('480p') || item.info.quality === 'HD');
            } else if (qualityFilter !== 'All') {
                filtered = filtered.filter(item => item.info.quality.includes(qualityFilter));
            }
            if (audioFilter !== 'All') {
                filtered = filtered.filter(item => matchesAudioFilter(item.torrent));
            }

            // 4. Sort: Prioritize healthy, fast & streamable files over 20GB-55GB monsters!
            filtered.sort((a, b) => {
                if (qualityFilter === '4K') {
                    return b.info.seedsNum - a.info.seedsNum;
                }
                const aHeavy = a.info.sizeNumGB > 12.0 ? 3000 : 0;
                const bHeavy = b.info.sizeNumGB > 12.0 ? 3000 : 0;
                return (b.info.seedsNum - bHeavy) - (a.info.seedsNum - aHeavy);
            });

            // 5. Group by Resolution / Quality category
            const qualityGroups = {};
            filtered.forEach(item => {
                const qKey = item.info.quality;
                if (!qualityGroups[qKey]) qualityGroups[qKey] = [];
                qualityGroups[qKey].push(item);
            });

            const groupOrder = ['4K UHD', '1080p FHD', '720p HD', '480p SD', 'HD'];
            const activeGroupKeys = Object.keys(qualityGroups).sort((a, b) => {
                const idxA = groupOrder.indexOf(a);
                const idxB = groupOrder.indexOf(b);
                return (idxA === -1 ? 99 : idxA) - (idxB === -1 ? 99 : idxB);
            });

            return (
                <div className="streams-container">
                    {/* Quality, Size & Audio Filter Bar */}
                    <div className="streams-filter-bar">
                        <div className="filter-pills-wrap">
                            <button
                                className={`filter-pill ${qualityFilter === 'All' ? 'active' : ''}`}
                                onClick={() => setQualityFilter('All')}
                            >
                                All Streams ({counts.All})
                            </button>
                            {counts.Compact > 0 && (
                                <button
                                    className={`filter-pill ${qualityFilter === 'Compact' ? 'active' : ''}`}
                                    onClick={() => setQualityFilter('Compact')}
                                    style={{ borderColor: 'rgba(74, 222, 128, 0.4)', color: qualityFilter === 'Compact' ? '#000' : '#4ade80' }}
                                >
                                    ⚡ Fast / Compact (&lt; 3GB) ({counts.Compact})
                                </button>
                            )}
                            {counts['4K'] > 0 && (
                                <button
                                    className={`filter-pill ${qualityFilter === '4K' ? 'active' : ''}`}
                                    onClick={() => setQualityFilter('4K')}
                                >
                                    💎 4K UHD ({counts['4K']})
                                </button>
                            )}
                            {counts['1080p'] > 0 && (
                                <button
                                    className={`filter-pill ${qualityFilter === '1080p' ? 'active' : ''}`}
                                    onClick={() => setQualityFilter('1080p')}
                                >
                                    🌟 1080p FHD ({counts['1080p']})
                                </button>
                            )}
                            {counts['720p'] > 0 && (
                                <button
                                    className={`filter-pill ${qualityFilter === '720p' ? 'active' : ''}`}
                                    onClick={() => setQualityFilter('720p')}
                                >
                                    📺 720p HD ({counts['720p']})
                                </button>
                            )}
                            {counts['480p'] > 0 && (
                                <button
                                    className={`filter-pill ${qualityFilter === '480p' ? 'active' : ''}`}
                                    onClick={() => setQualityFilter('480p')}
                                >
                                    📱 480p SD ({counts['480p']})
                                </button>
                            )}
                        </div>

                        {availableAudios.length > 1 && (
                            <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                                <span style={{ fontSize: '0.82rem', color: '#888', fontWeight: '600' }}>Audio:</span>
                                <select
                                    value={audioFilter}
                                    onChange={e => setAudioFilter(e.target.value)}
                                    className="modern-select"
                                    style={{ padding: '4px 10px', fontSize: '0.82rem' }}
                                >
                                    <option value="All">All Audio & Subs</option>
                                    {availableAudios.map(a => <option key={a} value={a}>{a}</option>)}
                                </select>
                            </div>
                        )}
                    </div>

                    {filtered.length === 0 ? (
                        <p style={{color:'#aaa', padding: '24px 0', textAlign: 'center'}}>No streams match your filter.</p>
                    ) : (
                        activeGroupKeys.map(qKey => (
                            <div className="stream-group-section" key={qKey}>
                                <div className="stream-group-title">
                                    <span>{qKey === '4K UHD' ? '💎 4K Ultra HD' : qKey === '1080p FHD' ? '🌟 1080p Full HD' : qKey === '720p HD' ? '📺 720p HD' : '📱 480p SD & Standard'}</span>
                                    <span className="stream-group-count">{qualityGroups[qKey].length} available</span>
                                </div>
                                <div className="stream-card-list">
                                    {qualityGroups[qKey].map(({ torrent: t, info }, i) => (
                                        <div className="stream-card" key={i} title={info.rawTitle}>
                                            <div className="stream-card-left">
                                                <div className="stream-card-header">
                                                    <span className={`badge-stream-quality ${info.qualityBadgeClass}`}>
                                                        {info.quality}
                                                    </span>
                                                    <span className="stream-title-text">
                                                        {info.cleanTitle}
                                                    </span>
                                                    {info.group && (
                                                        <span className="badge-group">
                                                            {info.group}
                                                        </span>
                                                    )}
                                                </div>

                                                <div className="stream-card-pills">
                                                    {info.videoTags.map((v, idx) => (
                                                        <span className="stream-pill tech" key={idx}>{v}</span>
                                                    ))}
                                                    {info.audioTags.map((a, idx) => (
                                                        <span className="stream-pill audio" key={idx}>{a}</span>
                                                    ))}
                                                    {info.speedBadge && (
                                                        <span className={`stream-pill ${info.speedClass}`}>
                                                            {info.speedBadge}
                                                        </span>
                                                    )}
                                                </div>

                                                <div className="stream-card-stats">
                                                    {t.size && t.size !== 'Unknown' && (
                                                        <span>💾 {t.size}</span>
                                                    )}
                                                    {info.sizeBadge && (
                                                        <span className={`stream-pill ${info.sizeBadgeClass}`}>
                                                            {info.sizeBadge}
                                                        </span>
                                                    )}
                                                    <span>👤 {t.seeds || info.seedsNum || '?'} Seeds</span>
                                                    {info.rawTitle && (
                                                        <span className="stream-raw-hint" title={info.rawTitle}>
                                                            {info.rawTitle.length > 55 ? info.rawTitle.substring(0, 52) + '...' : info.rawTitle}
                                                        </span>
                                                    )}
                                                </div>
                                            </div>

                                            <div className="stream-card-actions">
                                                <button 
                                                    className="btn-stream-watch" 
                                                    onClick={() => startStreamAction(t, 'watch')} 
                                                    disabled={streamLoading}
                                                >
                                                    <svg width="15" height="15" viewBox="0 0 24 24" fill="currentColor">
                                                        <polygon points="5 3 19 12 5 21 5 3"></polygon>
                                                    </svg>
                                                    Watch
                                                </button>
                                                <button 
                                                    className="btn-stream-download" 
                                                    onClick={() => startStreamAction(t, 'download')}
                                                    title="Download directly to browser"
                                                >
                                                    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5">
                                                        <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/>
                                                        <polyline points="7 10 12 15 17 10"/>
                                                        <line x1="12" x2="12" y1="15" y2="3"/>
                                                    </svg>
                                                    Download
                                                </button>
                                            </div>
                                        </div>
                                    ))}
                                </div>
                            </div>
                        ))
                    )}
                </div>
            );
        };

        const renderSeriesUI = (group) => {
            if (!group || !group.seasons) return null;
            const seasons = Object.keys(group.seasons).sort((a,b) => parseInt(a) - parseInt(b));
            if (seasons.length === 0) return <p style={{padding:'16px', color:'#aaa'}}>No seasons found.</p>;
            
            const currentSeason = selectedSeason && group.seasons[selectedSeason] ? selectedSeason : seasons[0];
            const episodes = Object.keys(group.seasons[currentSeason] || {}).sort((a,b) => (a==='Pack'?-1:b==='Pack'?1:parseInt(a)-parseInt(b)));
            const currentEpisode = selectedEpisode && group.seasons[currentSeason]?.[selectedEpisode] ? selectedEpisode : (episodes[0] || '1');
            const currentTorrents = group.seasons[currentSeason]?.[currentEpisode] || [];

            return (
                <div className="series-ui-clean">
                    {/* Quick Episode & Audio Selector (clean videodownloader.site inspired) */}
                    <div className="quick-ep-card">
                        <div className="quick-ep-header">
                            <div className="quick-ep-title">
                                <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.4">
                                    <line x1="3" y1="6" x2="21" y2="6"/>
                                    <line x1="3" y1="12" x2="21" y2="12"/>
                                    <line x1="3" y1="18" x2="21" y2="18"/>
                                </svg>
                                <span>Select Episode (Season {currentSeason})</span>
                            </div>

                            {/* Anime / Series Audio Filter (English Dub vs Japanese Sub) */}
                            <div className="audio-toggle-pills">
                                <button 
                                    className={`audio-pill ${audioFilter === 'All' ? 'active' : ''}`}
                                    onClick={() => setAudioFilter('All')}
                                >
                                    All
                                </button>
                                <button 
                                    className={`audio-pill ${audioFilter === 'Dub' ? 'active' : ''}`}
                                    onClick={() => setAudioFilter('Dub')}
                                >
                                    🎙️ Dubbed / Dual
                                </button>
                                <button 
                                    className={`audio-pill ${audioFilter === 'Sub' ? 'active' : ''}`}
                                    onClick={() => setAudioFilter('Sub')}
                                >
                                    💬 Original + Subs
                                </button>
                            </div>
                        </div>

                        {/* Season selector */}
                        {seasons.length > 1 && (
                            <div className="season-tabs" style={{marginBottom:'14px'}}>
                                {seasons.map(s => (
                                    <button
                                        key={s}
                                        className={`season-tab ${currentSeason === s ? 'active' : ''}`}
                                        onClick={() => {
                                            setSelectedSeason(s);
                                            const newEps = Object.keys(group.seasons[s] || {}).sort((a,b) => (a==='Pack'?-1:b==='Pack'?1:parseInt(a)-parseInt(b)));
                                            setSelectedEpisode(newEps[0] || '1');
                                        }}
                                    >
                                        Season {s}
                                    </button>
                                ))}
                            </div>
                        )}

                        {/* Episodes Pills Row */}
                        <div className="dl-episodes-grid" style={{marginBottom:'18px'}}>
                            {episodes.map(ep => {
                                const isCurrent = currentEpisode === ep;
                                return (
                                    <button
                                        key={ep}
                                        className={`dl-ep-btn ${isCurrent ? 'active' : ''}`}
                                        onClick={() => setSelectedEpisode(ep)}
                                        title={episodeInfo(currentSeason, ep)?.name || `Episode ${ep}`}
                                    >
                                        {ep}
                                    </button>
                                );
                            })}
                        </div>

                        {/* Selected Episode Action Row */}
                        <div className="selected-ep-actions-row">
                            <div className="selected-ep-info">
                                <span className="selected-ep-label">
                                    Selected: <strong>Episode {currentEpisode}</strong>
                                    {episodeInfo(currentSeason, currentEpisode)?.name && (
                                        <span className="selected-ep-name"> · {episodeInfo(currentSeason, currentEpisode).name}</span>
                                    )}
                                </span>
                                {episodeInfo(currentSeason, currentEpisode)?.overview && (
                                    <p className="selected-ep-overview">{episodeInfo(currentSeason, currentEpisode).overview}</p>
                                )}
                                <div className="quick-quality-chips">
                                    {currentTorrents.length === 0 && (() => {
                                        const st = epLoading[`${currentSeason}:${currentEpisode}`];
                                        return (
                                            <span className="quick-q-chip" style={{opacity: 0.8}}>
                                                {st === 'empty' ? 'No torrents for this episode. Try Download Options for the site version.'
                                                    : st === 'failed' ? 'Source lookup failed. Switch to another episode and back to retry.'
                                                    : 'Finding sources…'}
                                            </span>
                                        );
                                    })()}
                                    {getQualityTiers(currentTorrents).slice(0, 4).map(q => (
                                        <span key={q.tierId} className="quick-q-chip">
                                            {q.label} ({q.size})
                                        </span>
                                    ))}
                                </div>
                            </div>

                            <div style={{display:'flex', gap:'10px'}}>
                                <button 
                                    className="btn-main-watch" 
                                    style={{padding:'10px 22px', fontSize:'0.95rem'}}
                                    onClick={() => handleWatchOnline(currentEpisode)}
                                >
                                    <svg width="16" height="16" viewBox="0 0 24 24" fill="currentColor">
                                        <polygon points="5 3 19 12 5 21 5 3"></polygon>
                                    </svg>
                                    Watch Online
                                </button>
                                <button 
                                    className="btn-main-download-opt"
                                    style={{padding:'10px 20px', fontSize:'0.95rem'}}
                                    onClick={() => setShowDownloadModal(true)}
                                >
                                    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5">
                                        <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/>
                                        <polyline points="7 10 12 15 17 10"/>
                                        <line x1="12" x2="12" y1="15" y2="3"/>
                                    </svg>
                                    Download Options
                                </button>
                            </div>
                        </div>
                    </div>

                    {/* Advanced Swarm Releases (discreet toggle) */}
                    <div style={{marginTop:'12px', textAlign:'right'}}>
                        <button
                            onClick={() => setShowAdvancedSwarm(!showAdvancedSwarm)}
                            style={{background:'none', border:'none', color:'#8fa3b0', fontSize:'0.8rem', cursor:'pointer', textDecoration:'underline'}}
                        >
                            {showAdvancedSwarm ? '▲ Hide Advanced Swarm Sources' : '▼ Show Advanced Swarm Sources'}
                        </button>
                    </div>
                    {showAdvancedSwarm && renderTorrents(currentTorrents)}
                </div>
            );
        };

        return (
          <div className="details-page">
            {streamInfo && (
                (() => {
                    const s = String(streamInfo.season || selectedSeason || '1');
                    const ep = String(streamInfo.episode || selectedEpisode || '1');
                    // Next episode in this season that has sources
                    const eps = Object.keys(results?.seasons?.[s] || {}).filter(e => e !== 'Pack').sort((a, b) => Number(a) - Number(b));
                    const i = eps.indexOf(ep);
                    const nextEp = i >= 0 && i < eps.length - 1 ? eps[i + 1] : null;
                    const nextName = nextEp && episodeInfo(s, nextEp)?.name;
                    return (
                        <VideoPlayer
                            key={streamInfo.url || `${s}:${ep}`}
                            url={streamInfo.url}
                            streamCandidate={streamInfo.streamCandidate}
                            streamCandidates={streamInfo.streamCandidates}
                            title={streamInfo.title || movie.name}
                            fileName={streamInfo.fileName}
                            poster={movie.background || movie.poster}
                            onClose={() => setStreamInfo(null)}
                            movie={movie}
                            season={s}
                            episode={ep}
                            episodeTitle={episodeInfo(s, ep)?.name}
                            onNext={nextEp ? () => { setStreamInfo(null); handleWatchOnline(nextEp); } : undefined}
                            nextLabel={nextEp ? `E${nextEp}${nextName ? ` · ${nextName}` : ''}` : undefined}
                        />
                    );
                })()
            )}

            {/* Download Options Modal (exact copy from videodownloader.site template) */}
            {showDownloadModal && renderDownloadOptionsModal(
                isSeries && seriesGroup?.seasons ? (seriesGroup.seasons[currentSel().s]?.[currentSel().ep] || []) : (results?.qualities || results?.torrents || []),
                isSeries,
                seriesGroup?.seasons,
                currentSel().s || selectedSeason,
                currentSel().ep || selectedEpisode,
                (s) => {
                    setSelectedSeason(s);
                    if (seriesGroup?.seasons?.[s]) {
                        setSelectedEpisode(sortEps(Object.keys(seriesGroup.seasons[s]))[0] || '1');
                    }
                },
                (ep) => setSelectedEpisode(ep)
            )}

            {bufferModal?.status === 'queued' && (
                <div className="buffer-modal-overlay" onClick={cancelBufferModal}>
                    <div className="buffer-modal-card dl-queued-card" onClick={e => e.stopPropagation()} role="dialog" aria-live="polite">
                        {bufferModal.pending ? (
                            <>
                                <div className="small-spinner dl-queued-spinner"></div>
                                <h3>Adding to Downloads…</h3>
                                <p className="dl-queued-file" title={bufferModal.fileName}>{bufferModal.fileName}</p>
                            </>
                        ) : bufferModal.ok ? (
                            <>
                                <div className="dl-queued-icon">✓</div>
                                <h3>{bufferModal.browser ? 'Downloading in your browser' : bufferModal.existing ? 'Already downloading' : 'Added to Downloads'}</h3>
                                <p className="dl-queued-file" title={bufferModal.fileName}>{bufferModal.fileName}</p>
                                <p className="dl-queued-hint">{bufferModal.message || 'It keeps downloading in the background. Track progress, pause or play it from the Downloads page.'}</p>
                                <div className="dl-queued-actions">
                                    {!bufferModal.browser && <button className="dl-queued-btn dl-queued-btn--primary" onClick={() => { cancelBufferModal(); onOpenDownloads?.(); }}>View downloads</button>}
                                    <button className="dl-queued-btn" onClick={cancelBufferModal}>Keep browsing</button>
                                </div>
                            </>
                        ) : (
                            <>
                                <div className="dl-queued-icon dl-queued-icon--error">!</div>
                                <h3>Couldn't start the download</h3>
                                <p className="dl-queued-hint">{bufferModal.message || 'The download engine did not respond.'}</p>
                                <div className="dl-queued-actions">
                                    <button className="dl-queued-btn" onClick={cancelBufferModal}>Close</button>
                                </div>
                            </>
                        )}
                    </div>
                </div>
            )}
            {bufferModal && bufferModal.status !== 'queued' && (
                <div className="buffer-modal-overlay">
                    <div className="buffer-modal-card">
                        <div className="buffer-modal-top">
                            <div className="buffer-modal-title">
                                {bufferModal.status === 'error' ? (
                                    <span style={{color:'#ef4444', fontSize:'1.2rem'}}>⚠️</span>
                                ) : (
                                    <div className="small-spinner" style={{width:'18px', height:'18px', borderWidth:'2px', borderColor:'rgba(0,223,182,0.3)', borderTopColor:'#00dfb6'}}></div>
                                )}
                                <span>
                                    {bufferModal.status === 'error' 
                                        ? 'Swarm Connection Issue'
                                        : bufferModal.status === 'ready' 
                                            ? 'Download Ready & Verified!' 
                                            : bufferModal.action === 'watch' 
                                                ? 'Preparing Instant Stream...' 
                                                : 'Downloading Video to Browser...'}
                                </span>
                            </div>
                            <button className="btn-buffer-cancel" onClick={cancelBufferModal}>✕ Close</button>
                        </div>

                        <div className="buffer-file-name" title={bufferModal.fileName}>
                            📄 {bufferModal.fileName}
                        </div>

                        {bufferModal.status === 'error' ? (
                            <div style={{padding:'14px', background:'rgba(239, 68, 68, 0.1)', border:'1px solid rgba(239, 68, 68, 0.3)', borderRadius:'10px', color:'#fca5a5', fontSize:'0.85rem', lineHeight:'1.5', textAlign:'center'}}>
                                {bufferModal.message || 'Could not connect to peers. You can open directly in your desktop torrent client below.'}
                            </div>
                        ) : (
                            <>
                                <div className="buffer-progress-bar">
                                    <div className="buffer-progress-fill" style={{width: `${Math.max(8, bufferModal.progress)}%`}}></div>
                                </div>

                                <div className="buffer-stats-grid">
                                    <div className="buffer-stat-item">
                                        <span className="buffer-stat-label">Progress</span>
                                        <span className="buffer-stat-val">{bufferModal.progress}%</span>
                                    </div>
                                    <div className="buffer-stat-item">
                                        <span className="buffer-stat-label">Speed</span>
                                        <span className="buffer-stat-val">{bufferModal.speed}</span>
                                    </div>
                                    <div className="buffer-stat-item">
                                        <span className="buffer-stat-label">Swarm Health</span>
                                        <span className="buffer-stat-val">{bufferModal.seeds} Seeds</span>
                                    </div>
                                </div>

                                <div style={{fontSize:'0.82rem', color:'#8fa3b0', textAlign:'center', marginTop:'-4px'}}>
                                    {bufferModal.status === 'ready'
                                        ? (bufferModal.action === 'watch' ? 'Ready. Starting playback…' : 'Download complete! Saved to your download folder.')
                                        : bufferModal.message || 'Connecting to the swarm…'}
                                </div>
                            </>
                        )}

                        {/* Direct Torrent Client fallback buttons */}
                        <div style={{display:'flex', gap:'8px', marginTop:'8px', flexWrap:'wrap'}}>
                            {bufferModal.downloadUrl && (
                                <a
                                    href={bufferModal.downloadUrl}
                                    download={bufferModal.fileName}
                                    className="btn-main-watch"
                                    style={{
                                        flex: '1 1 100%', 
                                        padding: '10px', 
                                        fontSize: '0.88rem', 
                                        textAlign: 'center', 
                                        textDecoration: 'none',
                                        background: '#10b981',
                                        color: '#fff',
                                        borderRadius: '8px',
                                        fontWeight: 'bold',
                                        display: 'block'
                                    }}
                                >
                                    ⬇ Click here if download didn't start automatically
                                </a>
                            )}
                            {bufferModal.targetUrl && (
                                <>
                                    <button
                                        type="button"
                                        className="btn-buffer-cancel"
                                        style={{flex:'1 1 auto', padding:'8px 12px', fontSize:'0.8rem', background:'rgba(229,9,20,0.12)', border:'1px solid rgba(229,9,20,0.3)', color:'#ff4b59', cursor:'pointer'}}
                                        onClick={() => { window.location.href = bufferModal.targetUrl; }}
                                    >
                                        ⚡ Open in Torrent App
                                    </button>
                                    <button
                                        type="button"
                                        className="btn-buffer-cancel"
                                        style={{flex:'1 1 auto', padding:'8px 12px', fontSize:'0.8rem', cursor:'pointer'}}
                                        onClick={() => { navigator.clipboard?.writeText(bufferModal.targetUrl); alert('Magnet link copied to clipboard!'); }}
                                    >
                                        📋 Copy Magnet
                                    </button>
                                </>
                            )}
                        </div>
                    </div>
                </div>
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
                        {movie.logo && !logoFailed
                            ? <h1 className="details-title details-title-logo"><img src={movie.logo} alt={movie.name} onError={() => setLogoFailed(true)} /></h1>
                            : <h1 className="details-title">{movie.name}</h1>}
                        <div className="details-badges">
                            <span className="badge-year">{movie.year || movie.releaseInfo}</span>
                            {movie.runtime && <span className="badge-year">{movie.runtime}</span>}
                            {(results?.type === 'series_group' || movie.type === 'series') && (
                                <span className="badge" style={{background: 'rgba(229, 9, 20, 0.15)', color: '#ff4d58', borderColor: 'rgba(229, 9, 20, 0.3)'}}>📺 TV Series</span>
                            )}
                            {movie.imdbRating && <span className="badge-rating">⭐ {movie.imdbRating}</span>}
                            {movie.genres && movie.genres.map(g => <span key={g} className="badge-genre">{g}</span>)}
                        </div>
                        {movie.tagline && <p className="details-tagline">{movie.tagline}</p>}
                        <p className="details-plot">{movie.description || (meta ? "No plot available." : "Loading details…")}</p>
                        {(movie.director?.length || movie.cast?.length) ? (
                            <div className="details-credits">
                                {movie.director?.length > 0 && <div><span>Director</span> {movie.director.slice(0, 2).join(', ')}</div>}
                                {movie.cast?.length > 0 && <div><span>Starring</span> {movie.cast.slice(0, 5).join(', ')}</div>}
                            </div>
                        ) : null}

                        {/* Separate Streaming vs Download Action Buttons */}
                        <div className="details-actions-bar">
                            <button className="btn-main-watch" onClick={() => handleWatchOnline()}>
                                <svg width="20" height="20" viewBox="0 0 24 24" fill="currentColor">
                                    <polygon points="5 3 19 12 5 21 5 3"></polygon>
                                </svg>
                                Watch Online
                            </button>
                            <button className="btn-main-download-opt" onClick={() => setShowDownloadModal(true)}>
                                <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5">
                                    <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/>
                                    <polyline points="7 10 12 15 17 10"/>
                                    <line x1="12" x2="12" y1="15" y2="3"/>
                                </svg>
                                Download Options
                            </button>
                            <button className="btn-main-download-opt" onClick={() => toggleList(movie)} aria-pressed={saved}>
                                {saved ? '✓ In My List' : '＋ My List'}
                            </button>
                            {trailerVideos.length > 0 && (
                                <button className="btn-main-download-opt" onClick={() => {
                                    setSelectedTrailerIndex(0);
                                    setTrailerEmbedFailed(false);
                                    setShowTrailer(true);
                                }}>
                                    <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><path d="M10 15l5.19-3L10 9v6m11.56-7.83c.13.47.22 1.1.28 1.9.07.8.1 1.49.1 2.09L22 12c0 2.19-.16 3.8-.44 4.83-.25.9-.83 1.48-1.73 1.73-.47.13-1.33.22-2.65.28-1.3.07-2.49.1-3.59.1L12 19c-4.19 0-6.8-.16-7.83-.44-.9-.25-1.48-.83-1.73-1.73-.13-.47-.22-1.1-.28-1.9-.07-.8-.1-1.49-.1-2.09L2 12c0-2.19.16-3.8.44-4.83.25-.9.83-1.48 1.73-1.73.47-.13 1.33-.22 2.65-.28 1.3-.07 2.49-.1 3.59-.1L12 5c4.19 0 6.8.16 7.83.44.9.25 1.48.83 1.73 1.73z"/></svg>
                                    Trailer
                                </button>
                            )}
                        </div>
                        {showTrailer && activeTrailer && (
                            <div className="trailer-overlay" onClick={() => setShowTrailer(false)}>
                                <div className="trailer-frame" onClick={e => e.stopPropagation()}>
                                    <button className="trailer-close" onClick={() => setShowTrailer(false)} aria-label="Close trailer">✕</button>
                                    <div className="trailer-video-wrap">
                                        <iframe
                                            key={activeTrailer.key}
                                            src={`https://www.youtube-nocookie.com/embed/${encodeURIComponent(activeTrailer.key)}?autoplay=1&playsinline=1&rel=0&modestbranding=1&origin=${encodeURIComponent('https://com.nightflix.app')}&widget_referrer=${encodeURIComponent('https://com.nightflix.app/')}`}
                                            title={`${movie.name} — ${activeTrailer.name}`}
                                            allow="autoplay; encrypted-media; picture-in-picture; fullscreen"
                                            referrerPolicy="strict-origin-when-cross-origin"
                                            allowFullScreen
                                            onLoad={() => setTrailerEmbedFailed(false)}
                                            onError={() => setTrailerEmbedFailed(true)}
                                        />
                                    </div>
                                    <div className="trailer-options">
                                        <div className="trailer-options__list">
                                            {trailerVideos.map((video, index) => (
                                                <button key={video.key} type="button"
                                                    className={`trailer-option ${index === selectedTrailerIndex ? 'is-active' : ''}`}
                                                    onClick={() => { setSelectedTrailerIndex(index); setTrailerEmbedFailed(false); }}>
                                                    {video.type || 'Video'}{video.official ? ' · Official' : ''}
                                                </button>
                                            ))}
                                        </div>
                                        <a className="trailer-youtube-link"
                                            href={`https://www.youtube.com/watch?v=${encodeURIComponent(activeTrailer.key)}`}
                                            target="_blank" rel="noopener noreferrer">
                                            Open on YouTube ↗
                                        </a>
                                        {trailerEmbedFailed && <span role="status">The embedded video could not load. Try another version or open it on YouTube.</span>}
                                    </div>
                                </div>
                            </div>
                        )}
                        {movie.castFull?.length > 0 && (
                            <div className="details-cast-row">
                                {movie.castFull.slice(0, 10).map(c => (
                                    <div key={c.name} className="details-cast-item" title={c.character || ''}>
                                        {c.photo ? <img src={c.photo} alt={c.name} loading="lazy" /> : <div className="details-cast-ph">{c.name[0]}</div>}
                                        <span>{c.name}</span>
                                    </div>
                                ))}
                            </div>
                        )}
                    </div>
                </div>

                <div className="details-downloads-section">
                    <div className="downloads-header">
                        <h2>Available Streams & Sources</h2>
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
                    ) : seriesGroup?.type === 'series_group' ? (
                        renderSeriesUI(seriesGroup)
                    ) : !results || results.empty ? (
                        <div className="empty-state">
                            <p style={{margin:'0 0 12px'}}>Couldn't find sources for this title. The source sites may be slow or unreachable right now.</p>
                            <button className="btn-main-download-opt" onClick={() => setRetryKey(k => k + 1)}>Try again</button>
                        </div>
                    ) : (
                        <div className="movie-ui">
                            {/* Clean Quick Quality & Audio Card for Movies */}
                            <div className="quick-ep-card">
                                <div className="quick-ep-header">
                                    <div className="quick-ep-title">
                                        <span>Download & Stream Quality</span>
                                    </div>
                                    <div className="audio-toggle-pills">
                                        <button 
                                            className={`audio-pill ${audioFilter === 'All' ? 'active' : ''}`}
                                            onClick={() => setAudioFilter('All')}
                                        >
                                            All
                                        </button>
                                        <button 
                                            className={`audio-pill ${audioFilter === 'Dub' ? 'active' : ''}`}
                                            onClick={() => setAudioFilter('Dub')}
                                        >
                                            🎙️ Dubbed / Dual
                                        </button>
                                        <button 
                                            className={`audio-pill ${audioFilter === 'Sub' ? 'active' : ''}`}
                                            onClick={() => setAudioFilter('Sub')}
                                        >
                                            💬 Original + Subs
                                        </button>
                                    </div>
                                </div>

                                <div className="quick-quality-chips" style={{marginBottom:'18px'}}>
                                    {getQualityTiers(results.qualities || results.torrents).map(q => (
                                        <span key={q.tierId} className="quick-q-chip" style={{padding:'6px 14px', fontSize:'0.85rem'}}>
                                            {q.label} • {q.size}
                                        </span>
                                    ))}
                                </div>

                                <div className="selected-ep-actions-row">
                                    <span style={{color:'#8fa3b0', fontSize:'0.88rem'}}>
                                        Ready for instant online playback or direct download
                                    </span>
                                    <div style={{display:'flex', gap:'10px'}}>
                                        <button 
                                            className="btn-main-watch" 
                                            style={{padding:'10px 22px', fontSize:'0.95rem'}}
                                            onClick={() => handleWatchOnline()}
                                        >
                                            <svg width="16" height="16" viewBox="0 0 24 24" fill="currentColor"><polygon points="5 3 19 12 5 21 5 3"></polygon></svg>
                                            Watch Online
                                        </button>
                                        <button 
                                            className="btn-main-download-opt"
                                            style={{padding:'10px 20px', fontSize:'0.95rem'}}
                                            onClick={() => setShowDownloadModal(true)}
                                        >
                                            <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5">
                                                <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/>
                                                <polyline points="7 10 12 15 17 10"/>
                                                <line x1="12" x2="12" y1="15" y2="3"/>
                                            </svg>
                                            Download Options
                                        </button>
                                    </div>
                                </div>
                            </div>

                            <div style={{marginTop:'12px', textAlign:'right'}}>
                                <button
                                    onClick={() => setShowAdvancedSwarm(!showAdvancedSwarm)}
                                    style={{background:'none', border:'none', color:'#8fa3b0', fontSize:'0.8rem', cursor:'pointer', textDecoration:'underline'}}
                                >
                                    {showAdvancedSwarm ? '▲ Hide Advanced Swarm Sources' : '▼ Show Advanced Swarm Sources'}
                                </button>
                            </div>
                            {showAdvancedSwarm && renderTorrents(results.qualities || results.torrents)}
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
        const [searchSort, setSearchSort] = useState('Relevance');
        const [searchYear, setSearchYear] = useState('Any');
        const [searchKind, setSearchKind] = useState('All');
        const [selectedMovie, setSelectedMovie] = useState(null);
        const [activeStream, setActiveStream] = useState(null);
        const [scrolled, setScrolled] = useState(false);
        const [heroMovies, setHeroMovies] = useState([]);
        const [heroIndex, setHeroIndex] = useState(0);
        const [visibleRowCount, setVisibleRowCount] = useState(5);
        const [toastMessage, setToastMessage] = useState(null);
        const [mobileSearchOpen, setMobileSearchOpen] = useState(false);
        const [activeDownloads, setActiveDownloads] = useState(0);
        const toastTimerRef = useRef(null);

        const showToast = (msg) => {
            setToastMessage(msg);
            // Reset the timer so a newer toast isn't cut short by an older one
            clearTimeout(toastTimerRef.current);
            toastTimerRef.current = setTimeout(() => setToastMessage(null), 3000);
        };

        const openTab = (tab) => {
            setActiveTab(tab);
            setVisibleRowCount(5);
            window.scrollTo({ top: 0, behavior: 'smooth' });
        };

        // Nav badge: cheap background count of running downloads. The Downloads page
        // polls on its own, so skip while it's open or while the window is hidden.
        useEffect(() => {
            if (activeTab === 'downloads') return;
            let timer;
            let stopped = false;
            const tick = async () => {
                if (!document.hidden) {
                    try {
                        const res = await fetch(`${API_URL}/downloads`);
                        const data = await res.json();
                        if (!stopped) setActiveDownloads((data.downloads || []).filter(d => ['downloading', 'connecting', 'queued'].includes(d.status)).length);
                    } catch { /* backend not up yet */ }
                }
                if (!stopped) timer = setTimeout(tick, 8000);
            };
            tick();
            return () => { stopped = true; clearTimeout(timer); };
        }, [activeTab]);

        useEffect(() => {
          // One layout read per frame instead of per scroll event; setScrolled only
          // re-renders App when the value flips.
          let frame = 0;
          const update = () => {
              frame = 0;
              setScrolled(window.scrollY > 50);
              if (window.innerHeight + window.scrollY >= document.body.offsetHeight - 800) {
                  setVisibleRowCount(prev => prev + 2);
              }
          };
          const handleScroll = () => { if (!frame) frame = requestAnimationFrame(update); };
          window.addEventListener('scroll', handleScroll, { passive: true });
          return () => {
              window.removeEventListener('scroll', handleScroll);
              if (frame) cancelAnimationFrame(frame);
          };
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
            // Don't rotate (and re-render App) while the hero is hidden or covered
            const heroVisible = !selectedMovie && !activeStream && activeTab !== 'search' && activeTab !== 'downloads' && activeTab !== 'omnisave';
            if (heroMovies.length <= 1 || !heroVisible) return;
            const interval = setInterval(() => {
                if (!document.hidden) setHeroIndex(prev => (prev + 1) % heroMovies.length);
            }, 8000);
            return () => clearInterval(interval);
        }, [heroMovies, selectedMovie, activeStream, activeTab]);

        const handleSearch = (e) => {
          e.preventDefault();
          if (searchQuery.trim() || filterGenre !== 'All') {
              setActiveTab('search');
              window.scrollTo(0,0);
          }
        };

        const handleDownload = (torrent) => {
          try {
            const magnetLink = torrent.magnet || torrent.url || '';
            const tName = torrent.name || torrent.title || 'video.mkv';

            // Everything (torrents, direct links and CDN files) goes to the backend
            // queue: saved to the user's download folder and managed on the Downloads
            // page, not left to the browser's own downloader.
            const isDirect = !magnetLink.startsWith('magnet:') && !magnetLink.endsWith('.torrent');
            const body = isDirect
                ? { url: magnetLink, name: torrent.filename || tName }
                : { magnet: magnetLink, fileIdx: torrent?.fileIdx ?? null }; // fileIdx: one episode of a season pack
            return fetch(`${API_URL}/download`, {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify(body),
            })
                .then(res => res.json())
                .then(data => {
                    if (data.status === 'success') {
                        setActiveDownloads(n => n + (data.existing ? 0 : 1));
                        showToast(data.existing ? `"${tName}" is already downloading` : `Added "${tName}" to Downloads`);
                    } else {
                        showToast(`Couldn't start download: ${data.message || 'engine error'}`);
                    }
                    return data;
                })
                .catch(() => {
                    showToast("Can't reach the NightFlix backend.");
                    return { status: 'error', message: "Can't reach the NightFlix backend." };
                });
          } catch (e) {
            console.error(e);
            showToast("Failed to start the download.");
            return Promise.resolve({ status: 'error', message: 'Failed to start the download.' });
          }
        };

        // Genres list
        const genres = ['All', 'Action', 'Comedy', 'Drama', 'Horror', 'Sci-Fi', 'Thriller', 'Romance', 'Animation', 'Crime', 'Documentary'];

        const handleSurpriseMe = () => {
            if (heroMovies && heroMovies.length > 0) {
                const random = heroMovies[Math.floor(Math.random() * heroMovies.length)];
                setSelectedMovie(random);
                showToast(`🎲 NightFlix Pick: "${random.name}"`);
            } else {
                fetch(`${CINEMETA_CATALOG}/movie/top.json`)
                    .then(res => res.json())
                    .then(data => {
                        const metas = data.metas || [];
                        if (metas.length > 0) {
                            const random = metas[Math.floor(Math.random() * metas.length)];
                            setSelectedMovie(random);
                            showToast(`🎲 NightFlix Pick: "${random.name}"`);
                        }
                    })
                    .catch(() => {});
            }
        };

        if (selectedMovie) {
          return <DetailsPage 
            movie={selectedMovie} 
            onClose={() => setSelectedMovie(null)}
            onDownload={handleDownload}
            onOpenDownloads={() => { setSelectedMovie(null); openTab('downloads'); }}
          />;
        }

        return (
          <React.Fragment>
            {activeStream && (
                <VideoPlayer 
                    url={activeStream.url} 
                    title={activeStream.title} 
                    fileName={activeStream.fileName} 
                    movie={activeStream.movie}
                    onClose={() => setActiveStream(null)} 
                />
            )}

            <nav className={`navbar-nightflix ${scrolled ? 'scrolled' : ''}`}>
              {/* Brand Logo & Emblem (Left) */}
              <div className="nav-col-left">
                <div 
                  className="nav-brand-wrap" 
                  onClick={() => { setFilterGenre('All'); setSearchQuery(''); setActiveTab('home'); setVisibleRowCount(5); window.scrollTo({top: 0, behavior: 'smooth'}); }}
                >
                  <div className="nav-brand-badge">
                    <img src="/nightflix-mark.svg" alt="NightFlix" width="28" height="28" />
                  </div>
                  <div className="nav-brand-title">
                    <span className="logo-main">NIGHTFLIX</span>
                  </div>
                </div>
              </div>

              {/* Centered Floating Pill Capsule (Center - ALWAYS IN FLEX FLOW) */}
              <div className="nav-col-center">
                <div className="nav-center-pill">
                  <button 
                    className={`nav-pill-btn ${activeTab === 'home' ? 'active' : ''}`}
                    onClick={() => { setActiveTab('home'); setVisibleRowCount(5); window.scrollTo({top: 0, behavior: 'smooth'}); }}
                  >
                    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2"><path d="m3 9 9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><polyline points="9 22 9 12 15 12 15 22"/></svg>
                    <span>Home</span>
                  </button>
                  <button 
                    className={`nav-pill-btn ${activeTab === 'movies' ? 'active' : ''}`}
                    onClick={() => { setActiveTab('movies'); setVisibleRowCount(5); window.scrollTo({top: 0, behavior: 'smooth'}); }}
                  >
                    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2"><rect width="18" height="18" x="3" y="3" rx="2"/><path d="M7 3v18"/><path d="M3 7.5h4"/><path d="M3 12h18"/><path d="M3 16.5h4"/><path d="M17 3v18"/><path d="M17 7.5h4"/><path d="M17 16.5h4"/></svg>
                    <span>Movies</span>
                  </button>
                  <button 
                    className={`nav-pill-btn ${activeTab === 'series' ? 'active' : ''}`}
                    onClick={() => { setActiveTab('series'); setVisibleRowCount(5); window.scrollTo({top: 0, behavior: 'smooth'}); }}
                  >
                    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2"><rect width="20" height="15" x="2" y="7" rx="2" ry="2"/><polyline points="17 2 12 7 7 2"/></svg>
                    <span>Series</span>
                  </button>
                  <button 
                    className={`nav-pill-btn ${activeTab === 'anime' ? 'active' : ''}`}
                    onClick={() => { setActiveTab('anime'); setVisibleRowCount(5); window.scrollTo({top: 0, behavior: 'smooth'}); }}
                  >
                    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2"><circle cx="12" cy="12" r="10"/><path d="m4.93 4.93 4.24 4.24"/><path d="m14.83 9.17 4.24-4.24"/><path d="m14.83 14.83 4.24 4.24"/><path d="m9.17 14.83-4.24 4.24"/></svg>
                    <span>Anime</span>
                  </button>
                  <button 
                    className={`nav-pill-btn ${activeTab === 'trending' ? 'active' : ''}`}
                    onClick={() => { setActiveTab('trending'); setVisibleRowCount(5); window.scrollTo({top: 0, behavior: 'smooth'}); }}
                  >
                    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2"><path d="M8.5 14.5A2.5 2.5 0 0 0 11 12c0-1.38-.5-2-1-3-1.072-2.143-.224-4.054 2-6 .5 2.5 2 4.9 4 6.5 2 1.6 3 3.5 3 5.5a7 7 0 1 1-14 0c0-1.153.433-2.294 1-3a2.5 2.5 0 0 0 2.5 2.5z"/></svg>
                    <span>Trending</span>
                  </button>
                  <button
                    className={`nav-pill-btn ${activeTab === 'downloads' ? 'active' : ''}`}
                    onClick={() => openTab('downloads')}
                  >
                    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round"><path d="M12 3v12"/><path d="m7 10 5 5 5-5"/><path d="M5 21h14"/></svg>
                    <span>Downloads</span>
                    {activeDownloads > 0 && <span className="nav-dl-badge">{activeDownloads}</span>}
                  </button>
                  <button
                    className={`nav-pill-btn ${activeTab === 'omnisave' ? 'active' : ''}`}
                    onClick={() => openTab('omnisave')}
                  >
                    <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round"><path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.72-1.71"/></svg>
                    <span>OmniSave</span>
                  </button>
                </div>
              </div>

              {/* Interactive Tools & Search (Right) */}
              <div className="nav-col-right">
                {/* Desktop Search Bar */}
                <form className="nav-search-bar desktop-search" onSubmit={handleSearch}>
                  <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="#94a3b8" strokeWidth="2.2" className="nav-search-icon">
                    <circle cx="11" cy="11" r="8"></circle>
                    <line x1="21" y1="21" x2="16.65" y2="16.65"></line>
                  </svg>
                  <input 
                    type="text" 
                    placeholder="Search NightFlix..." 
                    value={searchQuery} 
                    onChange={(e) => setSearchQuery(e.target.value)} 
                  />
                  {searchQuery && (
                    <button 
                      type="button" 
                      className="nav-search-clear" 
                      onClick={() => setSearchQuery('')}
                    >✕</button>
                  )}
                  <select 
                    value={filterGenre} 
                    onChange={(e) => { setFilterGenre(e.target.value); setActiveTab('search'); window.scrollTo({top: 0, behavior: 'smooth'}); }}
                    className="nav-genre-select"
                  >
                    {genres.map(g => <option key={g} value={g}>{g === 'All' ? 'Genre' : g}</option>)}
                  </select>
                </form>

                {/* Mobile Search Toggle Button (visible only on mobile) */}
                <button
                  type="button"
                  className="mobile-search-toggle-btn"
                  onClick={() => setMobileSearchOpen(!mobileSearchOpen)}
                  aria-label="Search"
                >
                  <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2">
                    <circle cx="11" cy="11" r="8"></circle>
                    <line x1="21" y1="21" x2="16.65" y2="16.65"></line>
                  </svg>
                </button>

                {/* Surprise Me Feature */}
                <button 
                  className="nav-surprise-btn" 
                  onClick={handleSurpriseMe}
                  title="Surprise Me with a random pick!"
                >
                  <span className="surprise-dice">🎲</span>
                  <span className="surprise-label">Surprise Me</span>
                </button>
              </div>
            </nav>

            {/* Mobile Search Drawer (collapsible for phones) */}
            {mobileSearchOpen && (
              <div className="mobile-search-drawer">
                <form 
                  className="mobile-search-form" 
                  onSubmit={(e) => { 
                    handleSearch(e); 
                    setMobileSearchOpen(false); 
                  }}
                >
                  <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="#94a3b8" strokeWidth="2.2">
                    <circle cx="11" cy="11" r="8"></circle>
                    <line x1="21" y1="21" x2="16.65" y2="16.65"></line>
                  </svg>
                  <input
                    type="text"
                    placeholder="Search movies, anime, series..."
                    value={searchQuery}
                    onChange={(e) => setSearchQuery(e.target.value)}
                    autoFocus
                  />
                  {searchQuery && (
                    <button type="button" className="nav-search-clear" onClick={() => setSearchQuery('')}>✕</button>
                  )}
                  <select 
                    value={filterGenre} 
                    onChange={(e) => { 
                      setFilterGenre(e.target.value); 
                      setActiveTab('search'); 
                      setMobileSearchOpen(false); 
                    }}
                    className="nav-genre-select"
                  >
                    {genres.map(g => <option key={g} value={g}>{g === 'All' ? 'All Genres' : g}</option>)}
                  </select>
                  <button 
                    type="button" 
                    className="mobile-search-close-btn" 
                    onClick={() => setMobileSearchOpen(false)}
                  >
                    ✕
                  </button>
                </form>
              </div>
            )}

            {/* Mounted only while open, so it polls only while visible */}
            {activeTab === 'downloads' && (
              <DownloadsPage
                apiUrl={API_URL}
                showToast={showToast}
                onPlay={(stream) => setActiveStream(stream)}
              />
            )}

            {activeTab === 'omnisave' && <OmniSavePage />}

            <div style={{ display: activeTab !== 'search' && activeTab !== 'downloads' && activeTab !== 'omnisave' ? 'block' : 'none' }}>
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
                        {filterGenre !== 'All' ? (
                            <InfiniteGrid fetchUrl={`${CINEMETA_CATALOG}/movie/top/genre=${filterGenre}.json`} onSelect={setSelectedMovie} />
                        ) : (
                            <div className="home-rows">
                                <LibraryRows onSelect={setSelectedMovie} />
                                {HOME_ROWS.map(r => <CatalogRow key={r.title} {...r} onSelect={setSelectedMovie} />)}
                            </div>
                        )}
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

                    {activeTab === 'trending' && <TrendingChart onSelect={setSelectedMovie} />}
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
                <div style={{display:'flex',gap:10,flexWrap:'wrap',marginBottom:18}}>
                  <select value={searchKind} onChange={e=>setSearchKind(e.target.value)} aria-label="Filter by type" className="nav-genre-select">
                    <option value="All">All types</option><option value="Movies">Movies</option><option value="Series">Series</option><option value="Anime">Anime</option>
                  </select>
                  <select value={searchSort} onChange={e=>setSearchSort(e.target.value)} aria-label="Sort results" className="nav-genre-select">
                    <option value="Relevance">Relevance</option><option value="Newest">Newest</option><option value="Top rated">Top rated</option>
                  </select>
                  <select value={searchYear} onChange={e=>setSearchYear(e.target.value)} aria-label="Filter by release year" className="nav-genre-select">
                    <option value="Any">Any year</option>{Array.from({length:12},(_,i)=>String(new Date().getFullYear()-i)).map(y=><option key={y} value={y}>{y}</option>)}
                  </select>
                </div>
                
                {filterGenre !== 'All' && !searchQuery ? (
                    <MovieGrid sort={searchSort} year={searchYear} kind={searchKind}
                        urls={[
                            `${CINEMETA_CATALOG}/movie/top/genre=${filterGenre}.json`,
                            `${CINEMETA_CATALOG}/series/top/genre=${filterGenre}.json`
                        ]} 
                        onSelect={setSelectedMovie} 
                    />
                ) : (
                    <MovieGrid sort={searchSort} year={searchYear} kind={searchKind}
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

            {/* Mobile Bottom Navigation Bar */}
            <div className="mobile-bottom-nav">
              <button 
                className={`mobile-nav-item ${activeTab === 'home' ? 'active' : ''}`}
                onClick={() => { setActiveTab('home'); setVisibleRowCount(5); window.scrollTo(0,0); }}
                aria-label="Home"
              >
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="m3 9 9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><polyline points="9 22 9 12 15 12 15 22"/></svg>
                <span>Home</span>
              </button>
              <button 
                className={`mobile-nav-item ${activeTab === 'movies' ? 'active' : ''}`}
                onClick={() => { setActiveTab('movies'); setVisibleRowCount(5); window.scrollTo(0,0); }}
                aria-label="Movies"
              >
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><rect width="18" height="18" x="3" y="3" rx="2"/><path d="M7 3v18"/><path d="M3 7.5h4"/><path d="M3 12h18"/><path d="M3 16.5h4"/><path d="M17 3v18"/><path d="M17 7.5h4"/><path d="M17 16.5h4"/></svg>
                <span>Movies</span>
              </button>
              <button 
                className={`mobile-nav-item ${activeTab === 'series' ? 'active' : ''}`}
                onClick={() => { setActiveTab('series'); setVisibleRowCount(5); window.scrollTo(0,0); }}
                aria-label="Series"
              >
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><rect width="20" height="15" x="2" y="7" rx="2" ry="2"/><polyline points="17 2 12 7 7 2"/></svg>
                <span>Series</span>
              </button>
              <button 
                className={`mobile-nav-item ${activeTab === 'anime' ? 'active' : ''}`}
                onClick={() => { setActiveTab('anime'); setVisibleRowCount(5); window.scrollTo(0,0); }}
                aria-label="Anime"
              >
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><circle cx="12" cy="12" r="10"/><path d="m4.93 4.93 4.24 4.24"/><path d="m14.83 9.17 4.24-4.24"/><path d="m14.83 14.83 4.24 4.24"/><path d="m9.17 14.83-4.24 4.24"/></svg>
                <span>Anime</span>
              </button>
              <button 
                className={`mobile-nav-item ${activeTab === 'trending' ? 'active' : ''}`}
                onClick={() => { setActiveTab('trending'); setVisibleRowCount(5); window.scrollTo(0,0); }}
                aria-label="Trending"
              >
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M8.5 14.5A2.5 2.5 0 0 0 11 12c0-1.38-.5-2-1-3-1.072-2.143-.224-4.054 2-6 .5 2.5 2 4.9 4 6.5 2 1.6 3 3.5 3 5.5a7 7 0 1 1-14 0c0-1.153.433-2.294 1-3a2.5 2.5 0 0 0 2.5 2.5z"/></svg>
                <span>Trending</span>
              </button>
              <button
                className={`mobile-nav-item ${activeTab === 'downloads' ? 'active' : ''}`}
                onClick={() => { setActiveTab('downloads'); window.scrollTo(0,0); }}
                aria-label="Downloads"
              >
                <span className="mobile-nav-icon-wrap">
                  <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M12 3v12"/><path d="m7 10 5 5 5-5"/><path d="M5 21h14"/></svg>
                  {activeDownloads > 0 && <span className="nav-dl-badge nav-dl-badge--dot" />}
                </span>
                <span>Downloads</span>
              </button>
              <button
                className={`mobile-nav-item ${activeTab === 'omnisave' ? 'active' : ''}`}
                onClick={() => { setActiveTab('omnisave'); window.scrollTo(0,0); }}
                aria-label="OmniSave"
              >
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.72-1.71"/></svg>
                <span>Save</span>
              </button>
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
