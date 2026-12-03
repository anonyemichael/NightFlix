import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'widgets/title_media_actions.dart';

const api = 'http://127.0.0.1:8000/api';
const bg = Color(0xFF090B10);
const panel = Color(0xFF171B24);
const red = Color(0xFFE50914);
const muted = Color(0xFF9AA3B2);

class NightFlixHome extends StatefulWidget {
  final void Function(String, String) onPlay;
  final bool testMode;
  const NightFlixHome({super.key, required this.onPlay, this.testMode = false});
  @override
  State<NightFlixHome> createState() => _NightFlixHomeState();
}

class _NightFlixHomeState extends State<NightFlixHome> {
  int tab = 0;
  bool loading = true, loadingMore = false;
  String? error;
  List<Map<String, dynamic>> movies = [], shows = [], downloads = [], saved = [];
  Map<String, dynamic> downloadStats = {};
  final query = TextEditingController();
  final scroll = ScrollController();
  Timer? timer;
  int movieSkip = 0, seriesSkip = 0;
  bool moreMovies = true, moreSeries = true;
  bool tmdbActive = false;
  String? activeKind;
  String homeCategory = 'For You';

  Future<Map<String, dynamic>> request(String path, {Map<String, dynamic>? body}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final uri = Uri.parse(api + path);
      final req = body == null ? await client.getUrl(uri) : await client.postUrl(uri);
      if (body != null) { req.headers.contentType = ContentType.json; req.write(jsonEncode(body)); }
      final res = await req.close().timeout(const Duration(seconds: 30));
      final raw = await utf8.decoder.bind(res).join();
      if (res.statusCode < 200 || res.statusCode >= 300) throw HttpException('HTTP ${res.statusCode}');
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } finally { client.close(force: true); }
  }

  @override
  void initState() {
    super.initState();
    if (!widget.testMode) {
      loadCatalog(reset: true);
      loadDownloads();
      loadSaved();
      timer = Timer.periodic(const Duration(seconds: 8), (_) { if (tab == 4) loadDownloads(); });
    }
    scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    timer?.cancel(); scroll.dispose(); query.dispose(); super.dispose();
  }

  void _onScroll() {
    if (scroll.hasClients && scroll.position.extentAfter < 650) loadMore();
  }

  Future<void> loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList('nightflix_my_list') ?? [];
    if (!mounted) return;
    setState(() => saved = raw.map((s) => Map<String, dynamic>.from(jsonDecode(s) as Map)).toList());
  }

  Future<void> toggleSaved(Map<String, dynamic> item) async {
    final id = (item['id'] ?? '').toString();
    final exists = saved.any((x) => (x['id'] ?? '').toString() == id);
    final next = [...saved.where((x) => (x['id'] ?? '').toString() != id)];
    if (!exists) next.insert(0, item);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('nightflix_my_list', next.map(jsonEncode).toList());
    if (mounted) setState(() => saved = next);
  }

  Future<void> loadCatalog({bool reset = false, String? search, String? kind}) async {
    if (reset) {
      movieSkip = 0; seriesSkip = 0; moreMovies = true; moreSeries = true; activeKind = kind;
      if (mounted) setState(() { movies = []; shows = []; loading = true; error = null; });
    }
    try {
      final kinds = kind == null ? ['movie', 'series'] : [kind];
      final results = await Future.wait(kinds.map((k) async {
        final skip = k == 'movie' ? movieSkip : seriesSkip;
        if (search == null || search.trim().isEmpty) {
          final trending = await request('/trending?kind=${k == 'series' ? 'tv' : 'movie'}&window=week&page=${(skip ~/ 20) + 1}');
          if (trending['configured'] == true && (trending['metas'] as List? ?? []).isNotEmpty) return trending;
        }
        return request(
          '/catalog?kind=$k&skip=$skip'
          '${search == null || search.trim().isEmpty ? '' : '&query=${Uri.encodeQueryComponent(search.trim())}'}',
        );
      }));
      if (!mounted) return;
      setState(() {
        tmdbActive = results.any((r) => r['configured'] == true && (r['metas'] as List? ?? []).isNotEmpty);
        for (var i = 0; i < kinds.length; i++) {
          final k = kinds[i];
          final items = List<Map<String, dynamic>>.from(results[i]['metas'] ?? []);
          final isTmdb = results[i]['configured'] == true && items.isNotEmpty;
          final page = (results[i]['page'] as num?)?.toInt() ?? 1;
          final totalPages = (results[i]['totalPages'] as num?)?.toInt() ?? 1;
          if (k == 'movie') {
            movies = reset ? items : _merge(movies, items);
            movieSkip += items.length;
            moreMovies = isTmdb ? page < totalPages : items.length >= 20;
          } else {
            shows = reset ? items : _merge(shows, items);
            seriesSkip += items.length;
            moreSeries = isTmdb ? page < totalPages : items.length >= 20;
          }
        }
        loading = false; loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() { loading = false; loadingMore = false; error = 'Could not load the catalogue. Check your connection and retry.'; });
    }
  }

  List<Map<String, dynamic>> _merge(List<Map<String, dynamic>> old, List<Map<String, dynamic>> next) {
    final seen = old.map((e) => '${e['id']}').toSet();
    return [...old, ...next.where((e) => seen.add('${e['id']}'))];
  }

  Future<void> loadMore() async {
    if (loading || loadingMore || tab != 0 || (movies.isEmpty && shows.isEmpty)) return;
    if (activeKind == 'movie' && !moreMovies || activeKind == 'series' && !moreSeries || activeKind == null && !moreMovies && !moreSeries) return;
    setState(() => loadingMore = true);
    await loadCatalog(kind: activeKind);
  }

  Future<void> loadDownloads() async {
    try {
      final r = await request('/downloads');
      if (mounted) setState(() {
        downloads = List<Map<String, dynamic>>.from(r['downloads'] ?? []);
        downloadStats = Map<String, dynamic>.from(r['stats'] ?? {});
      });
    } catch (_) {}
  }

  void openSettings() {
    Navigator.push(context, MaterialPageRoute(builder: (_) => NightFlixSettings(request: request)));
  }

  void openDetails(Map<String, dynamic> item) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => NightFlixDetails(
      item: item, isSaved: saved.any((x) => '${x['id']}' == '${item['id']}'),
      onSave: () => toggleSaved(item), onOpen: openDetails, request: request, onPlay: widget.onPlay,
    )));
  }

  List<Map<String, dynamic>> get allTitles => [...movies, ...shows];

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bg,
    body: SafeArea(child: IndexedStack(index: tab, children: [
      homePage(), searchPage(), AnimePage(onOpen: openDetails, request: request, enabled: !widget.testMode),
      savedPage(), downloadsPage(),
    ])),
    bottomNavigationBar: NavigationBar(
      backgroundColor: const Color(0xFF11151D), indicatorColor: red.withValues(alpha: .20),
      selectedIndex: tab, onDestinationSelected: (v) {
        setState(() => tab = v);
        if (v == 4) loadDownloads();
      },
      destinations: const [
        NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
        NavigationDestination(icon: Icon(Icons.travel_explore), selectedIcon: Icon(Icons.travel_explore), label: 'Explore'),
        NavigationDestination(icon: Icon(Icons.animation_outlined), selectedIcon: Icon(Icons.animation), label: 'Anime'),
        NavigationDestination(icon: Icon(Icons.bookmark_border), selectedIcon: Icon(Icons.bookmark), label: 'My List'),
        NavigationDestination(icon: Icon(Icons.download_outlined), selectedIcon: Icon(Icons.download), label: 'Downloads'),
      ],
    ),
  );

  Widget header(String subtitle, {bool showRefresh = true, bool showSettings = false}) => Padding(
    padding: const EdgeInsets.fromLTRB(17, 15, 17, 12),
    child: Row(children: [
      Container(
        width: 43, height: 43,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          boxShadow: [BoxShadow(color: red.withValues(alpha: .22), blurRadius: 15, spreadRadius: 1)],
          border: Border.all(color: Colors.white.withValues(alpha: .12)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.asset('assets/branding/app_icon.png', fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const ColoredBox(
              color: red, child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 31),
            ),
          ),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('NIGHTFLIX', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900, letterSpacing: 1.4)),
        Text(subtitle, style: const TextStyle(color: muted, fontSize: 11)),
      ])),
      if (showRefresh) IconButton(onPressed: () => loadCatalog(reset: true), icon: const Icon(Icons.refresh, color: Colors.white70)),
      if (showSettings) IconButton(tooltip: 'Settings', onPressed: openSettings, icon: const Icon(Icons.settings_outlined, color: Colors.white70)),
    ]),
  );

  Widget homePage() => CustomScrollView(controller: scroll, slivers: [
    SliverToBoxAdapter(child: header('Movies • Series • Anime', showSettings: true)),
    SliverToBoxAdapter(child: _chips(['For You', 'Popular', 'Movies', 'Series'], homeCategory, (v) {
      setState(() => homeCategory = v);
      if (v == 'Movies') loadCatalog(reset: true, kind: 'movie');
      else if (v == 'Series') loadCatalog(reset: true, kind: 'series');
      else loadCatalog(reset: true);
    })),
    if (loading && movies.isEmpty && shows.isEmpty)
      const SliverFillRemaining(child: Center(child: CircularProgressIndicator(color: red)))
    else if (error != null && movies.isEmpty && shows.isEmpty)
      SliverFillRemaining(child: _empty(error!, () => loadCatalog(reset: true)))
    else ...[
      if (allTitles.isNotEmpty) SliverToBoxAdapter(child: featured(allTitles.first)),
      if (homeCategory == 'Movies')
        _posterGrid(movies)
      else if (homeCategory == 'Series')
        _posterGrid(shows)
      else ...[
        if (movies.isNotEmpty) SliverToBoxAdapter(child: section(tmdbActive ? 'Trending movies' : 'Popular movies', movies)),
        if (shows.isNotEmpty) SliverToBoxAdapter(child: section(tmdbActive ? 'Trending series' : 'Popular series', shows)),
      ],
      SliverToBoxAdapter(child: Padding(
        padding: const EdgeInsets.all(20),
        child: Center(child: loadingMore ? const CircularProgressIndicator(color: red)
          : OutlinedButton.icon(onPressed: loadMore, icon: const Icon(Icons.expand_more), label: const Text('Load more titles'))),
      )),
    ],
  ]);

  Widget featured(Map<String, dynamic> item) {
    final image = (item['background'] ?? item['poster'] ?? '').toString();
    return GestureDetector(
      onTap: () => openDetails(item),
      child: Container(
        height: 250, margin: const EdgeInsets.fromLTRB(16, 2, 16, 18),
        decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(18),
          image: image.isEmpty ? null : DecorationImage(image: NetworkImage(image), fit: BoxFit.cover)),
        child: Container(
          alignment: Alignment.bottomLeft, padding: const EdgeInsets.all(17),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Colors.transparent, Color(0xF0000000)])),
          child: Column(mainAxisAlignment: MainAxisAlignment.end, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('NIGHTFLIX PICK', style: TextStyle(color: Color(0xFFFF777D), fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 2)),
            const SizedBox(height: 5),
            Text((item['name'] ?? 'Discover something new').toString(), maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900)),
            const SizedBox(height: 7),
            Row(children: [
              FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: red),
                onPressed: () => openDetails(item), icon: const Icon(Icons.info_outline), label: const Text('More info')),
              const SizedBox(width: 8),
              IconButton.filledTonal(onPressed: () => toggleSaved(item), icon: Icon(
                saved.any((x) => '${x['id']}' == '${item['id']}') ? Icons.bookmark : Icons.bookmark_add_outlined)),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _chips(List<String> values, String selected, ValueChanged<String> onTap) => SizedBox(
    height: 45, child: ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16), scrollDirection: Axis.horizontal,
      itemCount: values.length, separatorBuilder: (_, __) => const SizedBox(width: 8),
      itemBuilder: (_, i) {
        final value = values[i], active = value == selected;
        return ChoiceChip(label: Text(value), selected: active, onSelected: (_) => onTap(value),
          selectedColor: red, backgroundColor: panel,
          labelStyle: TextStyle(color: active ? Colors.white : Colors.white70, fontWeight: FontWeight.w700));
      },
    ),
  );

  Widget section(String title, List<Map<String, dynamic>> items) => Column(
    crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.fromLTRB(17, 8, 17, 11),
        child: Row(children: [
          Expanded(child: Text(title, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
          TextButton(onPressed: () => setState(() => tab = 1), child: const Text('See all')),
        ]),
      ),
      SizedBox(height: 218, child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16), scrollDirection: Axis.horizontal,
        itemCount: items.length, separatorBuilder: (_, __) => const SizedBox(width: 11),
        itemBuilder: (_, i) => card(items[i]),
      )),
      const SizedBox(height: 10),
    ],
  );

  Widget card(Map<String, dynamic> item) => GestureDetector(
    onTap: () => openDetails(item),
    child: SizedBox(width: 126, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(11), child: poster((item['poster'] ?? '').toString()))),
      const SizedBox(height: 6),
      Text((item['name'] ?? 'Untitled').toString(), maxLines: 2, overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
      Text((item['releaseInfo'] ?? item['year'] ?? '').toString(), style: const TextStyle(color: muted, fontSize: 10)),
    ])),
  );

  Widget poster(String url) => url.isEmpty
    ? Container(color: panel, child: const Center(child: Icon(Icons.movie_outlined, color: Colors.white38, size: 34)))
    : Image.network(url, width: double.infinity, fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(color: panel, child: const Center(child: Icon(Icons.broken_image_outlined, color: Colors.white38))));

  Widget _posterGrid(List<Map<String, dynamic>> items) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
    sliver: SliverGrid.builder(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: .53, crossAxisSpacing: 10, mainAxisSpacing: 13),
      itemCount: items.length, itemBuilder: (_, i) => card(items[i]),
    ),
  );

  Widget searchPage() => ExplorePage(onOpen: openDetails, request: request);

  Widget savedPage() => CustomScrollView(slivers: [
    SliverToBoxAdapter(child: header('Your personal collection', showRefresh: false)),
    if (saved.isEmpty)
      SliverFillRemaining(child: _empty('Save movies, series and anime to find them here.', () async => loadSaved()))
    else
      SliverPadding(padding: const EdgeInsets.all(14), sliver: SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: .53, crossAxisSpacing: 10, mainAxisSpacing: 13),
        itemCount: saved.length, itemBuilder: (_, i) => card(saved[i]),
      )),
  ]);

  Future<void> downloadAction(String path, Map<String,dynamic> body) async {
    try { await request(path, body: body); await loadDownloads(); }
    catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('That action could not be completed.'))); }
  }

  Future<void> openDownloaded(Map<String,dynamic> item) async {
    try {
      final r = await request('/open_player', body: {'gid': item['gid'], 'name': item['name']});
      if (r['status'] != 'success' && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${r['message'] ?? 'Video is not ready to play.'}')));
      }
    } catch (_) {}
  }

  Widget downloadsPage() {
    final active = (downloadStats['active'] as num?)?.toInt() ?? 0;
    final speed = (downloadStats['downloadSpeed'] as num?)?.toInt() ?? 0;
    final engine = downloadStats['engineOnline'] == true;
    return Column(children: [
      header('Downloads and offline library', showRefresh: false),
      Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 12), child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(15),
          gradient: const LinearGradient(colors: [Color(0xFF35131B), Color(0xFF1A1C27)]),
          border: Border.all(color: Colors.white.withValues(alpha:.07)),
        ),
        child: Row(children: [
          Expanded(child: _downloadMetric('ACTIVE', '$active', Icons.downloading)),
          Expanded(child: _downloadMetric('SPEED', _speedLabel(speed), Icons.speed)),
          Expanded(child: _downloadMetric('ENGINE', engine ? 'Ready' : 'Offline', Icons.memory)),
        ]),
      )),
      Padding(padding: const EdgeInsets.fromLTRB(13, 0, 13, 10), child: Row(children: [
        Expanded(child: Text('${downloads.length} items • ${downloadStats['downloadDir'] ?? 'Download/NightFlix'}',
          maxLines:1, overflow:TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w700, fontSize:11))),
        IconButton(tooltip: 'Pause all', onPressed: () => downloadAction('/downloads/pause_all', {}),
          icon: const Icon(Icons.pause_circle_outline, color: Colors.white70)),
        IconButton(tooltip: 'Resume all', onPressed: () => downloadAction('/downloads/resume_all', {}),
          icon: const Icon(Icons.play_circle_outline, color: Colors.white70)),
        PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert, color:Colors.white70),
          onSelected: (v) {
            if(v=='clear') downloadAction('/downloads/clear', {});
            if(v=='folder') downloadAction('/downloads/open_folder', {});
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value:'folder',child:Text('Open downloads folder')),
            PopupMenuItem(value:'clear',child:Text('Clear finished tasks')),
          ],
        ),
        IconButton(onPressed: loadDownloads, icon: const Icon(Icons.refresh, color: Colors.white70)),
      ])),
      Expanded(child: downloads.isEmpty ? _empty('Your offline library is empty. Completed files will appear here.', loadDownloads)
        : ListView.separated(padding: const EdgeInsets.fromLTRB(14, 0, 14, 18), itemCount: downloads.length,
          separatorBuilder: (_, __) => const SizedBox(height: 9), itemBuilder: (_, i) {
            final d = downloads[i], status = (d['status'] ?? 'unknown').toString();
            final pct = ((d['pct'] as num?) ?? 0).toDouble().clamp(0, 100);
            final gid = (d['gid'] ?? '').toString();
            final total = (d['totalBytes'] as num?)?.toInt() ?? 0;
            final done = (d['completedBytes'] as num?)?.toInt() ?? 0;
            final rate = (d['downloadSpeed'] as num?)?.toInt() ?? 0;
            final eta = (d['etaSeconds'] as num?)?.toInt() ?? -1;
            final complete = status == 'complete';
            final failed = status == 'error';
            return Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(
              color: panel, borderRadius: BorderRadius.circular(13),
              border: Border.all(color: Colors.white.withValues(alpha:.05))),
              child: Column(crossAxisAlignment:CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(width:42,height:54,decoration:BoxDecoration(color:const Color(0xFF252A35),borderRadius:BorderRadius.circular(7)),
                    child:Icon(complete?Icons.video_file_outlined:Icons.downloading,color:complete?Colors.greenAccent:red)),
                  const SizedBox(width:10),
                  Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                    Text((d['name'] ?? 'Download').toString(),maxLines:2,overflow:TextOverflow.ellipsis,
                      style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
                    const SizedBox(height:4),
                    Text('${d['engine'] ?? d['folder'] ?? d['kind'] ?? 'Video'} • $status',
                      style:TextStyle(color:failed?const Color(0xFFFF777D):muted,fontSize:11)),
                  ])),
                  if(complete) IconButton(tooltip:'Play local file',onPressed:()=>openDownloaded(d),
                    icon:const Icon(Icons.play_circle_fill,color:Colors.white,size:29))
                  else if(d['canPlayWhileDownloading']==true)
                    IconButton(tooltip:'Watch while downloading',onPressed:()=>openDownloaded(d),
                      icon:const Icon(Icons.play_circle_outline,color:Colors.white,size:27)),
                  if(!complete && d['canPause'] != false &&
                    (status=='paused' || status=='downloading' || status=='connecting' || status=='queued'))
                    IconButton(tooltip:status=='paused'?'Resume':'Pause',
                      onPressed:()=>downloadAction(status=='paused'?'/downloads/resume':'/downloads/pause',{'gid':gid}),
                      icon:Icon(status=='paused'?Icons.play_arrow:Icons.pause,color:Colors.white70)),
                  if(failed) IconButton(tooltip:'Retry',onPressed:()=>downloadAction('/downloads/retry',{'gid':gid}),
                    icon:const Icon(Icons.refresh,color:Colors.white70)),
                  IconButton(tooltip:'Remove',onPressed:()=>downloadAction('/cancel',{'gid':gid,'delete_files':false}),
                    icon:const Icon(Icons.close,color:Colors.white54,size:19)),
                ]),
                const SizedBox(height:10),
                ClipRRect(borderRadius:BorderRadius.circular(5),child:LinearProgressIndicator(
                  value:complete?1:pct/100,minHeight:5,backgroundColor:Colors.white12,
                  color:failed?const Color(0xFFFF777D):complete?Colors.greenAccent:red)),
                const SizedBox(height:7),
                Row(children:[
                  Text('${pct.toStringAsFixed(0)}% • ${_bytesLabel(done)} / ${_bytesLabel(total)}',
                    style:const TextStyle(color:muted,fontSize:10)),
                  const Spacer(),
                  if(rate>0) Text('${_speedLabel(rate)}/s',style:const TextStyle(color:Colors.white70,fontSize:10)),
                  if(eta>0) Text(' • ${_etaLabel(eta)}',style:const TextStyle(color:muted,fontSize:10)),
                ]),
                if(d['error']!=null) Padding(padding:const EdgeInsets.only(top:6),
                  child:Text('${d['error']}',style:const TextStyle(color:Color(0xFFFF777D),fontSize:11))),
              ]),
            );
          })),
    ]);
  }

  Widget _downloadMetric(String label,String value,IconData icon) => Column(children:[
    Icon(icon,color:const Color(0xFFFF777D),size:19),const SizedBox(height:5),
    Text(value,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w900,fontSize:15)),
    Text(label,style:const TextStyle(color:Colors.white54,fontSize:9,letterSpacing:1)),
  ]);

  String _speedLabel(int bytes) => bytes >= 1024*1024
    ? '${(bytes/1024/1024).toStringAsFixed(1)} MB'
    : bytes >= 1024 ? '${(bytes/1024).toStringAsFixed(0)} KB' : '$bytes B';
  String _bytesLabel(int bytes) => bytes >= 1024*1024*1024
    ? '${(bytes/1024/1024/1024).toStringAsFixed(1)} GB'
    : bytes >= 1024*1024 ? '${(bytes/1024/1024).toStringAsFixed(1)} MB'
    : bytes >= 1024 ? '${(bytes/1024).toStringAsFixed(0)} KB' : '$bytes B';
  String _etaLabel(int seconds) => seconds >= 3600
    ? '${seconds~/3600}h ${(seconds%3600)~/60}m'
    : seconds >= 60 ? '${seconds~/60}m ${seconds%60}s' : '${seconds}s';


  Widget _empty(String message, Future<void> Function() retry) => Center(child: Padding(
    padding: const EdgeInsets.all(26), child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.movie_filter_outlined, color: Colors.white38, size: 45), const SizedBox(height: 12),
      Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
      const SizedBox(height: 13), OutlinedButton.icon(onPressed: retry, icon: const Icon(Icons.refresh), label: const Text('Try again')),
    ]),
  ));
}

