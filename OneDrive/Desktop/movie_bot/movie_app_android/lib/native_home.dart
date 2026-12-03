import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';

const api = 'http://127.0.0.1:8000/api';
const bg = Color(0xFF090B10);
const panel = Color(0xFF171B24);
const red = Color(0xFFE50914);

class NightFlixHome extends StatefulWidget {
  final void Function(String, String) onPlay;
  const NightFlixHome({super.key, required this.onPlay});
  @override
  State<NightFlixHome> createState() => _NightFlixHomeState();
}

class _NightFlixHomeState extends State<NightFlixHome> {
  int tab = 0;
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> movies = [], shows = [], downloads = [];
  final query = TextEditingController();
  Timer? timer;

  @override
  void initState() {
    super.initState();
    loadCatalog();
    loadDownloads();
    timer = Timer.periodic(const Duration(seconds: 6), (_) { if (tab == 2) loadDownloads(); });
  }
  @override
  void dispose() { timer?.cancel(); query.dispose(); super.dispose(); }

  Future<Map<String, dynamic>> request(String path, {Map<String, dynamic>? body}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final uri = Uri.parse(api + path);
      final req = body == null ? await client.getUrl(uri) : await client.postUrl(uri);
      if (body != null) { req.headers.contentType = ContentType.json; req.write(jsonEncode(body)); }
      final res = await req.close().timeout(const Duration(seconds: 25));
      final raw = await utf8.decoder.bind(res).join();
      if (res.statusCode < 200 || res.statusCode >= 300) throw HttpException('HTTP ' + res.statusCode.toString());
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } finally { client.close(force: true); }
  }

  Future<void> loadCatalog({String? search}) async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final suffix = search == null || search.trim().isEmpty ? '' : '&query=' + Uri.encodeQueryComponent(search.trim());
      final results = await Future.wait([
        request('/catalog?kind=movie' + suffix),
        request('/catalog?kind=series' + suffix),
      ]);
      if (!mounted) return;
      setState(() {
        movies = List<Map<String, dynamic>>.from(results[0]['metas'] ?? []);
        shows = List<Map<String, dynamic>>.from(results[1]['metas'] ?? []);
        loading = false;
      });
    } catch (_) {
      if (mounted) setState(() { loading = false; error = 'Could not load titles. Check your connection and retry.'; });
    }
  }

  Future<void> loadDownloads() async {
    try {
      final r = await request('/downloads');
      if (mounted) setState(() => downloads = List<Map<String, dynamic>>.from(r['downloads'] ?? []));
    } catch (_) {}
  }

  void openDetails(Map<String, dynamic> item) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => NightFlixDetails(item: item, onPlay: widget.onPlay)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bg,
    body: SafeArea(child: IndexedStack(index: tab, children: [homePage(), searchPage(), downloadsPage()])),
    bottomNavigationBar: NavigationBar(
      backgroundColor: const Color(0xFF11151D), indicatorColor: red.withValues(alpha: .2),
      selectedIndex: tab,
      onDestinationSelected: (v) { setState(() => tab = v); if (v == 2) loadDownloads(); },
      destinations: const [
        NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
        NavigationDestination(icon: Icon(Icons.search), label: 'Search'),
        NavigationDestination(icon: Icon(Icons.download_outlined), selectedIcon: Icon(Icons.download), label: 'Downloads'),
      ],
    ),
  );

  Widget header(String subtitle) => Padding(
    padding: const EdgeInsets.fromLTRB(17, 17, 17, 13),
    child: Row(children: [
      Container(width: 42, height: 42, decoration: BoxDecoration(color: red, borderRadius: BorderRadius.circular(13)),
        child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 32)),
      const SizedBox(width: 11),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('NIGHTFLIX', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900, letterSpacing: 1.3)),
        Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 11)),
      ])),
      IconButton(onPressed: () => loadCatalog(), icon: const Icon(Icons.refresh, color: Colors.white70)),
    ]),
  );

  Widget homePage() => CustomScrollView(slivers: [
    SliverToBoxAdapter(child: header('Movies, series and anime')),
    if (loading && movies.isEmpty)
      const SliverFillRemaining(child: Center(child: CircularProgressIndicator(color: red)))
    else if (error != null && movies.isEmpty)
      SliverFillRemaining(child: empty(error!, loadCatalog))
    else ...[
      if (movies.isNotEmpty) SliverToBoxAdapter(child: featured(movies.first)),
      if (movies.isNotEmpty) SliverToBoxAdapter(child: section('Popular movies', movies)),
      if (shows.isNotEmpty) SliverToBoxAdapter(child: section('Popular series', shows)),
      if (movies.isEmpty && shows.isEmpty) SliverFillRemaining(child: empty('No titles found.', loadCatalog)),
    ],
  ]);

  Widget featured(Map<String, dynamic> item) {
    final image = (item['background'] ?? item['poster'] ?? '').toString();
    return GestureDetector(
      onTap: () => openDetails(item),
      child: Container(
        height: 235, margin: const EdgeInsets.fromLTRB(16, 3, 16, 17),
        decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(18),
          image: image.isEmpty ? null : DecorationImage(image: NetworkImage(image), fit: BoxFit.cover)),
        child: Container(
          alignment: Alignment.bottomLeft, padding: const EdgeInsets.all(17),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Colors.transparent, Color(0xF0000000)])),
          child: Column(mainAxisAlignment: MainAxisAlignment.end, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('FEATURED', style: TextStyle(color: Color(0xFFFF777D), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 2)),
            const SizedBox(height: 5),
            Text((item['name'] ?? 'Discover NightFlix').toString(), maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: red),
              onPressed: () => openDetails(item), icon: const Icon(Icons.play_arrow), label: const Text('Explore')),
          ]),
        ),
      ),
    );
  }

  Widget section(String title, List<Map<String, dynamic>> items) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(padding: const EdgeInsets.fromLTRB(17, 6, 17, 11),
        child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
      SizedBox(height: 210, child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16), scrollDirection: Axis.horizontal,
        itemCount: items.length, separatorBuilder: (_, __) => const SizedBox(width: 11),
        itemBuilder: (_, i) => card(items[i]),
      )),
      const SizedBox(height: 12),
    ],
  );

  Widget card(Map<String, dynamic> item) => GestureDetector(
    onTap: () => openDetails(item),
    child: SizedBox(width: 125, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(11), child: poster((item['poster'] ?? '').toString()))),
      const SizedBox(height: 6),
      Text((item['name'] ?? 'Untitled').toString(), maxLines: 2, overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12)),
      Text((item['releaseInfo'] ?? item['year'] ?? '').toString(), style: const TextStyle(color: Colors.white54, fontSize: 10)),
    ])),
  );

  Widget poster(String url) => url.isEmpty
    ? Container(color: panel, child: const Center(child: Icon(Icons.movie_outlined, color: Colors.white38, size: 34)))
    : Image.network(url, width: double.infinity, fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(color: panel, child: const Center(child: Icon(Icons.broken_image_outlined, color: Colors.white38))));

  Widget searchPage() => Column(children: [
    header('Find something to watch'),
    Padding(padding: const EdgeInsets.fromLTRB(16, 2, 16, 13), child: TextField(
      controller: query, style: const TextStyle(color: Colors.white), textInputAction: TextInputAction.search,
      onSubmitted: (v) => loadCatalog(search: v),
      decoration: InputDecoration(
        hintText: 'Search movies and series', hintStyle: const TextStyle(color: Colors.white38),
        prefixIcon: const Icon(Icons.search, color: Colors.white54),
        suffixIcon: IconButton(onPressed: () => loadCatalog(search: query.text), icon: const Icon(Icons.arrow_forward, color: Colors.white70)),
        filled: true, fillColor: panel, border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide.none),
      ),
    )),
    Expanded(child: loading ? const Center(child: CircularProgressIndicator(color: red))
      : error != null ? empty(error!, () => loadCatalog(search: query.text))
      : GridView.builder(padding: const EdgeInsets.all(14),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: .52, crossAxisSpacing: 10, mainAxisSpacing: 12),
        itemCount: movies.length + shows.length, itemBuilder: (_, i) => card([...movies, ...shows][i]))),
  ]);

  Widget downloadsPage() => Column(children: [
    header('Downloads and offline library'),
    Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 10), child: Row(children: [
      Expanded(child: Text(downloads.length.toString() + ' items', style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w700))),
      IconButton(tooltip: 'Pause all', onPressed: () => request('/downloads/pause_all', body: {}).then((_) => loadDownloads()).catchError((_) {}), icon: const Icon(Icons.pause_circle_outline, color: Colors.white70)),
      IconButton(tooltip: 'Resume all', onPressed: () => request('/downloads/resume_all', body: {}).then((_) => loadDownloads()).catchError((_) {}), icon: const Icon(Icons.play_circle_outline, color: Colors.white70)),
      IconButton(onPressed: loadDownloads, icon: const Icon(Icons.refresh, color: Colors.white70)),
    ])),
    Expanded(child: downloads.isEmpty ? empty('Your downloads will appear here.', loadDownloads)
      : ListView.separated(padding: const EdgeInsets.fromLTRB(14, 0, 14, 18), itemCount: downloads.length,
        separatorBuilder: (_, __) => const SizedBox(height: 9),
        itemBuilder: (_, i) {
          final d = downloads[i]; final status = (d['status'] ?? 'unknown').toString();
          final pct = ((d['pct'] as num?) ?? 0).toDouble().clamp(0, 100);
          final gid = (d['gid'] ?? '').toString();
          return Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(13)),
            child: Row(children: [
              const Icon(Icons.movie_outlined, color: red, size: 29), const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text((d['name'] ?? 'Download').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                ClipRRect(borderRadius: BorderRadius.circular(5), child: LinearProgressIndicator(value: pct / 100, minHeight: 5, backgroundColor: Colors.white12, color: red)),
                const SizedBox(height: 4), Text(status + ' • ' + pct.toStringAsFixed(0) + '%', style: const TextStyle(color: Colors.white54, fontSize: 11)),
              ])),
              IconButton(onPressed: () {
                request(status == 'paused' ? '/downloads/resume' : '/downloads/pause', body: {'gid': gid})
                  .then((_) => loadDownloads()).catchError((_) {});
              }, icon: Icon(status == 'paused' ? Icons.play_arrow : Icons.pause, color: Colors.white70)),
            ]),
          );
        })),
  ]);

  Widget empty(String text, Future<void> Function() retry) => Center(child: Padding(
    padding: const EdgeInsets.all(26), child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.movie_filter_outlined, color: Colors.white38, size: 45), const SizedBox(height: 12),
      Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
      const SizedBox(height: 13), OutlinedButton.icon(onPressed: retry, icon: const Icon(Icons.refresh), label: const Text('Try again')),
    ]),
  ));
}

