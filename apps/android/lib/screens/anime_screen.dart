import 'dart:async';

import 'package:flutter/material.dart';

import '../backend/api.dart';
import '../theme.dart';
import '../widgets/common.dart';

class AnimeScreen extends StatefulWidget {
  final ApiRequest request;
  final bool enabled;
  final ItemCallback onOpen;

  const AnimeScreen({super.key, required this.request, required this.enabled, required this.onOpen});

  @override
  State<AnimeScreen> createState() => _AnimeScreenState();
}


/// Anime-only featured slider. It uses the Anime catalog and never mixes in
/// movie or series content.
class _AnimeHero extends StatefulWidget {
  final List<Map<String, dynamic>> items;
  final ItemCallback onOpen;
  final VoidCallback onSearch;
  final VoidCallback onFilter;

  const _AnimeHero({required this.items, required this.onOpen, required this.onSearch, required this.onFilter});

  @override
  State<_AnimeHero> createState() => _AnimeHeroState();
}

class _AnimeHeroState extends State<_AnimeHero> {
  late final PageController _page = PageController();
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted || !_page.hasClients || widget.items.length < 2) return;
      final next = (_index + 1) % widget.items.length;
      _page.animateToPage(next, duration: const Duration(milliseconds: 550), curve: Curves.easeInOutCubic);
    });
  }

  @override
  void didUpdateWidget(covariant _AnimeHero oldWidget) {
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

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final height = (MediaQuery.sizeOf(context).height * .55).clamp(360.0, 470.0).toDouble();
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            controller: _page,
            itemCount: widget.items.length,
            onPageChanged: (value) => setState(() => _index = value),
            itemBuilder: (context, index) {
              final item = widget.items[index];
              final backdrop = str(item['background']);
              final art = backdrop.isNotEmpty ? backdrop : str(item['poster']);
              final rating = ratingOf(item);
              final description = str(item['description']).replaceAll(RegExp(r'<[^>]*>'), '').trim();
              return Stack(
                fit: StackFit.expand,
                children: [
                  NfImage(art, alignment: backdrop.isNotEmpty ? Alignment.center : Alignment.topCenter, cacheWidth: 1100),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x99000000), Color(0x00000000), Color(0xDD08090D), bg],
                        stops: [0, .28, .72, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom: 44,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(color: const Color(0xFF8B6CFF), borderRadius: BorderRadius.circular(8)),
                            child: const Text('FEATURED ANIME', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1)),
                          ),
                          if (rating.isNotEmpty) ...[
                            const SizedBox(width: 10),
                            const Icon(Icons.star_rounded, color: gold, size: 17),
                            const SizedBox(width: 3),
                            Text(rating, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                          ],
                        ]),
                        const SizedBox(height: 10),
                        Text(
                          str(item['name']).isEmpty ? 'Discover anime' : str(item['name']),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 30, height: 1.05, fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          [yearOf(item), typeLabel(item)].where((v) => v.isNotEmpty).join('  •  '),
                          style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        if (description.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(description, maxLines: 2, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.35)),
                        ],
                        const SizedBox(height: 14),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FilledButton.icon(
                            onPressed: () => widget.onOpen(item),
                            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Explore anime'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
          Positioned(
            top: top + 12,
            left: 20,
            right: 12,
            child: Row(
              children: [
                const Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('ANIME', style: TextStyle(color: Colors.white, fontSize: 27, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
                    Text('Your next obsession starts here', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  ]),
                ),
                IconButton(
                  tooltip: 'Search anime',
                  onPressed: widget.onSearch,
                  icon: const Icon(Icons.search_rounded, color: Colors.white),
                ),
                IconButton(
                  tooltip: 'Filter anime',
                  onPressed: widget.onFilter,
                  icon: const Icon(Icons.tune_rounded, color: Colors.white),
                ),
              ],
            ),
          ),
          Positioned(
            bottom: 17,
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(widget.items.length, (i) => AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                margin: const EdgeInsets.symmetric(horizontal: 4),
                width: i == _index ? 24 : 7,
                height: 7,
                decoration: BoxDecoration(
                  color: i == _index ? const Color(0xFF9B7BFF) : Colors.white38,
                  borderRadius: BorderRadius.circular(8),
                ),
              )),
            ),
          ),
        ],
      ),
    );
  }
}

