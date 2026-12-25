const functions = require('firebase-functions');
const admin = require('firebase-admin');
const axios = require('axios');
const cors = require('cors')({origin: true});
const xml2js = require('xml2js');

admin.initializeApp();
const db = admin.firestore();

// Search movie (YTS)
exports.searchMovie = functions.https.onRequest((req, res) => {
    cors(req, res, async () => {
        try {
            const imdbId = req.query.imdb_id;
            if (!imdbId) {
                return res.status(400).send({error: 'Missing imdb_id'});
            }

            // Check cache
            const cacheRef = db.collection('movies_cache').doc(imdbId);
            const doc = await cacheRef.get();
            
            if (doc.exists) {
                const data = doc.data();
                // If cached less than 7 days ago
                if (Date.now() - data.timestamp < 7 * 24 * 60 * 60 * 1000) {
                    return res.status(200).send({torrents: data.torrents});
                }
            }

            // Fetch from YTS
            const response = await axios.get(`https://yts.mx/api/v2/list_movies.json?query_term=${imdbId}`);
            const data = response.data;
            
            let torrents = [];
            if (data.data && data.data.movies && data.data.movies.length > 0) {
                const movie = data.data.movies[0];
                torrents = movie.torrents.map(t => {
                    const title = encodeURIComponent(movie.title);
                    const magnet = `magnet:?xt=urn:btih:${t.hash}&dn=${title}&tr=udp://open.demonii.com:1337/announce`;
                    return {
                        quality: t.quality,
                        size: t.size,
                        seeds: t.seeds,
                        peers: t.peers,
                        magnet: magnet
                    };
                });
            }

            // Cache in Firestore
            await cacheRef.set({
                torrents: torrents,
                timestamp: Date.now()
            });

            return res.status(200).send({torrents});
        } catch (error) {
            console.error('Error searching movie:', error);
            res.status(500).send({error: 'Internal Server Error'});
        }
    });
});

// Search Anime (Nyaa)
exports.searchAnime = functions.https.onRequest((req, res) => {
    cors(req, res, async () => {
        try {
            const query = req.query.query;
            if (!query) {
                return res.status(400).send({error: 'Missing query'});
            }

            // Check cache (use a hash or encoded string for document ID)
            const docId = encodeURIComponent(query).replace(/\./g, '%2E');
            const cacheRef = db.collection('anime_cache').doc(docId);
            const doc = await cacheRef.get();
            
            if (doc.exists) {
                const data = doc.data();
                // If cached less than 7 days ago
                if (Date.now() - data.timestamp < 7 * 24 * 60 * 60 * 1000) {
                    return res.status(200).send({torrents: data.torrents});
                }
            }

            // Fetch from Nyaa
            const url = `https://nyaa.si/?page=rss&q=${encodeURIComponent(query)}&c=1_2&f=0`;
            const response = await axios.get(url, {
                headers: {
                    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'
                }
            });
            
            const parser = new xml2js.Parser({ explicitArray: false });
            const result = await parser.parseStringPromise(response.data);
            
            let torrents = [];
            if (result.rss && result.rss.channel && result.rss.channel.item) {
                let items = result.rss.channel.item;
                if (!Array.isArray(items)) {
                    items = [items];
                }
                
                // Take top 5
                items = items.slice(0, 5);
                torrents = items.map(item => {
                    const title = item.title || 'Unknown Anime';
                    const link = item.link || '';
                    
                    let seeders = 0, leechers = 0, size = 'Unknown';
                    if (item['nyaa:seeders']) seeders = parseInt(item['nyaa:seeders'], 10);
                    if (item['nyaa:leechers']) leechers = parseInt(item['nyaa:leechers'], 10);
                    if (item['nyaa:size']) size = item['nyaa:size'];
                    
                    return {
                        quality: title,
                        size: size,
                        seeds: seeders,
                        peers: leechers,
                        magnet: link
                    };
                });
            }

            // Cache in Firestore
            await cacheRef.set({
                torrents: torrents,
                timestamp: Date.now()
            });

            return res.status(200).send({torrents});
        } catch (error) {
            console.error('Error searching anime:', error);
            res.status(500).send({error: 'Internal Server Error'});
        }
    });
});