class ExplorePage extends StatefulWidget {
  final void Function(Map<String, dynamic>) onOpen;
  final Future<Map<String, dynamic>> Function(String) request;
  const ExplorePage({super.key, required this.onOpen, required this.request});
  @override
  State<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends State<ExplorePage> {
  final controller = TextEditingController();
  final scroll = ScrollController();
  List<Map<String, dynamic>> results = [];
  bool loading = false, more = false;
  String kind = 'all', genre = 'Any genre', country = 'Any country', sort = 'Relevance';
  String year = '';
  int page = 0;
  static const genres = ['Any genre','Action','Adventure','Animation','Comedy','Crime','Documentary','Drama','Fantasy','Horror','Mystery','Romance','Science Fiction','Thriller'];
  static const countries = ['Any country','US','GB','JP','KR','IN','FR','DE','CA','AU'];
  @override
  void initState() { super.initState(); scroll.addListener(_onScroll); }
  @override
  void dispose() { controller.dispose(); scroll.dispose(); super.dispose(); }
  void _onScroll() { if (scroll.hasClients && scroll.position.extentAfter < 500) search(next: true); }

  Future<void> search({bool next = false}) async {
    if (loading || (next && !more)) return;
    if (!next) { page = 0; results = []; }
    setState(() => loading = true);
    try {
      final kinds = kind == 'all' ? ['movie','series','anime'] : [kind];
      final fetched = await Future.wait(kinds.map((k) => widget.request(
        k == 'anime'
          ? '/anime/catalog?page=${page + 1}&perPage=24${controller.text.trim().isEmpty ? '' : '&query=${Uri.encodeQueryComponent(controller.text.trim())}'}'
          : '/catalog?kind=$k&skip=${page * 24}${controller.text.trim().isEmpty ? '' : '&query=${Uri.encodeQueryComponent(controller.text.trim())}'}',
      )));
      final items = fetched.expand((r) => List<Map<String, dynamic>>.from(r['metas'] ?? [])).toList();
      final filtered = items.where((m) {
        final gs = (m['genres'] is List ? m['genres'] as List : [m['genre']]).map((e) => '$e'.toLowerCase()).join('|');
        final c = (m['country'] ?? m['countryOfOrigin'] ?? '').toString().toUpperCase();
        final y = (m['year'] ?? m['releaseInfo'] ?? '').toString();
        final countryAliases = <String,List<String>>{
          'US':['US','UNITED STATES','USA'], 'GB':['GB','UNITED KINGDOM','UK'],
          'JP':['JP','JAPAN'], 'KR':['KR','SOUTH KOREA','KOREA'],
          'IN':['IN','INDIA'], 'FR':['FR','FRANCE'], 'DE':['DE','GERMANY'],
          'CA':['CA','CANADA'], 'AU':['AU','AUSTRALIA'],
        };
        final matchesCountry = country == 'Any country' ||
          (countryAliases[country] ?? [country]).any((v)=>c.contains(v));
        return (genre == 'Any genre' || gs.contains(genre.toLowerCase())) &&
          matchesCountry && (year.isEmpty || y.contains(year));
      }).toList();
      if (sort == 'Newest') filtered.sort((a,b) => '${b['year']}'.compareTo('${a['year']}'));
      if (sort == 'Highest rated') filtered.sort((a,b) => _rating(b).compareTo(_rating(a)));
      if (mounted) setState(() {
        final ids = results.map((e) => '${e['id']}').toSet();
        results = [...results, ...filtered.where((e) => ids.add('${e['id']}'))];
        page++; more = items.length >= 24; loading = false;
      });
    } catch (_) { if (mounted) setState(() => loading = false); }
  }
  double _rating(Map<String,dynamic> m) => double.tryParse('${m['imdbRating'] ?? 0}') ?? 0;

  @override
  Widget build(BuildContext context) => Column(children: [
    Padding(padding: const EdgeInsets.fromLTRB(17, 17, 17, 12), child: Row(children: [
      const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('EXPLORE', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 1)),
        Text('Search movies, series and anime', style: TextStyle(color: muted, fontSize: 11)),
      ])),
      IconButton(onPressed: () => setState(() { kind='all'; genre='Any genre'; country='Any country'; year=''; sort='Relevance'; controller.clear(); results=[]; }),
        icon: const Icon(Icons.restart_alt, color: Colors.white70)),
    ])),
    Padding(padding: const EdgeInsets.symmetric(horizontal: 15), child: TextField(
      controller: controller, style: const TextStyle(color: Colors.white),
      textInputAction: TextInputAction.search, onSubmitted: (_) => search(),
      decoration: InputDecoration(hintText: 'Title, keyword, franchise…', hintStyle: const TextStyle(color: muted),
        prefixIcon: const Icon(Icons.search, color: muted),
        suffixIcon: IconButton(onPressed: search, icon: const Icon(Icons.arrow_forward, color: Colors.white)),
        filled: true, fillColor: panel, border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none)),
    )),
    const SizedBox(height: 10),
    SizedBox(height: 44, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 15), children: [
      _filter('Type', kind, ['all','movie','series','anime'], (v) => kind=v),
      _filter('Genre', genre, genres, (v) => genre=v),
      _filter('Country', country, countries, (v) => country=v),
      _filter('Sort', sort, ['Relevance','Newest','Highest rated'], (v) => sort=v),
    ])),
    Padding(padding: const EdgeInsets.fromLTRB(15, 8, 15, 8), child: Row(children: [
      const Text('Year', style: TextStyle(color: muted, fontSize: 12)),
      const SizedBox(width: 10),
      SizedBox(width: 90, height: 38, child: TextField(
        style: const TextStyle(color: Colors.white, fontSize: 13), keyboardType: TextInputType.number,
        decoration: InputDecoration(hintText: 'e.g. 2024', hintStyle: const TextStyle(color: muted, fontSize: 11),
          filled: true, fillColor: panel, contentPadding: const EdgeInsets.symmetric(horizontal: 9),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none)),
        onChanged: (v) => year=v,
      )),
      const Spacer(),
      FilledButton(onPressed: search, style: FilledButton.styleFrom(backgroundColor: red), child: const Text('Apply filters')),
    ])),
    Expanded(child: results.isEmpty && !loading
      ? Center(child: Text('Search titles or apply filters to explore.', style: const TextStyle(color: muted)))
      : GridView.builder(controller: scroll, padding: const EdgeInsets.all(13),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: .53, crossAxisSpacing: 10, mainAxisSpacing: 12),
        itemCount: results.length + (loading ? 1 : 0),
        itemBuilder: (_, i) => i >= results.length
          ? const Center(child: CircularProgressIndicator(color: red))
          : _miniCard(results[i], widget.onOpen))),
  ]);

  Widget _filter(String label, String value, List<String> options, ValueChanged<String> set) => Padding(
    padding: const EdgeInsets.only(right: 7), child: PopupMenuButton<String>(
      onSelected: (v) { setState(() => set(v)); },
      itemBuilder: (_) => options.map((v) => PopupMenuItem(value: v, child: Text(v))).toList(),
      child: Chip(label: Text('$label: $value', style: const TextStyle(color: Colors.white70, fontSize: 11)),
        backgroundColor: panel, side: BorderSide.none, avatar: const Icon(Icons.tune, size: 14, color: muted)),
    ),
  );
}

