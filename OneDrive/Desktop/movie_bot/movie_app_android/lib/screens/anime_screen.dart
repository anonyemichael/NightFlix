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
    return CustomScrollView(
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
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