class _AnimeScreenState extends State<AnimeScreen> {
  static const sections = ['Trending', 'Popular', 'Seasonal', 'Airing', 'Upcoming'];
  static const seasons = ['WINTER', 'SPRING', 'SUMMER', 'FALL'];
  static const genres = [
    'Any', 'Action', 'Adventure', 'Comedy', 'Drama', 'Fantasy', 'Horror', 'Mystery', 'Romance',
    'Sci-Fi', 'Slice of Life', 'Sports', 'Supernatural',
  ];
  static const formats = ['Any', 'TV', 'MOVIE', 'OVA', 'ONA', 'SPECIAL'];

  final ScrollController _scroll = ScrollController();
  final TextEditingController _query = TextEditingController();
  Timer? _debounce;

  List<Map<String, dynamic>> _items = [];
  final Set<String> _seen = {};
  String _section = 'Trending';
  String _season = _currentSeason();
  int _seasonYear = DateTime.now().year;
  String _genre = 'Any';
  String _format = 'Any';
  bool _searching = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _failed = false;
  int _page = 1;
  int _generation = 0;

  static String _currentSeason() {
    final month = DateTime.now().month;
    if (month <= 3) return 'WINTER';
    if (month <= 6) return 'SPRING';
    if (month <= 9) return 'SUMMER';
    return 'FALL';
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    if (widget.enabled) {
      Future.microtask(() => _load(reset: true));
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    _query.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.hasClients && _scroll.position.extentAfter < 600) _load();
  }

  Future<void> _load({bool reset = false}) async {
    if (!widget.enabled) return;
    if (!reset && (_loading || _loadingMore || !_hasMore)) return;
    if (reset) {
      _generation++;
      _page = 1;
      _hasMore = true;
      _items = [];
      _seen.clear();
      _failed = false;
      _loadingMore = false;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      setState(() => _loading = true);
    } else {
      setState(() => _loadingMore = true);
    }
    final generation = _generation;
    try {
      final result = await fetchAnime(
        widget.request,
        page: _page,
        sort: _section == 'Popular'
            ? 'POPULARITY_DESC'
            : _section == 'Upcoming'
                ? 'START_DATE'
                : 'TRENDING_DESC',
        query: _query.text,
        season: _section == 'Seasonal' ? _season : null,
        seasonYear: _section == 'Seasonal' ? _seasonYear : null,
        status: _section == 'Upcoming'
            ? 'NOT_YET_RELEASED'
            : _section == 'Airing'
                ? 'RELEASING'
                : null,
        genre: _genre == 'Any' ? null : _genre,
        format: _format == 'Any' ? null : _format,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = [..._items, ...result.items.where((e) => _seen.add(str(e['id'])))];
        _hasMore = result.more;
        _page++;
        _loading = false;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _failed = _items.isEmpty;
        _hasMore = false;
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  void _toggleSearch() {
    setState(() => _searching = !_searching);
    if (!_searching && _query.text.isNotEmpty) {
      _query.clear();
      _load(reset: true);
    }
  }

  void _onQueryChanged(String _) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 550), () => _load(reset: true));
  }

