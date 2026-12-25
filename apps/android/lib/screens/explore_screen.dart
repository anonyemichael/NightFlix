import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/api.dart';
import '../theme.dart';
import '../widgets/common.dart';

class ExploreScreen extends StatefulWidget {
  final ApiRequest request;
  final bool enabled;
  final ItemCallback onOpen;

  const ExploreScreen({super.key, required this.request, required this.enabled, required this.onOpen});

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  static const kinds = ['all', 'movie', 'series', 'anime'];
  static const kindLabels = {'all': 'All', 'movie': 'Movies', 'series': 'Series', 'anime': 'Anime'};
  static const genres = [
    'Any', 'Action', 'Adventure', 'Comedy', 'Crime', 'Drama', 'Family', 'Fantasy',
    'Horror', 'Mystery', 'Romance', 'Sci-Fi', 'Thriller',
  ];
  static const sorts = ['Relevance', 'Newest', 'Top rated'];
  static const recentKey = 'nightflix_recent_searches';

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  Timer? _debounce;

  final List<Map<String, dynamic>> _results = [];
  final Set<String> _seen = {};
  final Map<String, int> _cursor = {'movie': 0, 'series': 0, 'anime': 1};
  final Map<String, bool> _hasMore = {'movie': true, 'series': true, 'anime': true};
  List<String> _recents = [];
  String _kind = 'all';
  String _genre = 'Any';
  String _sort = 'Relevance';
  String _year = 'Any';
  String _activeQuery = '';
  bool _loading = false;
  bool _started = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _focus.addListener(() {
      if (mounted) setState(() {});
    });
    if (widget.enabled) {
      _loadRecents();
      Future.microtask(_runSearch);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.hasClients && _scroll.position.extentAfter < 600) _fetchMore();
  }

  Future<void> _loadRecents() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _recents = prefs.getStringList(recentKey) ?? []);
  }

  Future<void> _rememberSearch(String query) async {
    final value = query.trim();
    if (value.length < 2) return;
    final next = [value, ..._recents.where((e) => e.toLowerCase() != value.toLowerCase())].take(8).toList();
    setState(() => _recents = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(recentKey, next);
  }

  Future<void> _clearRecents() async {
    setState(() => _recents = []);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(recentKey);
  }

  int get _filterCount => (_sort != 'Relevance' ? 1 : 0) + (_year != 'Any' ? 1 : 0);

  void _onChanged(String _) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 550), _runSearch);
  }

  void _submit(String value) {
    _debounce?.cancel();
    _rememberSearch(value);
    _runSearch();
    _focus.unfocus();
  }

  void _runSearch() {
    if (!widget.enabled) return;
    _generation++;
    _loading = false;
    _started = true;
    _activeQuery = _controller.text.trim();
    _results.clear();
    _seen.clear();
    _cursor['movie'] = 0;
    _cursor['series'] = 0;
    _cursor['anime'] = 1;
    for (final k in const ['movie', 'series', 'anime']) {
      _hasMore[k] = true;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _fetchMore(minimum: 12);
  }

  Future<List<Map<String, dynamic>>> _page(String kind) async {
    try {
      final Paged page;
      if (kind == 'anime') {
        page = await fetchAnime(
          widget.request,
          page: _cursor['anime']!,
          query: _activeQuery,
          genre: _genre == 'Any' ? null : _genre,
        );
        _cursor['anime'] = _cursor['anime']! + 1;
      } else {
        page = await fetchKind(
          widget.request,
          kind,
          skip: _cursor[kind]!,
          search: _activeQuery,
          genre: _genre == 'Any' ? null : _genre,
        );
        _cursor[kind] = _cursor[kind]! + page.items.length;
      }
      _hasMore[kind] = page.more && page.items.isNotEmpty;
      return page.items;
    } catch (_) {
      _hasMore[kind] = false;
      return <Map<String, dynamic>>[];
    }
  }

  bool _matchesYear(Map<String, dynamic> item) {
    if (_year == 'Any') return true;
    final raw = '${item['year'] ?? ''} ${item['releaseInfo'] ?? ''}';
    return raw.contains(_year);
  }

  Future<void> _fetchMore({int minimum = 9}) async {
    if (_loading || !widget.enabled) return;
    final generation = _generation;
    final active = _kind == 'all' ? const ['movie', 'series', 'anime'] : [_kind];
    if (!active.any((k) => _hasMore[k] == true)) return;
    setState(() => _loading = true);
    var added = 0;
    var rounds = 0;
    while (added < minimum && rounds < 3) {
      final pending = active.where((k) => _hasMore[k] == true).toList();
      if (pending.isEmpty) break;
      rounds++;
      final batches = await Future.wait(pending.map(_page));
      if (!mounted || generation != _generation) return;
      var index = 0;
      var more = true;
      while (more) {
        more = false;
        for (final batch in batches) {
          if (index < batch.length) {
            more = true;
            final item = batch[index];
            if (_seen.add(str(item['id'])) && _matchesYear(item)) {
              _results.add(item);
              added++;
            }
          }
        }
        index++;
      }
    }
    if (!mounted || generation != _generation) return;
    _applySort();
    setState(() => _loading = false);
  }

  void _applySort() {
    if (_sort == 'Newest') {
      _results.sort((a, b) => yearOf(b).compareTo(yearOf(a)));
    } else if (_sort == 'Top rated') {
      double score(Map<String, dynamic> m) => double.tryParse(str(m['imdbRating'])) ?? 0;
      _results.sort((a, b) => score(b).compareTo(score(a)));
    }
  }

  Future<void> _openFilters() async {
    var sort = _sort;
    var year = _year;
    final years = ['Any', ...List.generate(12, (i) => '${DateTime.now().year - i}')];
    final applied = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Filters', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
              const SizedBox(height: 18),
              const Text('SORT BY', style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final option in sorts)
                  NfChip(label: option, selected: sort == option, onTap: () => setSheet(() => sort = option)),
              ]),
              const SizedBox(height: 20),
              const Text('RELEASE YEAR', style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final option in years)
                  NfChip(label: option, selected: year == option, onTap: () => setSheet(() => year = option)),
              ]),
              const SizedBox(height: 24),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => setSheet(() {
                      sort = 'Relevance';
                      year = 'Any';
                    }),
                    child: const Text('Reset'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton(onPressed: () => Navigator.pop(sheetContext, true), child: const Text('Show results')),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
    if (applied == true && mounted) {
      _sort = sort;
      _year = year;
      _runSearch();
    }
  }

  void _setKind(String value) {
    if (value == _kind) return;
    setState(() => _kind = value);
    _runSearch();
  }

  void _setGenre(String value) {
    if (value == _genre) return;
    setState(() => _genre = value);
    _runSearch();
  }

  Future<void> _openProviderCatalogue() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Browse a provider catalogue'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.go,
          decoration: const InputDecoration(
            hintText: 'https://example.com/catalogue',
            labelText: 'Public provider page URL',
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Browse'),
          ),
        ],
      ),
    );
    final url = value?.trim() ?? '';
    controller.dispose();
    if (url.isEmpty || !mounted) return;

    try {
      setState(() => _loading = true);
      final response = await widget.request(
        '/provider/catalogue?url=${Uri.encodeQueryComponent(url)}',
      );
      final items = asMaps(response['items']);
      if (!mounted) return;
      setState(() => _loading = false);
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * .78,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
                  child: Text(
                    str(response['pageTitle']).isEmpty
                        ? 'Provider catalogue'
                        : str(response['pageTitle']),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Text(
                    '${items.length} public catalogue entries',
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                ),
                Expanded(
                  child: items.isEmpty
                      ? const Center(
                          child: Text(
                            'No catalogue entries were found on this page.',
                            style: TextStyle(color: muted),
                          ),
                        )
                      : ListView.separated(
                          itemCount: items.length,
                          separatorBuilder: (_, __) =>
                              const Divider(height: 1, color: Color(0x22FFFFFF)),
                          itemBuilder: (context, index) {
                            final item = items[index];
                            final image = str(item['image']);
                            return ListTile(
                              leading: image.isEmpty
                                  ? const CircleAvatar(
                                      child: Icon(Icons.movie_outlined),
                                    )
                                  : ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: Image.network(
                                        image,
                                        width: 52,
                                        height: 68,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            const Icon(Icons.movie_outlined),
                                      ),
                                    ),
                              title: Text(
                                str(item['title']).isEmpty
                                    ? 'Untitled'
                                    : str(item['title']),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: const Text('Open provider page'),
                              onTap: () async {
                                final target = Uri.tryParse(str(item['pageUrl']));
                                if (target == null ||
                                    !{'http', 'https'}.contains(target.scheme)) {
                                  return;
                                }
                                final opened = await launchUrl(
                                  target,
                                  mode: LaunchMode.externalApplication,
                                );
                                if (!opened && sheetContext.mounted) {
                                  showNfSnack(sheetContext, 'Could not open this page.');
                                }
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      showNfSnack(context, 'Provider catalogue could not be loaded.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final showRecents = _focus.hasFocus && _controller.text.isEmpty && _recents.isNotEmpty;
    final title = _activeQuery.isNotEmpty ? 'Results for “$_activeQuery”' : (_genre == 'Any' ? 'Trending now' : '$_genre picks');
    final empty = _started && !_loading && _results.isEmpty;

    return CustomScrollView(
      controller: _scroll,
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: PageHeader(
            title: 'Explore',
            subtitle: 'Movies, series and anime',
            actions: [
              IconButton(
                tooltip: 'Browse provider catalogue',
                onPressed: _openProviderCatalogue,
                icon: const Icon(Icons.link_rounded, color: Colors.white, size: 24),
              ),
              IconButton(
                tooltip: 'Filters',
                onPressed: _openFilters,
                icon: Badge(
                  isLabelVisible: _filterCount > 0,
                  label: Text('$_filterCount'),
                  child: const Icon(Icons.tune_rounded, color: Colors.white, size: 26),
                ),
              ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              style: const TextStyle(color: Colors.white, fontSize: 16),
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
              onSubmitted: _submit,
              decoration: nfInput(
                'Search titles, franchises, genres…',
                icon: Icons.search_rounded,
                suffix: _controller.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close_rounded, color: muted),
                        onPressed: () {
                          _controller.clear();
                          setState(() {});
                          _runSearch();
                        },
                      ),
              ),
            ),
          ),
        ),
        if (showRecents)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 10, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Expanded(
                    child: Text('Recent searches', style: TextStyle(color: muted, fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
                  TextButton(onPressed: _clearRecents, child: const Text('Clear')),
                ]),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final recent in _recents)
                    NfChip(
                      label: recent,
                      selected: false,
                      icon: Icons.history_rounded,
                      onTap: () {
                        _controller.text = recent;
                        _controller.selection = TextSelection.collapsed(offset: recent.length);
                        _submit(recent);
                      },
                    ),
                ]),
              ]),
            ),
          ),
        SliverToBoxAdapter(
          child: ChipStrip(values: kinds, selected: _kind, onSelected: _setKind, labelOf: (k) => kindLabels[k] ?? k),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
        SliverToBoxAdapter(child: ChipStrip(values: genres, selected: _genre, onSelected: _setGenre)),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 4),
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
          ),
        ),
        if (_results.isEmpty && (_loading || !_started))
          gridSkeletonSliver(context)
        else if (empty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: Icons.search_off_rounded,
              title: 'No matches found',
              message: 'Try a different spelling, remove a filter or switch the type.',
              actionLabel: 'Reset filters',
              onAction: () {
                _controller.clear();
                setState(() {
                  _kind = 'all';
                  _genre = 'Any';
                  _sort = 'Relevance';
                  _year = 'Any';
                });
                _runSearch();
              },
            ),
          )
        else if (_kind == 'all') ...[
          for (final group in const [
            ('movie', 'Movies'),
            ('series', 'Series'),
            ('anime', 'Anime'),
          ])
            if (_results.any((item) => str(item['type']) == group.$1)) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                        group.$2,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Text(
                      '${_results.where((item) => str(item['type']) == group.$1).length}',
                      style: const TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ]),
                ),
              ),
              posterGridSliver(
                context,
                _results.where((item) => str(item['type']) == group.$1).toList(),
                widget.onOpen,
              ),
            ],
        ]
        else
          posterGridSliver(context, _results, widget.onOpen),
        if (_loading && _results.isNotEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 22),
              child: Center(child: CircularProgressIndicator(strokeWidth: 3)),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }
}
