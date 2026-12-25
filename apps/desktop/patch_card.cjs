const fs = require('fs');
const file = 'C:\\Users\\atubt\\OneDrive\\Desktop\\movie_bot\\web\\frontend\\src\\App.jsx';
let lines = fs.readFileSync(file, 'utf8').split('\n');

const newCard = `      const MovieCard = ({ movie, onClick }) => {
        const [isLoaded, setIsLoaded] = useState(false);
        const poster = movie.poster;
        return (
          <div className="movie-card" onClick={() => onClick(movie)}>
            <div className="movie-card-inner">
              {!isLoaded && <div className="skeleton-poster"></div>}
              {poster ? (
                <img src={poster} alt={movie.name} className={\`poster \${isLoaded ? 'loaded' : ''}\`} onLoad={() => setIsLoaded(true)} loading="lazy" />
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
      };`.split('\n').map(l => l + '\r');

// Remove old lines 89-104 (0-indexed) and insert new ones
lines.splice(89, 16, ...newCard);

fs.writeFileSync(file, lines.join('\n'), 'utf8');
console.log('MovieCard updated, total lines now:', lines.length);
