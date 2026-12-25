import WebTorrent from 'webtorrent';
import http from 'http';

const client = new WebTorrent();
const magnet = 'magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10&dn=Sintel'; 

client.add(magnet, (torrent) => {
    const server = torrent.createServer();
    server.listen(0, () => {
        const port = server.address().port;
        console.log('Server is listening on port ' + port);
        
        let maxFile = torrent.files[0];
        let maxIndex = 0;
        for (let i = 1; i < torrent.files.length; i++) {
          if (torrent.files[i].length > maxFile.length) {
            maxFile = torrent.files[i];
            maxIndex = i;
          }
        }
        
        const url1 = `http://localhost:${port}/${maxIndex}`;
        console.log('Testing URL: ' + url1);
        http.get(url1, (res) => {
            console.log('URL 1 Response code: ' + res.statusCode);
            
            const url2 = `http://localhost:${port}/${torrent.infoHash}/${maxIndex}`;
            console.log('Testing URL: ' + url2);
            http.get(url2, (res2) => {
                console.log('URL 2 Response code: ' + res2.statusCode);
                server.close();
                client.destroy();
            }).on('error', (e) => console.log('URL 2 Error: ' + e.message));
        }).on('error', (e) => console.log('URL 1 Error: ' + e.message));
    });
});