class AnimePage extends StatefulWidget {
  final void Function(Map<String, dynamic>) onOpen;
  final Future<Map<String, dynamic>> Function(String) request;
  final bool enabled;
  const AnimePage({super.key, required this.onOpen, required this.request, this.enabled = true});
  @override
  State<AnimePage> createState() => _AnimePageState();
}

class _AnimePageState extends State<AnimePage> {
  final scroll = ScrollController();
  final query = TextEditingController();
  List<Map<String, dynamic>> items = [];
  bool loading = true, loadingMore = false, hasMore = true;
  int page = 1;
  String section = 'Trending', season = _currentSeason(), genre = 'Any genre', format = 'Any format';
  int seasonYear = DateTime.now().year;
  static const genres = ['Any genre','Action','Adventure','Comedy','Drama','Fantasy','Horror','Mystery','Romance','Sci-Fi','Slice of Life','Sports'];
  static const seasons = ['WINTER','SPRING','SUMMER','FALL'];
  static String _currentSeason() {
    final m = DateTime.now().month;
    if (m <= 3) return 'WINTER'; if (m <= 6) return 'SPRING'; if (m <= 9) return 'SUMMER'; return 'FALL';
  }
  @override
  void initState() { super.initState(); scroll.addListener(_onScroll); if (widget.enabled) load(reset: true); }
  @override
  void dispose() { scroll.dispose(); query.dispose(); super.dispose(); }
  void _onScroll() { if (scroll.hasClients && scroll.position.extentAfter < 600) load(); }

