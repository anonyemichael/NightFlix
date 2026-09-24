const fs = require('fs');
const file = 'C:\\Users\\atubt\\OneDrive\\Desktop\\movie_bot\\web\\frontend\\src\\App.jsx';
let content = fs.readFileSync(file, 'utf8');

const oldSearch = `            const doSearch = (name, year, isRetry = false) => {
                setSearching(true);

                let url = '';
                if (movie.id && movie.id.startsWith('tt')) {
                    url = \`\${getApiUrl()}/searchMovie?imdb_id=\${movie.id}\`;
                } else {
                    url = \`\${getApiUrl()}/searchAnime?query=\${encodeURIComponent(name)}\`;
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
            };`;

const newSearch = `            const doSearch = (name, year, isRetry = false) => {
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

                // Fallback for anime or non-electron
                let url = '';
                if (movie.id && movie.id.startsWith('tt')) {
                    url = \`\${getApiUrl()}/searchMovie?imdb_id=\${movie.id}\`;
                } else {
                    url = \`\${getApiUrl()}/searchAnime?query=\${encodeURIComponent(name)}\`;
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
            };`;

if (content.includes(oldSearch)) {
    content = content.replace(oldSearch, newSearch);
    fs.writeFileSync(file, content, 'utf8');
    console.log('Successfully patched doSearch');
} else {
    console.log('Could not find oldSearch exactly. Trying fuzzy match...');
    const searchIdx = content.indexOf('const doSearch = (name, year, isRetry = false) => {');
    const searchEndIdx = content.indexOf('};', searchIdx + 200) + 2;
    if (searchIdx > -1 && searchEndIdx > -1) {
        content = content.slice(0, searchIdx) + newSearch + content.slice(searchEndIdx);
        fs.writeFileSync(file, content, 'utf8');
        console.log('Successfully fuzzy patched doSearch');
    } else {
        console.log('Failed to patch doSearch entirely');
    }
}
