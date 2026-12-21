import 'dart:async';

import 'package:flutter/material.dart';

import '../backend/api.dart';
import '../theme.dart';
import '../widgets/common.dart';

class HomeScreen extends StatefulWidget {
  final ApiRequest request;
  final bool enabled;
  final List<Map<String, dynamic>> saved;
  final ItemCallback onOpen;
  final ItemCallback onToggleSave;
  final VoidCallback onSearch;
  final VoidCallback onSettings;
  final VoidCallback onOpenList;
  final VoidCallback onOpenAnime;

  const HomeScreen({
    super.key,
    required this.request,
    required this.enabled,
    required this.saved,
    required this.onOpen,
    required this.onToggleSave,
    required this.onSearch,
    required this.onSettings,
    required this.onOpenList,
    required this.onOpenAnime,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const categories = ['All', 'Movies', 'Series', 'Anime'];
  static const allKinds = ['movie', 'series', 'anime'];

  final ScrollController _scroll = ScrollController();
  String _category = 'All';
  bool _loading = true;
  bool _loadingMore = false;
  final Map<String, List<Map<String, dynamic>>> _rows = {'movie': [], 'series': [], 'anime': []};
  final Map<String, List<Map<String, dynamic>>> _discover = {'movie': [], 'series': [], 'anime': []};
  final Map<String, int> _cursor = {'movie': 0, 'series': 0, 'anime': 1};
  final Map<String, bool> _more = {'movie': true, 'series': true, 'anime': true};
  final Set<String> _seen = {};

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    if (widget.enabled) {
      Future.microtask(_loadInitial);
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.hasClients && _scroll.position.extentAfter < 700) _loadMore();
  }

  List<String> get _visibleKinds {
    switch (_category) {
      case 'Movies':
        return const ['movie'];
      case 'Series':
        return const ['series'];
      case 'Anime':
        return const ['anime'];
      default:
        return allKinds;
    }
  }

  Future<List<Map<String, dynamic>>> _page(String kind) async {
    final List<Map<String, dynamic>> raw;
    if (kind == 'anime') {
      final result = await fetchAnime(widget.request, page: _cursor['anime']!);
      _cursor['anime'] = _cursor['anime']! + 1;
      _more['anime'] = result.more;
      raw = result.items;
    } else {
      final result = await fetchKind(widget.request, kind, skip: _cursor[kind]!);
      _cursor[kind] = _cursor[kind]! + result.items.length;
      _more[kind] = result.more && result.items.isNotEmpty;
      raw = result.items;
    }
    return raw.where((e) => _seen.add(str(e['id']))).toList();
  }

  Future<void> _loadInitial() async {
    if (mounted) setState(() => _loading = true);
    _seen.clear();
    for (final kind in allKinds) {
      _rows[kind] = [];
      _discover[kind] = [];
      _cursor[kind] = kind == 'anime' ? 1 : 0;
      _more[kind] = true;
    }
    await Future.wait(allKinds.map((kind) async {
      try {
        _rows[kind] = await _page(kind);
      } catch (_) {
        _rows[kind] = [];
      }
    }));
    if (!mounted) return;
    setState(() => _loading = false);
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !widget.enabled) return;
    final kinds = _visibleKinds.where((k) => _more[k] == true && _rows[k]!.isNotEmpty).toList();
    if (kinds.isEmpty) return;
    setState(() => _loadingMore = true);
    await Future.wait(kinds.map((kind) async {
      try {
        _discover[kind]!.addAll(await _page(kind));
      } catch (_) {
        _more[kind] = false;
      }
    }));
    if (mounted) setState(() => _loadingMore = false);
  }

  bool get _hasMore => _visibleKinds.any((k) => _more[k] == true && _rows[k]!.isNotEmpty);

  bool get _isEmpty => !_loading && _rows.values.every((list) => list.isEmpty);

  List<Map<String, dynamic>> get _discoverMerged {
    final lists = _visibleKinds.map((k) => _discover[k]!).toList();
    final out = <Map<String, dynamic>>[];
    var index = 0;
    var added = true;
    while (added) {
      added = false;
      for (final list in lists) {
        if (index < list.length) {
          out.add(list[index]);
          added = true;
        }
      }
      index++;
    }
    return out;
  }

  List<Map<String, dynamic>> get _heroItems {
    final lists = _visibleKinds.map((k) => _rows[k]!).toList();
    final mixed = <Map<String, dynamic>>[];
    for (var i = 0; i < 6; i++) {
      for (final list in lists) {
        if (i < list.length) mixed.add(list[i]);
      }
    }
    final withArt = mixed.where((e) => str(e['background']).isNotEmpty).toList();
    return (withArt.length >= 3 ? withArt : mixed).take(6).toList();
  }

