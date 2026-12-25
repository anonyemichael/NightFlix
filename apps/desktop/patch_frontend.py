import re

with open('index.html', 'r', encoding='utf-8') as f:
    content = f.read()

# 1. Update API_URL
content = content.replace("const API_URL = 'http://150.230.115.216:3000/api';", "const API_URL = 'http://127.0.0.1:8000/api';")

# 2. Update doSearch in DetailsPage
old_doSearch = """            const doSearch = (name, year, isRetry = false) => {
                const params = new URLSearchParams({ name, type: 'all' });
                if (year) params.append('year', year);

                fetch(`${API_URL}/smart-search?${params}`)
                    .then(res => res.json())
                    .then(data => {
                        const res = data.results || [];
                        if (res.length === 0 && !isRetry) {
                            let cleanerName = movieName
                                .replace(/\\b(19|20)\\d{2}\\b.*/g, '')
                                .replace(/[.\\-_\\\[\\]\\(\\):]/g, ' ')
                                .replace(/\\s+/g, ' ')
                                .trim();
                            if (cleanerName && cleanerName !== name) {
                                doSearch(cleanerName, '', true);
                                return;
                            }
                        }
                        setResults(res.length > 0 ? res[0] : null);
                        setSearchSource(data.source || 'live');
                        setSearching(false);
                        
                        // Set defaults for series
                        if (res.length > 0 && res[0].type === 'series_group') {
                            const seasons = Object.keys(res[0].seasons).sort((a,b) => parseInt(a) - parseInt(b));
                            if (seasons.length > 0) {
                                setSelectedSeason(seasons[0]);
                                const eps = Object.keys(res[0].seasons[seasons[0]]).sort((a,b) => parseInt(a) - parseInt(b));
                                if (eps.length > 0) setSelectedEpisode(eps[0]);
                            }
                        }
                    })
                    .catch(() => setSearching(false));
            };"""

new_doSearch = """            const doSearch = (name, year, isRetry = false) => {
                setSearching(true);
                
                // If it's an Electron app, try the built-in API first
                if (window.electronAPI && movie.id && movie.id.startsWith('tt')) {
                    window.electronAPI.torrents(movie.id).then(data => {
                        setResults({ type: 'movie', qualities: data.torrents || [] });
                        setSearchSource('local');
                        setSearching(false);
                    }).catch(() => setSearching(false));
                    return;
                }

                let url = '';
                if (movie.id && movie.id.startsWith('tt')) {
                    url = `${API_URL}/torrents/movie?imdb_id=${movie.id}`;
                } else {
                    url = `${API_URL}/torrents/anime?query=${encodeURIComponent(name)}`;
                }

                fetch(url)
                    .then(res => res.json())
                    .then(data => {
                        setResults({
                            type: 'movie',
                            qualities: data.torrents || []
                        });
                        setSearchSource('live');
                        setSearching(false);
                    })
                    .catch(() => {
                        setResults(null);
                        setSearching(false);
                    });
            };"""

content = content.replace(old_doSearch, new_doSearch)

with open('index.html', 'w', encoding='utf-8') as f:
    f.write(content)

print("Patch applied successfully.")
