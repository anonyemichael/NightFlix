const fs = require('fs');

let content = fs.readFileSync('index.html', 'utf8');

// The replacement tool might have deleted the `React.useEffect(() => {` block.
// Let's reconstruct it.
// I will just replace the whole DetailsPage definition or just from `const [audioFilter, setAudioFilter] = React.useState("All");` to `const renderTorrents = (torrents) => {`

const regex = /const \[audioFilter, setAudioFilter\] = React\.useState\("All"\);[\s\S]*?const renderTorrents = \(torrents\) => \{/;

const newBlock = `const [audioFilter, setAudioFilter] = React.useState("All");

        React.useEffect(() => {
            const movieName = movie.name || '';
            const movieYear = movie.year || movie.releaseInfo || '';
            window.scrollTo(0, 0);

            const doSearch = (name, year, isRetry = false) => {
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
                    url = \`\${API_URL}/torrents/movie?imdb_id=\${movie.id}\`;
                } else {
                    url = \`\${API_URL}/torrents/anime?query=\${encodeURIComponent(name)}\`;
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
            };

            doSearch(movieName, movieYear);
        }, [movie]);

        const renderTorrents = (torrents) => {`;

if (regex.test(content)) {
    content = content.replace(regex, newBlock);
    fs.writeFileSync('index.html', content);
    console.log("Successfully patched index.html");
} else {
    console.log("Regex not found!");
}