  bool _isSaved(Map<String, dynamic> item) => widget.saved.any((e) => str(e['id']) == str(item['id']));

  void _selectCategory(String value) {
    if (value == _category) return;
    setState(() => _category = value);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _loadMore();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final size = MediaQuery.sizeOf(context);
    final heroHeight = (size.height * .64).clamp(380.0, 560.0).toDouble();
    final hero = _heroItems;
    final merged = _discoverMerged;
    final single = _category != 'All';

    return Stack(children: [
      RefreshIndicator(
        color: red,
        backgroundColor: panel,
        edgeOffset: top + 60,
        onRefresh: _loadInitial,
        child: CustomScrollView(
          controller: _scroll,
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          slivers: [
            SliverToBoxAdapter(
              child: _loading
                  ? ShimmerBox(height: heroHeight, radius: 0)
                  : hero.isEmpty
                      ? SizedBox(height: top + 70)
                      : _Hero(
                          key: ValueKey('hero-$_category'),
                          items: hero,
                          height: heroHeight,
                          onOpen: widget.onOpen,
                          onToggleSave: widget.onToggleSave,
                          isSaved: _isSaved,
                        ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 4),
                child: ChipStrip(values: categories, selected: _category, onSelected: _selectCategory),
              ),
            ),
            if (_isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.movie_filter_outlined,
                  title: 'Nothing to watch yet',
                  message: 'We could not load the catalogue. Check your connection and pull down or tap retry.',
                  actionLabel: 'Retry',
                  onAction: widget.enabled ? _loadInitial : null,
                ),
              )
            else ...[
              if (!single || _category == 'Movies')
                SliverToBoxAdapter(
                  child: PosterRow(
                    title: 'Trending movies',
                    items: _rows['movie']!,
                    loading: _loading,
                    ranked: true,
                    onOpen: widget.onOpen,
                  ),
                ),
              if (!single || _category == 'Series')
                SliverToBoxAdapter(
                  child: PosterRow(
                    title: 'Trending series',
                    items: _rows['series']!,
                    loading: _loading,
                    ranked: true,
                    onOpen: widget.onOpen,
                  ),
                ),
              if (widget.saved.isNotEmpty && !single)
                SliverToBoxAdapter(
                  child: PosterRow(
                    title: 'My List',
                    items: widget.saved,
                    onOpen: widget.onOpen,
                    actionLabel: 'See all',
                    onAction: widget.onOpenList,
                  ),
                ),
              if (!single || _category == 'Anime')
                SliverToBoxAdapter(
                  child: PosterRow(
                    title: 'Popular anime',
                    items: _rows['anime']!,
                    loading: _loading,
                    ranked: single,
                    onOpen: widget.onOpen,
                    actionLabel: single ? null : 'Browse',
                    onAction: single ? null : widget.onOpenAnime,
                  ),
                ),
              if (merged.isNotEmpty && single) ...[
                const SliverToBoxAdapter(child: SectionHeader('More to explore')),
                posterGridSliver(context, merged, widget.onOpen),
              ],
              if (merged.isNotEmpty && !single)
                for (final group in const [
                  ('movie', 'More movies'),
                  ('series', 'More series'),
                  ('anime', 'More anime'),
                ])
                  if (_discover[group.$1]!.isNotEmpty) ...[
                    SliverToBoxAdapter(child: SectionHeader(group.$2)),
                    posterGridSliver(context, _discover[group.$1]!, widget.onOpen),
                  ],
              if (_loadingMore)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 26),
                    child: Center(child: CircularProgressIndicator(strokeWidth: 3)),
                  ),
                ),
              if (!_loading && !_loadingMore && !_hasMore && merged.isNotEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 26),
                    child: Center(child: Text("You're all caught up.", style: TextStyle(color: muted))),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 16)),
            ],
          ],
        ),
      ),
      Positioned(top: 0, left: 0, right: 0, child: _topBar(top)),
    ]);
  }

  Widget _topBar(double top) => AnimatedBuilder(
        animation: _scroll,
        builder: (context, _) {
          final offset = _scroll.hasClients ? _scroll.offset : 0.0;
          final t = (offset / 220).clamp(0.0, 1.0).toDouble();
          return SizedBox(
            height: top + 60,
            child: Stack(children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: bg.withValues(alpha: .96 * t),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black.withValues(alpha: .72 * (1 - t)), Colors.transparent],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.only(top: top, left: 16, right: 4),
                child: Row(children: [
                  const BrandMark(size: 38),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('NIGHTFLIX',
                        style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: 1.7)),
                  ),
                  IconButton(
                    tooltip: 'Search',
                    onPressed: widget.onSearch,
                    icon: const Icon(Icons.search_rounded, color: Colors.white, size: 26),
                  ),
                  IconButton(
                    tooltip: 'Settings',
                    onPressed: widget.onSettings,
                    icon: const Icon(Icons.tune_rounded, color: Colors.white, size: 24),
                  ),
                ]),
              ),
            ]),
          );
        },
      );
}