  Future<void> load({bool reset = false}) async {
    if (loadingMore || (!reset && (!hasMore || loading))) return;
    if (reset) { page=1; hasMore=true; items=[]; }
    setState(() { if (reset) loading=true; else loadingMore=true; });
    try {
      final params = <String>[
        'page=$page','perPage=24',
        'sort=${section == 'Popular' ? 'POPULARITY_DESC' : section == 'Upcoming' ? 'START_DATE' : 'TRENDING_DESC'}',
        if (query.text.trim().isNotEmpty) 'query=${Uri.encodeQueryComponent(query.text.trim())}',
        if (section == 'Seasonal') 'season=$season',
        if (section == 'Seasonal') 'seasonYear=$seasonYear',
        if (section == 'Upcoming') 'status=NOT_YET_RELEASED',
        if (section == 'Airing') 'status=RELEASING',
        if (genre != 'Any genre') 'genre=${Uri.encodeQueryComponent(genre)}',
        if (format != 'Any format') 'format=$format',
      ];
      final r = await widget.request('/anime/catalog?${params.join('&')}');
      final incoming = List<Map<String, dynamic>>.from(r['metas'] ?? []);
      final info = Map<String,dynamic>.from(r['pageInfo'] ?? {});
      if (mounted) setState(() {
        final ids = items.map((e) => '${e['id']}').toSet();
        items = [...items, ...incoming.where((e) => ids.add('${e['id']}'))];
        hasMore = info['hasNextPage'] == true && incoming.isNotEmpty;
        page++; loading=false; loadingMore=false;
      });
    } catch (_) { if (mounted) setState(() { loading=false; loadingMore=false; }); }
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(controller: scroll, slivers: [
    SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(17,17,17,12), child: Row(children: [
      const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('ANIME UNIVERSE', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: .8)),
        Text('Seasonal releases, classics and what is next', style: TextStyle(color: muted, fontSize: 11)),
      ])),
      IconButton(onPressed: () => load(reset: true), icon: const Icon(Icons.refresh, color: Colors.white70)),
    ]))),
    SliverToBoxAdapter(child: _chips()),
    if (section == 'Seasonal') SliverToBoxAdapter(child: _seasonControls()),
    SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(15, 10, 15, 10), child: TextField(
      controller: query, style: const TextStyle(color: Colors.white), textInputAction: TextInputAction.search,
      onSubmitted: (_) => load(reset: true),
      decoration: InputDecoration(hintText: 'Search anime titles…', hintStyle: const TextStyle(color: muted),
        prefixIcon: const Icon(Icons.search, color: muted), suffixIcon: IconButton(onPressed: () => load(reset: true), icon: const Icon(Icons.arrow_forward)),
        filled: true, fillColor: panel, border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide.none)),
    ))),
    SliverToBoxAdapter(child: SizedBox(height: 43, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 15), children: [
      _animeMenu('Genre', genre, genres, (v) => genre=v),
      _animeMenu('Format', format, ['Any format','TV','MOVIE','OVA','ONA','SPECIAL'], (v) => format=v),
    ]))),
    if (loading && items.isEmpty) const SliverFillRemaining(child: Center(child: CircularProgressIndicator(color: red)))
    else if (items.isEmpty) SliverFillRemaining(child: Center(child: Text('No anime results. Check your connection or change filters.', style: const TextStyle(color: muted))))
    else SliverPadding(padding: const EdgeInsets.all(13), sliver: SliverGrid.builder(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: .53, crossAxisSpacing: 10, mainAxisSpacing: 13),
      itemCount: items.length + (loadingMore ? 3 : 0),
      itemBuilder: (_, i) => i >= items.length ? const Center(child: CircularProgressIndicator(color: red)) : _miniCard(items[i], widget.onOpen),
    )),
    if (!hasMore && items.isNotEmpty) const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(20), child: Center(child: Text('You are all caught up.', style: TextStyle(color: muted))))),
  ]);

  Widget _chips() => SizedBox(height: 44, child: ListView(
    padding: const EdgeInsets.symmetric(horizontal: 15), scrollDirection: Axis.horizontal,
    children: ['Trending','Popular','Seasonal','Airing','Upcoming'].map((s) => Padding(padding: const EdgeInsets.only(right: 7),
      child: ChoiceChip(label: Text(s), selected: section==s, selectedColor: red, backgroundColor: panel,
        labelStyle: const TextStyle(color: Colors.white), onSelected: (_) => setState(() { section=s; load(reset:true); }))))
      .toList(),
  ));

  Widget _seasonControls() => Padding(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8), child: Row(children: [
    DropdownButton<String>(value: season, dropdownColor: panel, items: seasons.map((s) => DropdownMenuItem(value:s, child:Text(s))).toList(),
      onChanged: (v) { if(v!=null) setState(() { season=v; load(reset:true); }); }),
    const SizedBox(width: 10),
    IconButton(onPressed: () => setState(() { seasonYear--; load(reset:true); }), icon: const Icon(Icons.chevron_left)),
    Text('$seasonYear', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
    IconButton(onPressed: () => setState(() { seasonYear++; load(reset:true); }), icon: const Icon(Icons.chevron_right)),
  ]));

  Widget _animeMenu(String label, String value, List<String> options, ValueChanged<String> set) => Padding(
    padding: const EdgeInsets.only(right: 7), child: PopupMenuButton<String>(
      onSelected: (v) { setState(() { set(v); load(reset:true); }); },
      itemBuilder: (_) => options.map((v) => PopupMenuItem(value:v, child:Text(v))).toList(),
      child: Chip(label: Text('$label: $value', style: const TextStyle(color: Colors.white70, fontSize: 11)),
        backgroundColor: panel, side: BorderSide.none),
    ),
  );
}

Widget _miniCard(Map<String, dynamic> item, void Function(Map<String,dynamic>) onOpen) {
  final poster = (item['poster'] ?? '').toString();
  return GestureDetector(onTap: () => onOpen(item), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(11), child: poster.isEmpty
      ? Container(color: panel, child: const Center(child: Icon(Icons.movie, color: muted)))
      : Image.network(poster, width: double.infinity, fit: BoxFit.cover,
        errorBuilder: (_,__,___) => Container(color: panel, child: const Icon(Icons.broken_image, color: muted))))),
    const SizedBox(height: 6),
    Text((item['name'] ?? 'Untitled').toString(), maxLines: 2, overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
    Text((item['releaseInfo'] ?? item['year'] ?? '').toString(), style: const TextStyle(color: muted, fontSize: 10)),
  ]));
}

class NightFlixDetails extends StatefulWidget {
  final Map<String, dynamic> item;
  final bool isSaved;
  final VoidCallback onSave;
  final void Function(Map<String,dynamic>)? onOpen;
  final Future<Map<String,dynamic>> Function(String,{Map<String,dynamic>? body}) request;
  final void Function(String, String) onPlay;
  const NightFlixDetails({super.key, required this.item, required this.isSaved, required this.onSave, required this.request, required this.onPlay, this.onOpen});
  @override
  State<NightFlixDetails> createState() => _NightFlixDetailsState();
}

class _NightFlixDetailsState extends State<NightFlixDetails> {
  Map<String, dynamic>? meta;
  bool loading = true, saved = false;
  int? selectedSeason;
  String? message;
  bool loadingEpisodes = false, downloadingSelected = false;
  final Map<int, List<Map<String,dynamic>>> tmdbEpisodes = {};
  final Set<int> selectedEpisodes = {};
  @override
  void initState() { super.initState(); saved = widget.isSaved; load(); }

  void toggleSave() { widget.onSave(); setState(() => saved = !saved); }

  Future<void> load() async {
    final id = (widget.item['id'] ?? '').toString();
    try {
      Map<String,dynamic> result;
      if (id.startsWith('tmdb:')) {
        final parts = id.split(':');
        if (parts.length == 3) {
          final full = await widget.request('/tmdb/meta/${parts[1]}/${parts[2]}');
          result = full.isEmpty ? widget.item : full;
        } else {
          result = widget.item;
        }
      } else if (id.startsWith('anilist:')) {
        final client = HttpClient();
        try {
          final animeId = id.substring('anilist:'.length);
          final res = await client.getUrl(Uri.parse('$api/anime/meta/$animeId'));
          final response = await (await res.close()).transform(utf8.decoder).join();
          final full = Map<String,dynamic>.from(jsonDecode(response) as Map);
          result = full.isEmpty ? widget.item : full;
        } finally { client.close(force:true); }
      } else if (RegExp(r'^tt\d+$').hasMatch(id)) {
        final kind = widget.item['type'] == 'series' ? 'series' : 'movie';
        final client = HttpClient();
        try {
          final res = await client.getUrl(Uri.parse('$api/meta/$kind/$id'));
          final response = await (await res.close()).transform(utf8.decoder).join();
          result = Map<String,dynamic>.from(jsonDecode(response) as Map);
        } finally { client.close(force:true); }
      } else {
        result = widget.item;
      }
      if (mounted) {
        setState(() { meta=result; loading=false; });
        final seasons = result['seasons'] as List? ?? [];
        if (seasons.isNotEmpty) {
          final firstSeason = int.tryParse('${(seasons.first as Map)['season']}');
          if (firstSeason != null) {
            selectedSeason = firstSeason;
            await _loadTmdbSeason(firstSeason);
          }
        }
      }
    } catch (_) { if (mounted) setState(() { meta=widget.item; loading=false; message='Some metadata could not be loaded.'; }); }
  }

  Future<void> _loadTmdbSeason(int season) async {
    final rawId = (meta?['tmdbId'] ?? widget.item['tmdbId'] ?? '').toString();
    final id = int.tryParse(rawId);
    if (id == null || tmdbEpisodes.containsKey(season)) return;
    setState(() => loadingEpisodes = true);
    try {
      final result = await widget.request('/tmdb/season/$id/$season');
      final list = (result['episodes'] as List? ?? []).whereType<Map>()
          .map((e) => Map<String,dynamic>.from(e)).toList();
      if (mounted) setState(() { tmdbEpisodes[season] = list; loadingEpisodes = false; });
    } catch (_) {
      if (mounted) setState(() => loadingEpisodes = false);
    }
  }

