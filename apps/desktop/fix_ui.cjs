const fs = require('fs');
let content = fs.readFileSync('index.html', 'utf8');

// The file is corrupted between `backgroundSize: 'cover',` and `<p className="hero-desc"`
// We will replace the whole corrupted block from className="hero-slide" to <div className="hero-buttons">
const regex = /className="hero-slide"[\s\S]*?<div className="hero-buttons">/;

const correctBlock = `className="hero-slide"
                              style={{
                                  position: 'absolute',
                                  top: 0, left: 0, right: 0, bottom: 0,
                                  backgroundImage: \`url(\${movie.background || movie.poster})\`, 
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
                                  <div className="hero-buttons">`;

content = content.replace(regex, correctBlock);

fs.writeFileSync('index.html', content);