  Future<void> _openFormatSheet() async {
    var format = _format;
    final applied = await showModalBottomSheet<bool>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Format', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final option in formats)
                  NfChip(
                    label: option == 'Any' ? 'Any format' : option,
                    selected: format == option,
                    onTap: () => setSheet(() => format = option),
                  ),
              ]),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: FilledButton(onPressed: () => Navigator.pop(sheetContext, true), child: const Text('Apply')),
              ),
            ]),
          ),
        ),
      ),
    );
    if (applied == true && mounted && format != _format) {
      setState(() => _format = format);
      _load(reset: true);
    }
  }

  String _cap(String value) => value.isEmpty ? value : value[0] + value.substring(1).toLowerCase();

  @override
  Widget build(BuildContext context) {
    final ranked = _section == 'Trending' && _query.text.trim().isEmpty;
    final showHero = !_searching && _query.text.trim().isEmpty && _section == 'Trending' && !_loading && _items.isNotEmpty;
    return CustomScrollView(
      controller: _scroll,
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (showHero)
          SliverToBoxAdapter(child: _AnimeHero(items: _items.take(6).toList(), onOpen: widget.onOpen, onSearch: _toggleSearch, onFilter: _openFormatSheet))
        else
          SliverToBoxAdapter(
            child: PageHeader(
              title: 'Anime',
              subtitle: 'Seasonal hits, classics and what is next',
              actions: [
              IconButton(
                tooltip: _searching ? 'Close search' : 'Search anime',
                onPressed: _toggleSearch,
                icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded, color: Colors.white, size: 26),
              ),
              IconButton(
                tooltip: 'Format filter',
                onPressed: _openFormatSheet,
                icon: Badge(
                  isLabelVisible: _format != 'Any',
                  smallSize: 9,
                  child: const Icon(Icons.tune_rounded, color: Colors.white, size: 26),
                ),
              ),
            ],
          ),
        ),
        if (_searching)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
              child: TextField(
                controller: _query,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 16),
                textInputAction: TextInputAction.search,
                onChanged: _onQueryChanged,
                onSubmitted: (_) {
                  _debounce?.cancel();
                  _load(reset: true);
                },
                decoration: nfInput('Search anime titles…', icon: Icons.search_rounded),
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: ChipStrip(
            values: sections,
            selected: _section,
            onSelected: (v) {
              if (v == _section) return;
              setState(() => _section = v);
              _load(reset: true);
            },
          ),
        ),
        if (_section == 'Seasonal')
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [
                Expanded(
                  child: ChipStrip(
                    values: seasons,
                    selected: _season,
                    labelOf: _cap,
                    onSelected: (v) {
                      setState(() => _season = v);
                      _load(reset: true);
                    },
                  ),
                ),
                IconButton(
                  tooltip: 'Previous year',
                  onPressed: () {
                    setState(() => _seasonYear--);
                    _load(reset: true);
                  },
                  icon: const Icon(Icons.chevron_left_rounded, color: Colors.white),
                ),
                Text('$_seasonYear', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
                IconButton(
                  tooltip: 'Next year',
                  onPressed: () {
                    setState(() => _seasonYear++);
                    _load(reset: true);
                  },
                  icon: const Icon(Icons.chevron_right_rounded, color: Colors.white),
                ),
              ]),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
        SliverToBoxAdapter(
          child: ChipStrip(
            values: genres,
            selected: _genre,
            labelOf: (g) => g == 'Any' ? 'All genres' : g,
            onSelected: (v) {
              if (v == _genre) return;
              setState(() => _genre = v);
              _load(reset: true);
            },
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 10)),
        if (_loading)
          gridSkeletonSliver(context)
        else if (_failed)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'Could not load anime',
              message: 'Check your connection and try again.',
              actionLabel: 'Retry',
              onAction: () => _load(reset: true),
            ),
          )
        else if (_items.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: Icons.animation_rounded,
              title: 'No anime found',
              message: 'Try another season, genre or search term.',
            ),
          )
        else
          posterGridSliver(context, _items, widget.onOpen, ranked: ranked),
        if (_loadingMore)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 22),
              child: Center(child: CircularProgressIndicator(strokeWidth: 3)),
            ),
          ),
        if (!_loading && !_loadingMore && !_hasMore && _items.isNotEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 22),
              child: Center(child: Text("You're all caught up.", style: TextStyle(color: muted))),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }
}