class NightFlixDetails extends StatefulWidget {
  final Map<String, dynamic> item;
  final void Function(String, String) onPlay;
  const NightFlixDetails({super.key, required this.item, required this.onPlay});
  @override
  State<NightFlixDetails> createState() => _NightFlixDetailsState();
}

class _NightFlixDetailsState extends State<NightFlixDetails> {
  Map<String, dynamic>? meta;
  List<Map<String, dynamic>> sources = [];
  bool loading = true, busy = false;
  String? message;

  Future<Map<String, dynamic>> request(String path, {Map<String, dynamic>? body}) async {
    final client = HttpClient();
    try {
      final req = body == null ? await client.getUrl(Uri.parse(api + path)) : await client.postUrl(Uri.parse(api + path));
      if (body != null) { req.headers.contentType = ContentType.json; req.write(jsonEncode(body)); }
      final res = await req.close().timeout(const Duration(seconds: 25));
      final raw = await utf8.decoder.bind(res).join();
      if (res.statusCode >= 400) throw HttpException('HTTP ' + res.statusCode.toString());
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } finally { client.close(force: true); }
  }

  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    final id = (widget.item['id'] ?? '').toString();
    final kind = widget.item['type'] == 'series' ? 'series' : 'movie';
    try {
      if (!RegExp(r'^tt\d+$').hasMatch(id)) throw Exception('Invalid title ID');
      final result = await request('/meta/' + kind + '/' + id);
      if (mounted) setState(() { meta = result; loading = false; });
    } catch (_) { if (mounted) setState(() { loading = false; message = 'Could not load title details.'; }); }
  }

  Future<void> findSources() async {
    setState(() { busy = true; message = null; });
    try {
      final id = (widget.item['id'] ?? '').toString();
      final kind = widget.item['type'] == 'series' ? 'series' : 'movie';
      final r = await request('/searchMovie?imdb_id=' + Uri.encodeQueryComponent(id) + '&type=' + kind);
      if (mounted) setState(() { sources = List<Map<String, dynamic>>.from(r['torrents'] ?? []); busy = false; });
    } catch (_) { if (mounted) setState(() { busy = false; message = 'Could not load sources. Try again.'; }); }
  }

  Future<void> download(Map<String, dynamic> source) async {
    try {
      await request('/download', body: {'magnet': source['magnet'] ?? source['url'], 'name': source['name'], 'fileIdx': source['fileIdx']});
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Added to downloads')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Download failed: ' + e.toString()))); }
  }

  Future<void> watch(Map<String, dynamic> source) async {
    setState(() { busy = true; message = 'Preparing stream…'; });
    try {
      final magnet = (source['magnet'] ?? source['url'] ?? '').toString();
      var r = await request('/prepare_stream', body: {'magnet': magnet, 'name': source['name'], 'fileIdx': source['fileIdx']});
      var state = (r['status'] ?? '').toString(), url = (r['streamUrl'] ?? '').toString();
      for (var i = 0; state != 'ready' && state != 'error' && i < 30; i++) {
        await Future.delayed(const Duration(seconds: 2));
        final path = '/prepare_stream?magnet=' + Uri.encodeQueryComponent(magnet) +
          '&name=' + Uri.encodeQueryComponent((source['name'] ?? '').toString()) + '&fileIdx=' + (source['fileIdx'] ?? '').toString();
        r = await request(path);
        state = (r['status'] ?? '').toString(); url = (r['streamUrl'] ?? '').toString();
        if (mounted) setState(() => message = (r['message'] ?? 'Buffering video…').toString());
      }
      if (state != 'ready' || url.isEmpty) throw Exception('Stream is not ready. Try another source.');
      if (!mounted) return;
      setState(() { busy = false; message = null; });
      widget.onPlay(url, (meta?['name'] ?? widget.item['name'] ?? 'NightFlix').toString());
    } catch (e) { if (mounted) setState(() { busy = false; message = e.toString(); }); }
  }

  @override
  Widget build(BuildContext context) {
    final title = (meta?['name'] ?? widget.item['name'] ?? 'Title').toString();
    final posterUrl = (meta?['background'] ?? widget.item['background'] ?? widget.item['poster'] ?? '').toString();
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(backgroundColor: bg, foregroundColor: Colors.white, title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: loading ? const Center(child: CircularProgressIndicator(color: red))
        : ListView(padding: const EdgeInsets.fromLTRB(17, 8, 17, 25), children: [
          ClipRRect(borderRadius: BorderRadius.circular(16), child: SizedBox(height: 205,
            child: posterUrl.isEmpty ? Container(color: panel) : Image.network(posterUrl, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: panel)))),
          const SizedBox(height: 15),
          Text(title, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: 5),
          Text((meta?['year'] ?? widget.item['releaseInfo'] ?? '').toString() + ' • IMDb ' + (meta?['imdbRating'] ?? '—').toString(),
            style: const TextStyle(color: Colors.white60)),
          const SizedBox(height: 12),
          Text((meta?['description'] ?? widget.item['description'] ?? 'No description available.').toString(),
            style: const TextStyle(color: Colors.white70, height: 1.45)),
          if (message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(message!, style: const TextStyle(color: Colors.orangeAccent))),
          const SizedBox(height: 16),
          FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: red, padding: const EdgeInsets.symmetric(vertical: 13)),
            onPressed: busy ? null : findSources,
            icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.search),
            label: Text(busy ? 'Please wait…' : 'Find available sources')),
          if (sources.isNotEmpty) ...[
            const SizedBox(height: 18),
            const Text('Available sources', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
            for (final source in sources)
              Container(margin: const EdgeInsets.only(top: 9), padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(13)),
                child: Row(children: [
                  const Icon(Icons.video_file_outlined, color: red, size: 27), const SizedBox(width: 9),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text((source['name'] ?? 'Video source').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    Text((source['quality'] ?? 'Unknown').toString() + ' • ' + (source['size'] ?? 'Unknown size').toString() + ' • ' + (source['seeds'] ?? '?').toString() + ' seeds',
                      style: const TextStyle(color: Colors.white54, fontSize: 10)),
                  ])),
                  IconButton(onPressed: () => download(source), icon: const Icon(Icons.download, color: Colors.white70)),
                  IconButton(onPressed: busy ? null : () => watch(source), icon: const Icon(Icons.play_circle_fill, color: red, size: 29)),
                ]),
              ),
          ],
        ]),
    );
  }
}
