# Movie Download Engine

A high-performance, resilient multi-part parallel video download engine inspired directly by Senpwai's architecture, paired with an automated resolver for `videodownloader.site` (OmniSave).

---

## Architecture Highlights

1. **Multi-Part HTTP Range Chunking (`lib/engine/http_range_engine.dart`):**
   * Pre-probes the remote host using `Range: bytes=0-1` to inspect Partial Content (`206`), Content-Range, and ETag support.
   * Splits the target file into $N$ dynamic slices (`computePartRanges`).
   * Spawns parallel asynchronous workers streaming chunks concurrently.

2. **Sequential RandomAccessFile Writer (`lib/engine/offset_writer.dart`):**
   * Uses Dart's native `RandomAccessFile` with pre-allocated file truncation (`raf.truncate(totalBytes)`).
   * Chained Future queue (`_pendingWrite = _pendingWrite.then(...)`) serializes byte writes across arbitrary chunk offsets, preventing thread races, pointer jumps, and disk corruption.

3. **Atomic Checkpoint & Safe Resume (`lib/engine/checkpoint_manager.dart`):**
   * Writes progress to `.download-part` and saves state in `.checkpoint.json`.
   * On relaunch or network reconnect, inspects saved byte positions and resumes only the remaining bytes without redownloading.

4. **Automated Movie Source Resolver (`lib/sources/omnisave_resolver.dart`):**
   * Implements automated handshake with `videodownloader.site` (`https://h5-api.aoneroom.com`).
   * Negotiates guest sessions via `/wefeed-h5api-bff/country-code` to obtain JWT Bearer tokens.
   * Automates search (`/subject/search`), detail inspection (`/detail`), and video stream extraction (`/subject/download`).

---

## Quick Start & CLI Usage

### 1. Search for Movies & Shows
```bash
dart run bin/movie_downloader.dart search "Inception"
```

### 2. Automated Search & Download
```bash
dart run bin/movie_downloader.dart download "Dune" --res 1080 --conns 8
```

### 3. Direct Parallel URL Download
Download any video URL using the multi-part parallel range engine:
```bash
dart run bin/movie_downloader.dart direct "https://example.com/movie.mp4" --out "my_movie.mp4" --conns 8
```

---

## Programmatic Usage in Dart / Flutter

```dart
import 'dart:io';
import 'package:movie_download_engine/movie_download_engine.dart';

void main() async {
  // 1. Resolve movie from videodownloader.site
  final resolver = OmniSaveMovieResolver();
  final searchResults = await resolver.search('Dune');
  final resolved = await resolver.resolve(searchResults.first, preferredResolution: 1080);

  // 2. Launch high-speed multi-connection downloader
  final engine = HttpRangeDownloadEngine();
  final job = DownloadJob(
    id: 'movie_1',
    title: resolved.movie.title,
    url: resolved.selectedStream!.url,
    targetFile: File('./Dune.mp4'),
    numberOfConnections: 8,
  );

  engine.progressStream.listen((progress) {
    print('${progress.percentage.toStringAsFixed(1)}% @ ${progress.humanSpeed} (ETA: ${progress.eta})');
  });

  await engine.start(job);
  print('Download complete!');
}
```