class _Hero extends StatefulWidget {
  final List<Map<String, dynamic>> items;
  final double height;
  final ItemCallback onOpen;
  final ItemCallback onToggleSave;
  final bool Function(Map<String, dynamic>) isSaved;

  const _Hero({
    super.key,
    required this.items,
    required this.height,
    required this.onOpen,
    required this.onToggleSave,
    required this.isSaved,
  });

  @override
  State<_Hero> createState() => _HeroState();
}

class _HeroState extends State<_Hero> {
  final PageController _page = PageController();
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted || widget.items.length < 2 || !_page.hasClients) return;
      _page.animateToPage(
        (_index + 1) % widget.items.length,
        duration: const Duration(milliseconds: 650),
        curve: Curves.easeInOutCubic,
      );
    });
  }

  @override
  void didUpdateWidget(covariant _Hero oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items.length != widget.items.length && widget.items.isNotEmpty) {
      final nextIndex = _index.clamp(0, widget.items.length - 1);
      if (nextIndex != _index) _index = nextIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _page.hasClients) _page.jumpToPage(_index);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _page.dispose();
    super.dispose();
  }

  Widget _slide(Map<String, dynamic> item) {
    final hasBackdrop = str(item['background']).isNotEmpty;
    final art = hasBackdrop ? str(item['background']) : str(item['poster']);
    final genres = (item['genres'] is List ? item['genres'] as List : const []).map((e) => '$e').take(2).toList();
    final meta = [yearOf(item), typeLabel(item), ...genres].where((e) => e.isNotEmpty).join('  •  ');
    final rating = ratingOf(item);
    final description = str(item['description']).replaceAll(RegExp(r'<[^>]*>'), '').trim();
    final saved = widget.isSaved(item);

    return Stack(fit: StackFit.expand, children: [
      NfImage(art, alignment: hasBackdrop ? Alignment.center : Alignment.topCenter, cacheWidth: 1100),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x99000000), Color(0x00000000), Color(0x33000000), bg],
            stops: [0, .3, .55, 1],
          ),
        ),
      ),
      Positioned(
        left: 20,
        right: 20,
        bottom: 42,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(color: red, borderRadius: BorderRadius.circular(7)),
              child: const Text('TRENDING',
                  style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
            ),
            if (rating.isNotEmpty) ...[
              const SizedBox(width: 10),
              const Icon(Icons.star_rounded, color: gold, size: 18),
              const SizedBox(width: 3),
              Text(rating, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)),
            ],
          ]),
          const SizedBox(height: 10),
          Text(
            str(item['name']).isEmpty ? 'Discover something new' : str(item['name']),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 32,
              height: 1.05,
              fontWeight: FontWeight.w900,
              shadows: [Shadow(color: Colors.black54, blurRadius: 14)],
            ),
          ),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w600)),
          ],
          if (description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(description, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 14, height: 1.35)),
          ],
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              flex: 5,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                onPressed: () => widget.onOpen(item),
                icon: const Icon(Icons.play_arrow_rounded, size: 26),
                label: const Text('Watch now'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 4,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(backgroundColor: Colors.black.withValues(alpha: .35)),
                onPressed: () => widget.onToggleSave(item),
                icon: Icon(saved ? Icons.check_rounded : Icons.add_rounded),
                label: Text(saved ? 'In My List' : 'My List'),
              ),
            ),
          ]),
        ]),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: widget.height,
        child: Stack(children: [
          PageView.builder(
            controller: _page,
            itemCount: widget.items.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (_, i) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onOpen(widget.items[i]),
              child: _slide(widget.items[i]),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < widget.items.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: i == _index ? 22 : 7,
                  height: 6,
                  decoration: BoxDecoration(
                    color: i == _index ? red : Colors.white30,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
            ]),
          ),
        ]),
      );
}