  Future<void> _downloadSelected(List<dynamic> episodes) async {
    if (downloadingSelected || selectedEpisodes.isEmpty) return;
    final id = (meta?['imdbId'] ?? meta?['imdb_id'] ?? meta?['imdb'] ??
      widget.item['imdbId'] ?? widget.item['imdb_id'] ?? widget.item['id'] ?? '').toString();
    if (!RegExp(r'^tt\\d+$').hasMatch(id)) return;
    final chosen = selectedEpisodes.where((i) => i >= 0 && i < episodes.length)
        .map((i) => episodes[i]).whereType<Map>().toList();
    setState(() => downloadingSelected = true);
    var added = 0;
    var unavailable = 0;
    try {
      for (final episode in chosen) {
        final season = int.tryParse('${episode['season'] ?? selectedSeason ?? 1}') ?? 1;
        final number = int.tryParse('${episode['episode'] ?? ''}') ?? 0;
        if (number < 1) { unavailable++; continue; }
        final result = await widget.request('/episodeSources?imdb_id=' +
          Uri.encodeQueryComponent(id) + '&season=' + season.toString() + '&episode=' + number.toString());
        final options = List<Map<String,dynamic>>.from(result['torrents'] ?? []);
        if (options.isEmpty) { unavailable++; continue; }
        final source = options.first;
        final magnet = (source['magnet'] ?? source['url'] ?? '').toString();
        if (!magnet.startsWith('magnet:')) { unavailable++; continue; }
        await widget.request('/download', body: {
          'magnet': magnet, 'fileIdx': source['fileIdx'],
          'name': titleForDownload(episode),
        });
        added++;
      }
      if (mounted) {
        setState(() { downloadingSelected = false; selectedEpisodes.clear(); });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          added.toString() + ' episode downloads queued' +
          (unavailable > 0 ? ' • ' + unavailable.toString() + ' unavailable' : '') + '.')));
      }
    } catch (error) {
      if (mounted) {
        setState(() => downloadingSelected = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          'Queued ' + added.toString() + ' episodes; another item failed: ' + error.toString())));
      }
    }
  }

  String titleForDownload(Map episode) {
    final show = (meta?['name'] ?? widget.item['name'] ?? 'Episode').toString();
    final s = episode['season'] ?? selectedSeason ?? 1;
    final e = episode['episode'] ?? '?';
    final name = (episode['name'] ?? 'Episode').toString().replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ');
    return '$show S${s.toString().padLeft(2,'0')}E${e.toString().padLeft(2,'0')} - $name';
  }

  @override
  Widget build(BuildContext context) {
    final m = meta ?? widget.item;
    final title = (m['name'] ?? 'Title').toString();
    final rawImdb = (m['imdbId'] ?? m['imdb_id'] ?? m['imdb'] ?? widget.item['imdbId'] ?? widget.item['imdb_id'] ?? widget.item['id'] ?? '').toString();
    final imdbId = RegExp(r'^tt\\d+ (m['background'] ?? m['poster'] ?? '').toString();
    final logo = (m['logo'] ?? '').toString();
    final genres = (m['genres'] is List ? m['genres'] as List : []).map((e) => '$e').toList();
    final cast = (m['cast'] is List ? m['cast'] as List : []).map((e) => '$e').toList();
    final studios = (m['studios'] is List ? m['studios'] as List : []).map((e) => '$e').toList();
    final staff = (m['staff'] is List ? m['staff'] as List : []);
    final tags = (m['tags'] is List ? m['tags'] as List : []);
    final recommendations = (m['recommendations'] is List ? m['recommendations'] as List : []);
    final seasons = (m['seasons'] is List ? m['seasons'] as List : []);
    final rawEpisodes = (m['episodes'] is List ? m['episodes'] as List : []);
    final seasonNumbers = (seasons.isNotEmpty
      ? seasons.whereType<Map>().map((s)=>int.tryParse('${s['season']}')??0)
      : rawEpisodes.whereType<Map>().map((e)=>int.tryParse('${e['season']}')??1))
      .where((s)=>s>=0).toSet().toList()..sort();
    final currentSeason = selectedSeason ?? (seasonNumbers.isNotEmpty ? seasonNumbers.first : 1);
    final episodes = rawEpisodes.isNotEmpty ? rawEpisodes :
      (tmdbEpisodes[currentSeason] ?? <Map<String,dynamic>>[]);
    final seasonEpisodes = episodes.where((e)=>e is Map && (int.tryParse('${e['season']}')??1)==currentSeason).toList();
    final selectedAreDownloadable = selectedEpisodes.isNotEmpty && imdbId.isNotEmpty;
    return Scaffold(backgroundColor:bg, body: loading
      ? const Center(child:CircularProgressIndicator(color:red))
      : CustomScrollView(slivers: [
        SliverAppBar(pinned:true, expandedHeight:285, backgroundColor:bg, foregroundColor:Colors.white,
          actions:[IconButton(onPressed:toggleSave, icon:Icon(saved?Icons.bookmark:Icons.bookmark_add_outlined))],
          flexibleSpace:FlexibleSpaceBar(background:Stack(fit:StackFit.expand, children:[
            if(image.isNotEmpty) Image.network(image, fit:BoxFit.cover, errorBuilder:(_,__,___)=>Container(color:panel))
            else Container(color:panel),
            const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,
              colors:[Color(0x22000000),bg], stops:[.2,1]))),
            Align(alignment:Alignment.bottomLeft, child:Padding(padding:const EdgeInsets.fromLTRB(18,0,18,22),
              child:logo.isNotEmpty
                ? Image.network(logo,width:210,height:76,alignment:Alignment.centerLeft,fit:BoxFit.contain,
                    errorBuilder:(_,__,___)=>Text(title,maxLines:3,overflow:TextOverflow.ellipsis,
                      style:const TextStyle(color:Colors.white,fontSize:27,fontWeight:FontWeight.w900)))
                : Text(title, maxLines:3, overflow:TextOverflow.ellipsis,
                    style:const TextStyle(color:Colors.white,fontSize:27,fontWeight:FontWeight.w900)))),
          ]))),
        SliverToBoxAdapter(child:Padding(padding:const EdgeInsets.fromLTRB(18,8,18,30), child:Column(crossAxisAlignment:CrossAxisAlignment.start, children:[
          Wrap(spacing:8, runSpacing:8, children:[
            _pill((m['year'] ?? m['releaseInfo'] ?? '').toString()),
            _pill((m['type'] ?? m['format'] ?? 'TITLE').toString().toUpperCase()),
            if(m['imdbRating']!=null) _pill('★ ${m['imdbRating']}'),
            if(m['runtime']!=null) _pill('${m['runtime']}'),
            if(m['country']!=null) _pill('${m['country']}'),
          ]),
          const SizedBox(height:16),
          Text((m['description'] ?? 'No synopsis is available for this title.').toString().replaceAll(RegExp(r'<[^>]*>'), ''),
            style:const TextStyle(color:Colors.white70,height:1.55,fontSize:14)),
          if(message!=null) Padding(padding:const EdgeInsets.only(top:8), child:Text(message!,style:const TextStyle(color:muted))),
          if (seasonNumbers.isEmpty || '${m['type'] ?? ''}' != 'series') ...[
            const SizedBox(height:18),
            TitleMediaActions(title: title, imdbId: imdbId, request: widget.request, onPlay: widget.onPlay),
            if (imdbId.isEmpty) const Padding(padding:EdgeInsets.only(top:6),child:Text('Media source lookup needs an IMDb identifier for this title.',style:TextStyle(color:muted,fontSize:10))),
          ],
          if(genres.isNotEmpty) ...[
            const SizedBox(height:20), const Text('GENRES',style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            const SizedBox(height:8), Wrap(spacing:7,runSpacing:7,children:genres.map(_pill).toList()),
          ],
          if(cast.isNotEmpty) ...[
            const SizedBox(height:22), const Text('CAST',style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            const SizedBox(height:8), Text(cast.take(10).join('  •  '),style:const TextStyle(color:Colors.white70,height:1.5)),
          ],
          if(m['director']!=null) ...[
            const SizedBox(height:16), Text('Director  ${m['director']}',style:const TextStyle(color:Colors.white70)),
          ],
          if(studios.isNotEmpty) ...[
            const SizedBox(height:18), const Text('STUDIOS',style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            const SizedBox(height:8), Wrap(spacing:7,children:studios.map((s)=>_pill(s)).toList()),
          ],
          if(staff.isNotEmpty) ...[
            const SizedBox(height:18), const Text('CREW',style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            const SizedBox(height:8),
            for(final person in staff.take(8)) if(person is Map) Padding(
              padding:const EdgeInsets.only(bottom:6),
              child:Text('${person['name'] ?? 'Crew'}  •  ${person['role'] ?? ''}',style:const TextStyle(color:Colors.white70)),
            ),
          ],
          if(tags.isNotEmpty) ...[
            const SizedBox(height:18), const Text('TAGS',style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            const SizedBox(height:8), Wrap(spacing:7,runSpacing:7,children:tags.take(12).whereType<Map>().map((t)=>_pill('${t['name']}')).toList()),
          ],
          if(m['trailer'] is Map) ...[
            const SizedBox(height:14), _pill('Trailer available: ${(m['trailer'] as Map)['site'] ?? 'Video'}'),
          ],
          if(seasonNumbers.isNotEmpty || rawEpisodes.isNotEmpty) ...[
            const SizedBox(height:24), const Text('EPISODES & SEASONS',style:TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.w900)),
            const SizedBox(height:9),
            if(seasonNumbers.length>1) Align(alignment:Alignment.centerLeft,child:DropdownButton<int>(
              value:currentSeason,dropdownColor:panel,style:const TextStyle(color:Colors.white),
              items:seasonNumbers.map((s)=>DropdownMenuItem(value:s,child:Text('Season $s'))).toList(),
              onChanged:(v) {
                if (v == null) return;
                setState(() { selectedSeason=v; selectedEpisodes.clear(); });
                if (m['source'] == 'TMDB') _loadTmdbSeason(v);
              },
            )),
            if (seasons.isNotEmpty) ...[
              Builder(builder: (_) {
                Map? season;
                for (final item in seasons.whereType<Map>()) {
                  if (int.tryParse('${item['season']}') == currentSeason) { season = item; break; }
                }
                return season == null ? const SizedBox.shrink() : Padding(
                  padding: const EdgeInsets.only(bottom:8),
                  child: Text('${season['name'] ?? 'Season $currentSeason'} • ${season['episodeCount'] ?? seasonEpisodes.length} episodes',
                    style: const TextStyle(color:muted,fontSize:11)),
                );
              }),
            ],
            if (loadingEpisodes && seasonEpisodes.isEmpty)
              const Padding(padding:EdgeInsets.all(20),child:Center(child:CircularProgressIndicator(color:red))),
            if (!loadingEpisodes && seasonEpisodes.isEmpty)
              const Padding(padding:EdgeInsets.symmetric(vertical:12),child:Text('Episode details are not available from this metadata source.',style:TextStyle(color:muted))),
            if (seasonEpisodes.isNotEmpty) Row(children:[
              TextButton(onPressed:()=>setState(() {
                if(selectedEpisodes.length==seasonEpisodes.length) selectedEpisodes.clear();
                else { selectedEpisodes.clear(); selectedEpisodes.addAll(List.generate(seasonEpisodes.length,(i)=>i)); }
              }), child:Text(selectedEpisodes.length==seasonEpisodes.length?'Clear selection':'Select all')),
              const Spacer(),
              FilledButton.icon(
                onPressed:selectedAreDownloadable && !downloadingSelected ? ()=>_downloadSelected(seasonEpisodes) : null,
                icon:downloadingSelected ? const SizedBox(width:15,height:15,child:CircularProgressIndicator(strokeWidth:2)) : const Icon(Icons.download),
                label:Text('Download ${selectedEpisodes.length}'),
                style:FilledButton.styleFrom(backgroundColor:red),
              ),
            ]),
            for(var i=0;i<seasonEpisodes.take(60).length;i++)
              Builder(builder: (_) {
                final e=seasonEpisodes[i] as Map;
                final selected=selectedEpisodes.contains(i);
                return ListTile(
                  onTap:()=>setState(()=>selected?selectedEpisodes.remove(i):selectedEpisodes.add(i)),
                  contentPadding:EdgeInsets.zero,
                  leading:ClipRRect(borderRadius:BorderRadius.circular(7),child:SizedBox(width:92,height:58,
                    child:(e['thumbnail']??'').toString().isNotEmpty
                      ? Image.network('${e['thumbnail']}',fit:BoxFit.cover,errorBuilder:(_,__,___)=>Container(color:panel))
                      : Container(color:panel,child:const Icon(Icons.play_circle_outline,color:muted)))),
                  title:Text((e['name']??'Episode ${e['episode']}').toString(),maxLines:1,overflow:TextOverflow.ellipsis,
                    style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
                  subtitle:Text('S${e['season']??currentSeason} • E${e['episode']??'—'}',style:const TextStyle(color:muted,fontSize:11)),
                  trailing:Row(mainAxisSize:MainAxisSize.min,children:[
                    IconButton(tooltip:'Watch or download episode',onPressed:() {
                      final epNo = int.tryParse('${e['episode'] ?? ''}') ?? 0;
                      if (epNo < 1 || imdbId.isEmpty) return;
                      showModalBottomSheet<void>(context:context,backgroundColor:const Color(0xFF11151D),
                        builder:(ctx)=>SafeArea(child:Padding(padding:const EdgeInsets.all(18),child:TitleMediaActions(
                          title:title+' S'+currentSeason.toString().padLeft(2,'0')+'E'+epNo.toString().padLeft(2,'0'),
                          imdbId:imdbId,season:currentSeason,episode:epNo,request:widget.request,onPlay:widget.onPlay,
                        ))));
                    },icon:const Icon(Icons.download_for_offline_outlined,color:Colors.white70,size:20)),
                    Checkbox(value:selected,activeColor:red,onChanged:(v)=>setState(()=>v==true?selectedEpisodes.add(i):selectedEpisodes.remove(i))),
                  ]),
                );
              }),
            if (selectedEpisodes.isNotEmpty && !selectedAreDownloadable)
              const Padding(padding:EdgeInsets.only(top:4),child:Text('Bulk download becomes available when an authorised provider supplies direct episode download links.',style:TextStyle(color:muted,fontSize:10))),
          ],
          if(m['episodes'] is num) ...[
            const SizedBox(height:15), Text('${m['episodes']} episodes • ${m['status'] ?? 'Anime'}',style:const TextStyle(color:muted)),
          ],
          if(recommendations.isNotEmpty) ...[
            const SizedBox(height:24), const Text('YOU MAY ALSO LIKE',style:TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.w900)),
            const SizedBox(height:12), SizedBox(height:190, child:ListView.separated(
              scrollDirection:Axis.horizontal, itemCount:recommendations.length,
              separatorBuilder:(_,__)=>const SizedBox(width:10),
              itemBuilder:(_,i) {
                final rec=Map<String,dynamic>.from(recommendations[i] as Map);
                return SizedBox(width:112, child:GestureDetector(
                  onTap:()=>widget.onOpen?.call(rec),
                  child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                    Expanded(child:ClipRRect(borderRadius:BorderRadius.circular(9),child:Image.network(
                      '${rec['poster'] ?? ''}',width:112,fit:BoxFit.cover,
                      errorBuilder:(_,__,___)=>Container(color:panel,child:const Icon(Icons.movie,color:muted))))),
                    const SizedBox(height:5),Text('${rec['name']}',maxLines:2,overflow:TextOverflow.ellipsis,
                      style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700)),
                  ]),
                ));
              },
            )),
          ],
          const SizedBox(height:24),
          SizedBox(width:double.infinity, child: OutlinedButton.icon(
            onPressed:toggleSave, icon:Icon(saved?Icons.bookmark:Icons.bookmark_add_outlined),
            label:Text(saved?'Saved to My List':'Add to My List'),
          )),
        ]))),
      ]));
  }
}

