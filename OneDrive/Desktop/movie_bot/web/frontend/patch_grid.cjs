const fs = require('fs');
const file = 'C:\\Users\\atubt\\OneDrive\\Desktop\\movie_bot\\web\\frontend\\src\\App.jsx';
let content = fs.readFileSync(file, 'utf8');

// 1. Add InfiniteGrid component before App component
const infiniteGridCode = `
      const InfiniteGrid = ({ fetchUrl, onSelect }) => {
        const [movies, setMovies] = useState([]);
        const [loading, setLoading] = useState(false);
        const [page, setPage] = useState(0);
        const [hasMore, setHasMore] = useState(true);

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
            const skipStr = \`skip=\${page * 50}\`;
            if (url.includes('=')) {
                url = url.replace('.json', \`&\${skipStr}.json\`);
            } else {
                url = url.replace('.json', \`/\${skipStr}.json\`);
            }
          }

          ApiCache.get(url)
            .then(data => {
              if (data && data.metas) {
                let m = data.metas;
                if (m.length === 0) {
                    setHasMore(false);
                } else {
                    setMovies(prev => {
                        const existingIds = new Set(prev.map(p => p.id));
                        const newMovies = m.filter(x => !existingIds.has(x.id));
                        Preloader.add(newMovies);
                        return [...prev, ...newMovies];
                    });
                }
              } else {
                setHasMore(false);
              }
              setLoading(false);
            }).catch(() => { setLoading(false); setHasMore(false); });
        }, [fetchUrl, page]);

        useEffect(() => {
            const handleScroll = () => {
                if (window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 1000) {
                    if (!loading && hasMore) {
                        setPage(prev => prev + 1);
                    }
                }
            };
            window.addEventListener('scroll', handleScroll);
            return () => window.removeEventListener('scroll', handleScroll);
        }, [loading, hasMore]);

        return (
          <div style={{paddingBottom: '60px'}}>
            <div className="movie-grid">
              {movies.map(m => (
                <MovieCard key={m.id} movie={m} onClick={onSelect} />
              ))}
            </div>
            {loading && <div style={{padding: '20px', textAlign: 'center'}}><div className="small-spinner"></div></div>}
            {!hasMore && movies.length > 0 && <p style={{textAlign:'center', color:'#555', padding:'20px'}}>End of catalog</p>}
            {!loading && movies.length === 0 && <p style={{textAlign:'center', color:'#555', padding:'40px'}}>No results found.</p>}
          </div>
        );
      };
`;

// Insert it before function App()
content = content.replace('function App() {', infiniteGridCode + '\nfunction App() {');

// 2. Modify rendering logic inside App component
// Remove the row mapping and replace with InfiniteGrid

const renderSearchTarget = `                <main className="home-main">
                    <div style={{ display: activeTab === 'home' ? 'block' : 'none' }}>
                        {getInfiniteRows(homeRows, visibleRowCount).map(row => (
                            <MovieRow key={row.id} title={row.title} fetchUrl={row.url} onSelect={setSelectedMovie} forceNewOnly={row.newOnly} />
                        ))}
                    </div>

                    <div style={{ display: activeTab === 'movies' ? 'block' : 'none' }}>
                        {getInfiniteRows(movieRows, visibleRowCount).map(row => (
                            <MovieRow key={row.id} title={row.title} fetchUrl={row.url} onSelect={setSelectedMovie} />
                        ))}
                    </div>

                    <div style={{ display: activeTab === 'series' ? 'block' : 'none' }}>
                        {getInfiniteRows(seriesRows, visibleRowCount).map(row => (
                            <MovieRow key={row.id} title={row.title} fetchUrl={row.url} onSelect={setSelectedMovie} />
                        ))}
                    </div>

                    <div style={{ display: activeTab === 'anime' ? 'block' : 'none' }}>
                        {getInfiniteRows(animeRows, visibleRowCount).map(row => (
                            <MovieRow key={row.id} title={row.title} fetchUrl={row.url} onSelect={setSelectedMovie} />
                        ))}
                    </div>
                </main>`;

const renderReplacement = `                <main className="home-main">
                    <div style={{ display: activeTab === 'home' ? 'block' : 'none' }}>
                        <InfiniteGrid fetchUrl={\`\${CINEMETA_CATALOG}/movie/top\${filterGenre !== 'All' ? '/genre=' + filterGenre : ''}.json\`} onSelect={setSelectedMovie} />
                    </div>

                    <div style={{ display: activeTab === 'movies' ? 'block' : 'none' }}>
                        <InfiniteGrid fetchUrl={\`\${CINEMETA_CATALOG}/movie/top\${filterGenre !== 'All' ? '/genre=' + filterGenre : ''}.json\`} onSelect={setSelectedMovie} />
                    </div>

                    <div style={{ display: activeTab === 'series' ? 'block' : 'none' }}>
                        <InfiniteGrid fetchUrl={\`\${CINEMETA_CATALOG}/series/top\${filterGenre !== 'All' ? '/genre=' + filterGenre : ''}.json\`} onSelect={setSelectedMovie} />
                    </div>

                    <div style={{ display: activeTab === 'anime' ? 'block' : 'none' }}>
                        <InfiniteGrid fetchUrl={\`\${CINEMETA_CATALOG}/series/top/genre=Animation.json\`} onSelect={setSelectedMovie} />
                    </div>
                </main>`;

if (content.includes('homeRows, visibleRowCount')) {
    const startIndex = content.indexOf('<main className="home-main">');
    const endIndex = content.indexOf('</main>', startIndex) + 7;
    content = content.slice(0, startIndex) + renderReplacement + content.slice(endIndex);
    console.log('Successfully replaced rendering logic with InfiniteGrid');
}

fs.writeFileSync(file, content, 'utf8');
