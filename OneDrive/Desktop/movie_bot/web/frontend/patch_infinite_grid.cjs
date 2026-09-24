const fs = require('fs');
const file = 'C:\\Users\\atubt\\OneDrive\\Desktop\\movie_bot\\web\\frontend\\src\\App.jsx';
let content = fs.readFileSync(file, 'utf8');

const infiniteGridStr = `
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
`;

if (!content.includes('const InfiniteGrid =')) {
    const target = 'const DetailsPage = ({ movie, onClose, onDownload }) => {';
    content = content.replace(target, infiniteGridStr + '\n' + target);
    fs.writeFileSync(file, content, 'utf8');
    console.log('App.jsx patched with InfiniteGrid');
}