Widget _pill(String value) => Container(padding:const EdgeInsets.symmetric(horizontal:10,vertical:7),
  decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(30)),
  child:Text(value,style:const TextStyle(color:Colors.white70,fontSize:11,fontWeight:FontWeight.w600)));


class NightFlixSettings extends StatefulWidget {
  final Future<Map<String,dynamic>> Function(String,{Map<String,dynamic>? body}) request;
  const NightFlixSettings({super.key,required this.request});
  @override
  State<NightFlixSettings> createState()=>_NightFlixSettingsState();
}

class _NightFlixSettingsState extends State<NightFlixSettings> {
  bool loading=true,saving=false,wifiOnly=false,onMetered=false,tmdbConfigured=false;
  String apiStatus='Checking';
  int maxConcurrent=3,speedLimit=0;
  String downloadDir='Download/NightFlix',cacheDir='';
  String? error;
  @override
  void initState(){super.initState();load();}
  Future<void> load() async {
    try{
      final values=await Future.wait([widget.request('/settings'),widget.request('/health')]);
      final s=values[0],health=values[1];
      if(!mounted)return;
      setState((){
        maxConcurrent=(s['maxConcurrent'] as num?)?.toInt()??3;
        speedLimit=(s['speedLimitKBps'] as num?)?.toInt()??0;
        wifiOnly=s['wifiOnly']==true;onMetered=s['onMetered']==true;
        downloadDir=(s['downloadDir']??'Download/NightFlix').toString();
        cacheDir=(s['streamCacheDir']??'').toString();tmdbConfigured=health['tmdbConfigured']==true;apiStatus=health['status']=='ok'?'Connected':'Unavailable';loading=false;error=null;
      });
    }catch(_){if(mounted)setState(() { loading=false; apiStatus='Unavailable'; error='Settings could not be loaded.'; });}
  }
  Future<void> save() async {
    setState(()=>saving=true);
    try{
      final s=await widget.request('/settings',body:{
        'maxConcurrent':maxConcurrent,'speedLimitKBps':speedLimit,'wifiOnly':wifiOnly,
      });
      if(!mounted)return;
      setState((){
        saving=false;maxConcurrent=(s['maxConcurrent'] as num?)?.toInt()??maxConcurrent;
        speedLimit=(s['speedLimitKBps'] as num?)?.toInt()??speedLimit;
        wifiOnly=s['wifiOnly']==true;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Settings saved on this device.')));
    }catch(_){if(mounted)setState(()=>saving=false);}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    backgroundColor:bg,
    appBar:AppBar(backgroundColor:bg,foregroundColor:Colors.white,title:const Text('Settings',style:TextStyle(fontWeight:FontWeight.w800))),
    body:loading?const Center(child:CircularProgressIndicator(color:red))
      :ListView(padding:const EdgeInsets.all(16),children:[
        Container(padding:const EdgeInsets.all(17),decoration:BoxDecoration(
          borderRadius:BorderRadius.circular(17),gradient:const LinearGradient(
            colors:[Color(0xFF40121A),Color(0xFF171B24)])),
          child:const Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('MAKE NIGHTFLIX YOURS',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            SizedBox(height:6),Text('Tune your offline library and network behaviour.',style:TextStyle(color:Colors.white70,fontSize:12)),
          ])),
        const SizedBox(height:18),
        _settingsCard('LOCAL SERVICES',[
          Row(children:[
            Icon(Icons.circle,size:9,color:apiStatus=='Connected'?Colors.greenAccent:const Color(0xFFFF777D)),
            const SizedBox(width:8),Expanded(child:Text('Android API • $apiStatus',style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700))),
            Text('Android',style:const TextStyle(color:muted,fontSize:10)),
          ]),
          const SizedBox(height:9),
          const Text('Catalogue: TMDB + Cinemeta • Anime discovery: AniList • Playback: libmpv/FFmpeg.',
            style:TextStyle(color:muted,fontSize:11,height:1.4)),
          const SizedBox(height:6),
          Text(tmdbConfigured
            ? 'TMDB API • Connected. Weekly movie and series trends and expanded metadata are enabled.'
            : 'TMDB API • Not configured. Add the TMDB_API_KEY Actions secret to enable live charts; Cinemeta remains the fallback.',
            style:const TextStyle(color:muted,fontSize:10,height:1.4)),
        ]),
        const SizedBox(height:13),
        _settingsCard('DOWNLOAD BEHAVIOUR',[
          Row(children:[
            const Expanded(child:Text('Simultaneous tasks',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700))),
            Text('$maxConcurrent',style:const TextStyle(color:Color(0xFFFF777D),fontWeight:FontWeight.w900)),
          ]),
          Slider(value:maxConcurrent.toDouble(),min:1,max:10,divisions:9,
            activeColor:red,onChanged:(v)=>setState(()=>maxConcurrent=v.round())),
          Row(children:[
            const Expanded(child:Text('Speed limit',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700))),
            Text(speedLimit==0?'Unlimited':'$speedLimit KB/s',style:const TextStyle(color:Color(0xFFFF777D),fontWeight:FontWeight.w800)),
          ]),
          Slider(value:speedLimit.clamp(0,10000).toDouble(),min:0,max:10000,divisions:40,
            activeColor:red,onChanged:(v)=>setState(()=>speedLimit=v.round())),
          SwitchListTile(contentPadding:EdgeInsets.zero,value:wifiOnly,activeThumbColor:red,
            title:const Text('Wi-Fi only',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
            subtitle:Text(onMetered?'Current network is metered.':'Pause network downloads on mobile data.',
              style:const TextStyle(color:muted,fontSize:11)),
            onChanged:(v)=>setState(()=>wifiOnly=v)),
        ]),
        const SizedBox(height:13),
        _settingsCard('STORAGE',[
          const Text('Download location',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
          const SizedBox(height:5),Text(downloadDir,style:const TextStyle(color:muted,fontSize:11)),
          const SizedBox(height:12),const Text('Temporary streaming cache',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
          const SizedBox(height:5),Text(cacheDir.isEmpty?'Managed by Android':cacheDir,style:const TextStyle(color:muted,fontSize:11)),
          const SizedBox(height:8),const Text('Android manages these locations. Folder selection is not available in this build.',
            style:TextStyle(color:muted,fontSize:10)),
        ]),
        const SizedBox(height:18),
        if(error!=null)Text(error!,style:const TextStyle(color:Color(0xFFFF777D))),
        SizedBox(height:50,child:FilledButton(
          onPressed:saving?null:save,style:FilledButton.styleFrom(backgroundColor:red),
          child:saving?const SizedBox(width:19,height:19,child:CircularProgressIndicator(strokeWidth:2,color:Colors.white))
            :const Text('Save settings',style:TextStyle(fontWeight:FontWeight.w800)),
        )),
        const SizedBox(height:10),
        Center(child:Text('NIGHTFLIX • ANDROID',style:TextStyle(color:Colors.white.withValues(alpha:.25),fontSize:9,letterSpacing:2))),
      ]),
  );
  Widget _settingsCard(String title,List<Widget> children)=>Container(
    padding:const EdgeInsets.all(15),decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(15)),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(title,style:const TextStyle(color:muted,fontSize:10,fontWeight:FontWeight.w900,letterSpacing:1.4)),
      const SizedBox(height:14),...children,
    ]),
  );
}
).hasMatch(rawImdb) ? rawImdb : '';
    final image = (m['background'] ?? m['poster'] ?? '').toString();
    final logo = (m['logo'] ?? '').toString();
    final genres = (m['genres'] is List ? m['genres'] as List : []).map((e) => '$e').toList();
    final cast = (m['cast'] is List ? m['cast'] as List : []).map((e) => '$e').toList();
    final studios = (m['studios'] is List ? m['studios'] as List : []).map((e) => '$e').toList();
    final staff = (m['staff'] is List ? m['staff'] as List : []);
    final tags = (m['tags'] is List ? m['tags'] as List : []);
    final recommendations = (m['recommendations'] is List ? m['recommendations'] as List : []);
    final seasons = (m['seasons'] is List ? m['seasons'] as List : []);
    final rawEpisodes = (m['episodes'] is List ? m['episodes'] as List : []);
    final seasonNumbers = (seasons.isNotEmpty
      ? seasons.whereType<Map>().map((s)=>int.tryParse('${s['season']}')??0)
      : rawEpisodes.whereType<Map>().map((e)=>int.tryParse('${e['season']}')??1))
      .where((s)=>s>=0).toSet().toList()..sort();
    final currentSeason = selectedSeason ?? (seasonNumbers.isNotEmpty ? seasonNumbers.first : 1);
    final episodes = rawEpisodes.isNotEmpty ? rawEpisodes :
      (tmdbEpisodes[currentSeason] ?? <Map<String,dynamic>>[]);
    final seasonEpisodes = episodes.where((e)=>e is Map && (int.tryParse('${e['season']}')??1)==currentSeason).toList();
    final selectedAreDownloadable = selectedEpisodes.isNotEmpty &&
      selectedEpisodes.every((i) => i >= 0 && i < seasonEpisodes.length && (() {
        final ep = seasonEpisodes[i] as Map;
        final u = Uri.tryParse('${ep['downloadUrl'] ?? ep['url'] ?? ''}');
        return u != null && {'http','https'}.contains(u.scheme) && u.host.isNotEmpty;
      })());
    return Scaffold(backgroundColor:bg, body: loading
      ? const Center(child:CircularProgressIndicator(color:red))
      : CustomScrollView(slivers: [
        SliverAppBar(pinned:true, expandedHeight:285, backgroundColor:bg, foregroundColor:Colors.white,
          actions:[IconButton(onPressed:toggleSave, icon:Icon(saved?Icons.bookmark:Icons.bookmark_add_outlined))],
          flexibleSpace:FlexibleSpaceBar(background:Stack(fit:StackFit.expand, children:[
            if(image.isNotEmpty) Image.network(image, fit:BoxFit.cover, errorBuilder:(_,__,___)=>Container(color:panel))
            else Container(color:panel),
            const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,
              colors:[Color(0x22000000),bg], stops:[.2,1]))),
            Align(alignment:Alignment.bottomLeft, child:Padding(padding:const EdgeInsets.fromLTRB(18,0,18,22),
              child:logo.isNotEmpty
                ? Image.network(logo,width:210,height:76,alignment:Alignment.centerLeft,fit:BoxFit.contain,
                    errorBuilder:(_,__,___)=>Text(title,maxLines:3,overflow:TextOverflow.ellipsis,
                      style:const TextStyle(color:Colors.white,fontSize:27,fontWeight:FontWeight.w900)))
                : Text(title, maxLines:3, overflow:TextOverflow.ellipsis,
                    style:const TextStyle(color:Colors.white,fontSize:27,fontWeight:FontWeight.w900)))),
          ]))),
        SliverToBoxAdapter(child:Padding(padding:const EdgeInsets.fromLTRB(18,8,18,30), child:Column(crossAxisAlignment:CrossAxisAlignment.start, children:[
          Wrap(spacing:8, runSpacing:8, children:[
            _pill((m['year'] ?? m['releaseInfo'] ?? '').toString()),
            _pill((m['type'] ?? m['format'] ?? 'TITLE').toString().toUpperCase()),
            if(m['imdbRating']!=null) _pill('★ ${m['imdbRating']}'),
            if(m['runtime']!=null) _pill('${m['runtime']}'),
            if(m['country']!=null) _pill('${m['country']}'),
          ]),
          const SizedBox(height:16),
          Text((m['description'] ?? 'No synopsis is available for this title.').toString().replaceAll(RegExp(r'<[^>]*>'), ''),
            style:const TextStyle(color:Colors.white70,height:1.55,fontSize:14)),
          if(message!=null) Padding(padding:const EdgeInsets.only(top:8), child:Text(message!,style:const TextStyle(color:muted))),
          if(genres.isNotEmpty) ...[
            const SizedBox(height:20), const Text('GENRES',style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            const SizedBox(height:8), Wrap(spacing:7,runSpacing:7,children:genres.map(_pill).toList()),
          ],
          if(cast.isNotEmpty) ...[
            const SizedBox(height:22), const Text('CAST',style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            const SizedBox(height:8), Text(cast.take(10).join('  •  '),style:const TextStyle(color:Colors.white70,height:1.5)),
          ],
          if(m['director']!=null) ...[
            const SizedBox(height:16), Text('Director  ${m['director']}',style:const TextStyle(color:Colors.white70)),
          ],
          if(studios.isNotEmpty) ...[
            const SizedBox(height:18), const Text('STUDIOS',style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            const SizedBox(height:8), Wrap(spacing:7,children:studios.map((s)=>_pill(s)).toList()),
          ],
          if(staff.isNotEmpty) ...[
            const SizedBox(height:18), const Text('CREW',style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            const SizedBox(height:8),
            for(final person in staff.take(8)) if(person is Map) Padding(
              padding:const EdgeInsets.only(bottom:6),
              child:Text('${person['name'] ?? 'Crew'}  •  ${person['role'] ?? ''}',style:const TextStyle(color:Colors.white70)),
            ),
          ],
          if(tags.isNotEmpty) ...[
            const SizedBox(height:18), const Text('TAGS',style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            const SizedBox(height:8), Wrap(spacing:7,runSpacing:7,children:tags.take(12).whereType<Map>().map((t)=>_pill('${t['name']}')).toList()),
          ],
          if(m['trailer'] is Map) ...[
            const SizedBox(height:14), _pill('Trailer available: ${(m['trailer'] as Map)['site'] ?? 'Video'}'),
          ],
          if(seasonNumbers.isNotEmpty || rawEpisodes.isNotEmpty) ...[
            const SizedBox(height:24), const Text('EPISODES & SEASONS',style:TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.w900)),
            const SizedBox(height:9),
            if(seasonNumbers.length>1) Align(alignment:Alignment.centerLeft,child:DropdownButton<int>(
              value:currentSeason,dropdownColor:panel,style:const TextStyle(color:Colors.white),
              items:seasonNumbers.map((s)=>DropdownMenuItem(value:s,child:Text('Season $s'))).toList(),
              onChanged:(v) {
                if (v == null) return;
                setState(() { selectedSeason=v; selectedEpisodes.clear(); });
                if (m['source'] == 'TMDB') _loadTmdbSeason(v);
              },
            )),
            if (seasons.isNotEmpty) ...[
              Builder(builder: (_) {
                Map? season;
                for (final item in seasons.whereType<Map>()) {
                  if (int.tryParse('${item['season']}') == currentSeason) { season = item; break; }
                }
                return season == null ? const SizedBox.shrink() : Padding(
                  padding: const EdgeInsets.only(bottom:8),
                  child: Text('${season['name'] ?? 'Season $currentSeason'} • ${season['episodeCount'] ?? seasonEpisodes.length} episodes',
                    style: const TextStyle(color:muted,fontSize:11)),
                );
              }),
            ],
            if (loadingEpisodes && seasonEpisodes.isEmpty)
              const Padding(padding:EdgeInsets.all(20),child:Center(child:CircularProgressIndicator(color:red))),
            if (!loadingEpisodes && seasonEpisodes.isEmpty)
              const Padding(padding:EdgeInsets.symmetric(vertical:12),child:Text('Episode details are not available from this metadata source.',style:TextStyle(color:muted))),
            if (seasonEpisodes.isNotEmpty) Row(children:[
              TextButton(onPressed:()=>setState(() {
                if(selectedEpisodes.length==seasonEpisodes.length) selectedEpisodes.clear();
                else { selectedEpisodes.clear(); selectedEpisodes.addAll(List.generate(seasonEpisodes.length,(i)=>i)); }
              }), child:Text(selectedEpisodes.length==seasonEpisodes.length?'Clear selection':'Select all')),
              const Spacer(),
              FilledButton.icon(
                onPressed:selectedAreDownloadable && !downloadingSelected ? ()=>_downloadSelected(seasonEpisodes) : null,
                icon:downloadingSelected ? const SizedBox(width:15,height:15,child:CircularProgressIndicator(strokeWidth:2)) : const Icon(Icons.download),
                label:Text('Download ${selectedEpisodes.length}'),
                style:FilledButton.styleFrom(backgroundColor:red),
              ),
            ]),
            for(var i=0;i<seasonEpisodes.take(60).length;i++)
              Builder(builder: (_) {
                final e=seasonEpisodes[i] as Map;
                final selected=selectedEpisodes.contains(i);
                return ListTile(
                  onTap:()=>setState(()=>selected?selectedEpisodes.remove(i):selectedEpisodes.add(i)),
                  contentPadding:EdgeInsets.zero,
                  leading:ClipRRect(borderRadius:BorderRadius.circular(7),child:SizedBox(width:92,height:58,
                    child:(e['thumbnail']??'').toString().isNotEmpty
                      ? Image.network('${e['thumbnail']}',fit:BoxFit.cover,errorBuilder:(_,__,___)=>Container(color:panel))
                      : Container(color:panel,child:const Icon(Icons.play_circle_outline,color:muted)))),
                  title:Text((e['name']??'Episode ${e['episode']}').toString(),maxLines:1,overflow:TextOverflow.ellipsis,
                    style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
                  subtitle:Text('S${e['season']??currentSeason} • E${e['episode']??'—'}',style:const TextStyle(color:muted,fontSize:11)),
                  trailing:Checkbox(value:selected,activeColor:red,onChanged:(v)=>setState(()=>v==true?selectedEpisodes.add(i):selectedEpisodes.remove(i))),
                );
              }),
            if (selectedEpisodes.isNotEmpty && !selectedAreDownloadable)
              const Padding(padding:EdgeInsets.only(top:4),child:Text('Bulk download becomes available when an authorised provider supplies direct episode download links.',style:TextStyle(color:muted,fontSize:10))),
          ],
          if(m['episodes'] is num) ...[
            const SizedBox(height:15), Text('${m['episodes']} episodes • ${m['status'] ?? 'Anime'}',style:const TextStyle(color:muted)),
          ],
          if(recommendations.isNotEmpty) ...[
            const SizedBox(height:24), const Text('YOU MAY ALSO LIKE',style:TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.w900)),
            const SizedBox(height:12), SizedBox(height:190, child:ListView.separated(
              scrollDirection:Axis.horizontal, itemCount:recommendations.length,
              separatorBuilder:(_,__)=>const SizedBox(width:10),
              itemBuilder:(_,i) {
                final rec=Map<String,dynamic>.from(recommendations[i] as Map);
                return SizedBox(width:112, child:GestureDetector(
                  onTap:()=>widget.onOpen?.call(rec),
                  child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                    Expanded(child:ClipRRect(borderRadius:BorderRadius.circular(9),child:Image.network(
                      '${rec['poster'] ?? ''}',width:112,fit:BoxFit.cover,
                      errorBuilder:(_,__,___)=>Container(color:panel,child:const Icon(Icons.movie,color:muted))))),
                    const SizedBox(height:5),Text('${rec['name']}',maxLines:2,overflow:TextOverflow.ellipsis,
                      style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700)),
                  ]),
                ));
              },
            )),
          ],
          const SizedBox(height:24),
          SizedBox(width:double.infinity, child: OutlinedButton.icon(
            onPressed:toggleSave, icon:Icon(saved?Icons.bookmark:Icons.bookmark_add_outlined),
            label:Text(saved?'Saved to My List':'Add to My List'),
          )),
        ]))),
      ]));
  }
}

Widget _pill(String value) => Container(padding:const EdgeInsets.symmetric(horizontal:10,vertical:7),
  decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(30)),
  child:Text(value,style:const TextStyle(color:Colors.white70,fontSize:11,fontWeight:FontWeight.w600)));


class NightFlixSettings extends StatefulWidget {
  final Future<Map<String,dynamic>> Function(String,{Map<String,dynamic>? body}) request;
  const NightFlixSettings({super.key,required this.request});
  @override
  State<NightFlixSettings> createState()=>_NightFlixSettingsState();
}

class _NightFlixSettingsState extends State<NightFlixSettings> {
  bool loading=true,saving=false,wifiOnly=false,onMetered=false,tmdbConfigured=false;
  String apiStatus='Checking';
  int maxConcurrent=3,speedLimit=0;
  String downloadDir='Download/NightFlix',cacheDir='';
  String? error;
  @override
  void initState(){super.initState();load();}
  Future<void> load() async {
    try{
      final values=await Future.wait([widget.request('/settings'),widget.request('/health')]);
      final s=values[0],health=values[1];
      if(!mounted)return;
      setState((){
        maxConcurrent=(s['maxConcurrent'] as num?)?.toInt()??3;
        speedLimit=(s['speedLimitKBps'] as num?)?.toInt()??0;
        wifiOnly=s['wifiOnly']==true;onMetered=s['onMetered']==true;
        downloadDir=(s['downloadDir']??'Download/NightFlix').toString();
        cacheDir=(s['streamCacheDir']??'').toString();tmdbConfigured=health['tmdbConfigured']==true;apiStatus=health['status']=='ok'?'Connected':'Unavailable';loading=false;error=null;
      });
    }catch(_){if(mounted)setState(() { loading=false; apiStatus='Unavailable'; error='Settings could not be loaded.'; });}
  }
  Future<void> save() async {
    setState(()=>saving=true);
    try{
      final s=await widget.request('/settings',body:{
        'maxConcurrent':maxConcurrent,'speedLimitKBps':speedLimit,'wifiOnly':wifiOnly,
      });
      if(!mounted)return;
      setState((){
        saving=false;maxConcurrent=(s['maxConcurrent'] as num?)?.toInt()??maxConcurrent;
        speedLimit=(s['speedLimitKBps'] as num?)?.toInt()??speedLimit;
        wifiOnly=s['wifiOnly']==true;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Settings saved on this device.')));
    }catch(_){if(mounted)setState(()=>saving=false);}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    backgroundColor:bg,
    appBar:AppBar(backgroundColor:bg,foregroundColor:Colors.white,title:const Text('Settings',style:TextStyle(fontWeight:FontWeight.w800))),
    body:loading?const Center(child:CircularProgressIndicator(color:red))
      :ListView(padding:const EdgeInsets.all(16),children:[
        Container(padding:const EdgeInsets.all(17),decoration:BoxDecoration(
          borderRadius:BorderRadius.circular(17),gradient:const LinearGradient(
            colors:[Color(0xFF40121A),Color(0xFF171B24)])),
          child:const Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('MAKE NIGHTFLIX YOURS',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w900,letterSpacing:1.2)),
            SizedBox(height:6),Text('Tune your offline library and network behaviour.',style:TextStyle(color:Colors.white70,fontSize:12)),
          ])),
        const SizedBox(height:18),
        _settingsCard('LOCAL SERVICES',[
          Row(children:[
            Icon(Icons.circle,size:9,color:apiStatus=='Connected'?Colors.greenAccent:const Color(0xFFFF777D)),
            const SizedBox(width:8),Expanded(child:Text('Android API • $apiStatus',style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700))),
            Text('Android',style:const TextStyle(color:muted,fontSize:10)),
          ]),
          const SizedBox(height:9),
          const Text('Catalogue: TMDB + Cinemeta • Anime discovery: AniList • Playback: libmpv/FFmpeg.',
            style:TextStyle(color:muted,fontSize:11,height:1.4)),
          const SizedBox(height:6),
          Text(tmdbConfigured
            ? 'TMDB API • Connected. Weekly movie and series trends and expanded metadata are enabled.'
            : 'TMDB API • Not configured. Add the TMDB_API_KEY Actions secret to enable live charts; Cinemeta remains the fallback.',
            style:const TextStyle(color:muted,fontSize:10,height:1.4)),
        ]),
        const SizedBox(height:13),
        _settingsCard('DOWNLOAD BEHAVIOUR',[
          Row(children:[
            const Expanded(child:Text('Simultaneous tasks',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700))),
            Text('$maxConcurrent',style:const TextStyle(color:Color(0xFFFF777D),fontWeight:FontWeight.w900)),
          ]),
          Slider(value:maxConcurrent.toDouble(),min:1,max:10,divisions:9,
            activeColor:red,onChanged:(v)=>setState(()=>maxConcurrent=v.round())),
          Row(children:[
            const Expanded(child:Text('Speed limit',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700))),
            Text(speedLimit==0?'Unlimited':'$speedLimit KB/s',style:const TextStyle(color:Color(0xFFFF777D),fontWeight:FontWeight.w800)),
          ]),
          Slider(value:speedLimit.clamp(0,10000).toDouble(),min:0,max:10000,divisions:40,
            activeColor:red,onChanged:(v)=>setState(()=>speedLimit=v.round())),
          SwitchListTile(contentPadding:EdgeInsets.zero,value:wifiOnly,activeThumbColor:red,
            title:const Text('Wi-Fi only',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
            subtitle:Text(onMetered?'Current network is metered.':'Pause network downloads on mobile data.',
              style:const TextStyle(color:muted,fontSize:11)),
            onChanged:(v)=>setState(()=>wifiOnly=v)),
        ]),
        const SizedBox(height:13),
        _settingsCard('STORAGE',[
          const Text('Download location',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
          const SizedBox(height:5),Text(downloadDir,style:const TextStyle(color:muted,fontSize:11)),
          const SizedBox(height:12),const Text('Temporary streaming cache',style:TextStyle(color:Colors.white,fontWeight:FontWeight.w700)),
          const SizedBox(height:5),Text(cacheDir.isEmpty?'Managed by Android':cacheDir,style:const TextStyle(color:muted,fontSize:11)),
          const SizedBox(height:8),const Text('Android manages these locations. Folder selection is not available in this build.',
            style:TextStyle(color:muted,fontSize:10)),
        ]),
        const SizedBox(height:18),
        if(error!=null)Text(error!,style:const TextStyle(color:Color(0xFFFF777D))),
        SizedBox(height:50,child:FilledButton(
          onPressed:saving?null:save,style:FilledButton.styleFrom(backgroundColor:red),
          child:saving?const SizedBox(width:19,height:19,child:CircularProgressIndicator(strokeWidth:2,color:Colors.white))
            :const Text('Save settings',style:TextStyle(fontWeight:FontWeight.w800)),
        )),
        const SizedBox(height:10),
        Center(child:Text('NIGHTFLIX • ANDROID',style:TextStyle(color:Colors.white.withValues(alpha:.25),fontSize:9,letterSpacing:2))),
      ]),
  );
  Widget _settingsCard(String title,List<Widget> children)=>Container(
    padding:const EdgeInsets.all(15),decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(15)),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(title,style:const TextStyle(color:muted,fontSize:10,fontWeight:FontWeight.w900,letterSpacing:1.4)),
      const SizedBox(height:14),...children,
    ]),
  );
}
