import 'package:flutter/material.dart';

import '../backend/api.dart';
import '../backend/source_selector.dart';
import '../player/native_player.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/title_media_actions.dart';
import '../widgets/trailer_preview.dart';

class DetailsScreen extends StatefulWidget {
  final Map<String, dynamic> item;
  final bool isSaved;
  final VoidCallback onSave;
  final ItemCallback onOpen;
  final ApiRequest request;
  final void Function(String, String) onPlay;

  const DetailsScreen({
    super.key,
    required this.item,
    required this.isSaved,
    required this.onSave,
    required this.onOpen,
    required this.request,
    required this.onPlay,
  });

  @override
  State<DetailsScreen> createState() => _DetailsScreenState();
}

class _DetailsScreenState extends State<DetailsScreen> {
  Map<String, dynamic>? _meta;
  bool _loading = true;
  bool _saved = false;
  bool _expanded = false;
  bool _loadingEpisodes = false;
  bool _downloadingSelected = false;
  String? _notice;
  int? _selectedSeason;
  final Map<int, List<Map<String, dynamic>>> _tmdbEpisodes = {};
  final Set<int> _selectedEpisodes = {};
  int _seasonLoadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _saved = widget.isSaved;
    _load();
  }

  void _toggleSave() {
    widget.onSave();
    setState(() => _saved = !_saved);
    showNfSnack(context, _saved ? 'Added to My List' : 'Removed from My List');
  }

  Map<String, dynamic> get _m => _meta ?? widget.item;

  bool get _isAnime => str(widget.item['id']).startsWith('anilist:') ||
      str(_m['source']).toLowerCase() == 'anilist' || str(_m['type']).toLowerCase() == 'anime';

  String get _imdbId {
    final m = _m;
    final external = m['externalIds'] is Map ? Map<String, dynamic>.from(m['externalIds'] as Map) : <String, dynamic>{};
    final raw = str(m['imdbId'] ?? m['imdb_id'] ?? m['imdb'] ?? external['imdb_id'] ??
        widget.item['imdbId'] ?? widget.item['imdb_id'] ?? widget.item['id']);
    return RegExp(r'^tt\d+$').hasMatch(raw) ? raw : '';
  }

  Future<void> _load() async {
    final id = str(widget.item['id']);
    try {
      Map<String, dynamic> result;
      if (id.startsWith('tmdb:')) {
        final parts = id.split(':');
        if (parts.length == 3) {
          final full = await widget.request('/tmdb/meta/${parts[1]}/${parts[2]}');
          result = full.isEmpty ? widget.item : full;
        } else {
          result = widget.item;
        }
      } else if (id.startsWith('anilist:')) {
        final full = await widget.request('/anime/meta/${id.substring('anilist:'.length)}');
        result = full.isEmpty ? widget.item : full;
      } else if (RegExp(r'^tt\d+$').hasMatch(id)) {
        final kind = str(widget.item['type']) == 'series' ? 'series' : 'movie';
        result = await widget.request('/meta/$kind/$id');
      } else {
        result = widget.item;
      }
      if (!mounted) return;
      setState(() {
        _meta = {...widget.item, ...result}..removeWhere((k, v) => v == null);
        _loading = false;
      });
      final seasons = asMaps(result['seasons'])
        ..sort((a, b) => (int.tryParse(str(a['season'])) ?? 0)
            .compareTo(int.tryParse(str(b['season'])) ?? 0));
      if (seasons.isNotEmpty) {
        final first = int.tryParse(str(seasons.first['season']));
        if (first != null && mounted) {
          setState(() => _selectedSeason = first);
          await _loadSeason(first);
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _meta = widget.item;
          _loading = false;
          _notice = 'Some details could not be loaded. Showing what we have.';
        });
      }
    }
  }

  Future<void> _loadSeason(int season) async {
    final id = int.tryParse(str(_meta?['tmdbId'] ?? widget.item['tmdbId']));
    if (id == null || id < 1) return;
    final cached = _tmdbEpisodes[season];
    if (cached != null && cached.isNotEmpty) return;
    final generation = ++_seasonLoadGeneration;
    if (mounted) setState(() => _loadingEpisodes = true);
    try {
      final result = await widget.request('/tmdb/season/$id/$season')
          .timeout(const Duration(seconds: 18));
      final episodes = asMaps(result['episodes'])
        ..sort((a, b) => (int.tryParse(str(a['episode'])) ?? 0)
            .compareTo(int.tryParse(str(b['episode'])) ?? 0));
      if (!mounted || generation != _seasonLoadGeneration) return;
      setState(() {
        if (episodes.isNotEmpty) _tmdbEpisodes[season] = episodes;
        _loadingEpisodes = false;
        _notice = episodes.isEmpty
            ? 'Episode information for this season is temporarily unavailable. Select it again to retry.'
            : null;
      });
    } catch (_) {
      if (mounted && generation == _seasonLoadGeneration) {
        setState(() {
          _loadingEpisodes = false;
          _notice = 'Could not load this season. Check your connection and try again.';
        });
      }
    }
  }

  String _episodeTitle(Map episode) {
    final show = str(_m['name']).isEmpty ? 'Episode' : str(_m['name']);
    final s = episode['season'] ?? _selectedSeason ?? 1;
    final e = episode['episode'] ?? '?';
    final name = (str(episode['name']).isEmpty ? 'Episode' : str(episode['name'])).replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ');
    return '$show S${s.toString().padLeft(2, '0')}E${e.toString().padLeft(2, '0')} - $name';
  }

  Future<void> _downloadSelected(List<Map<String, dynamic>> episodes) async {
    if (_downloadingSelected || _selectedEpisodes.isEmpty || (!_isAnime && _imdbId.isEmpty)) return;
    final chosen = _selectedEpisodes.where((i) => i >= 0 && i < episodes.length).map((i) => episodes[i]).toList();
    setState(() => _downloadingSelected = true);
    var added = 0;
    var unavailable = 0;
    try {
      for (final episode in chosen) {
        final season = int.tryParse(str(episode['season'] ?? _selectedSeason ?? 1)) ?? 1;
        final number = int.tryParse(str(episode['episode'])) ?? 0;
        if (number < 1) {
          unavailable++;
          continue;
        }
        final result = await widget.request(
          _isAnime
              ? '/searchAnime?query=${Uri.encodeQueryComponent('${_m['name'] ?? 'Anime'} S${season.toString().padLeft(2, '0')}E${number.toString().padLeft(2, '0')}')}'
              : '/episodeSources?imdb_id=${Uri.encodeQueryComponent(_imdbId)}&season=$season&episode=$number',
        );
        final options = asMaps(result['torrents']);
        if (options.isEmpty) {
          unavailable++;
          continue;
        }
        final source = options.first;
        final magnet = str(source['magnet'] ?? source['url']);
        if (!magnet.startsWith('magnet:')) {
          unavailable++;
          continue;
        }
        final downloadResult = await widget.request('/download', body: {
          'magnet': magnet,
          'fileIdx': source['fileIdx'],
          'name': _episodeTitle(episode),
        });
        if (downloadResult['status'] == 'success') {
          await TitleMediaActions.rememberPoster(_episodeTitle(episode), str(_m['poster']));
          added++;
        } else {
          unavailable++;
        }
      }
      if (mounted) {
        setState(() {
          _downloadingSelected = false;
          _selectedEpisodes.clear();
        });
        showNfSnack(
          context,
          '$added ${added == 1 ? 'episode' : 'episodes'} added to Downloads'
          '${unavailable > 0 ? ' • $unavailable unavailable' : ''}.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _downloadingSelected = false);
        showNfSnack(context, 'Added $added before something went wrong. Check Downloads and retry.');
      }
    }
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 10),
        child: Text(text.toUpperCase(),
            style: const TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.3)),
      );

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
        extendBodyBehindAppBar: true,
        body: Column(children: [
          const ShimmerBox(height: 360, radius: 0),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(children: const [
              ShimmerBox(height: 26, radius: 8),
              SizedBox(height: 14),
              ShimmerBox(height: 52, radius: 14),
              SizedBox(height: 14),
              ShimmerBox(height: 90, radius: 14),
            ]),
          ),
        ]),
      );
    }

    final m = _m;
    final title = str(m['name']).isEmpty ? 'Title' : str(m['name']);
    final backdrop = str(m['background']);
    final art = backdrop.isNotEmpty ? backdrop : str(m['poster']);
    final logo = str(m['logo']);
    final genres = (m['genres'] is List ? m['genres'] as List : const []).map((e) => '$e').toList();
    final cast = (m['cast'] is List ? m['cast'] as List : const []).map((e) => '$e').toList();
    final studios = (m['studios'] is List ? m['studios'] as List : const []).map((e) => '$e').toList();
    final staff = asMaps(m['staff']);
    final recommendations = asMaps(m['recommendations']);
    final seasons = asMaps(m['seasons']);
    final rawEpisodes = asMaps(m['episodes']);
    final isSeries = str(m['type']) == 'series';
    final isAnime = _isAnime;
    final animeEpisodeCount = isAnime ? (int.tryParse(str(m['episodes'])) ?? 0).clamp(0, 500) : 0;
    final animeSeasons = seasons.isNotEmpty
        ? seasons
        : <Map<String, dynamic>>[
            {'season': 1, 'episodeCount': animeEpisodeCount, 'name': 'Season 1'},
          ];
    final animeHasEpisodes = isAnime && str(m['format']).toUpperCase() != 'MOVIE' &&
        (animeEpisodeCount > 0 || animeSeasons.any((s) => (int.tryParse(str(s['episodeCount'])) ?? 0) > 0));
    final animeEpisodeItems = <Map<String, dynamic>>[
      for (final animeSeason in animeSeasons)
        for (var n = 1; n <= (int.tryParse(str(animeSeason['episodeCount'])) ?? 0).clamp(0, 500); n++)
          {'season': animeSeason['season'] ?? 1, 'episode': n, 'name': 'Episode $n'},
    ];
    final description = str(m['description']).replaceAll(RegExp(r'<[^>]*>'), '').trim();
    final rating = ratingOf(m);
    final year = yearOf(m);

    final seasonNumbers = (seasons.isNotEmpty
            ? seasons.map((s) => int.tryParse(str(s['season'])) ?? 0)
            : rawEpisodes.map((e) => int.tryParse(str(e['season'])) ?? -1))
        .where((s) => s >= 0)
        .toSet()
        .toList();
    if (animeHasEpisodes && seasonNumbers.isEmpty) seasonNumbers.add(1);
    seasonNumbers.sort();
    final currentSeason = _selectedSeason ?? (seasonNumbers.isNotEmpty ? seasonNumbers.first : 1);
    final episodePool = rawEpisodes.isNotEmpty
        ? rawEpisodes
        : animeHasEpisodes
            ? animeEpisodeItems
            : (_tmdbEpisodes[currentSeason] ?? <Map<String, dynamic>>[]);
    final seasonEpisodes = episodePool.where((e) => (int.tryParse(str(e['season'])) ?? -1) == currentSeason).toList();
    final canBulk = _selectedEpisodes.isNotEmpty && (_isAnime || _imdbId.isNotEmpty);
    final showEpisodes = seasonNumbers.isNotEmpty || rawEpisodes.isNotEmpty || animeHasEpisodes;

    final facts = <Widget>[
      if (rating.isNotEmpty) Pill(rating, icon: Icons.star_rounded, iconColor: gold),
      if (year.isNotEmpty) Pill(year),
      Pill(typeLabel(m)),
      if (str(m['runtime']).isNotEmpty) Pill(str(m['runtime']), icon: Icons.schedule_rounded),
      if (str(m['country']).isNotEmpty) Pill(str(m['country'])),
    ];

    return Scaffold(
      body: CustomScrollView(physics: const BouncingScrollPhysics(), slivers: [
        SliverAppBar(
          pinned: true,
          stretch: true,
          expandedHeight: 420,
          backgroundColor: bg,
          surfaceTintColor: Colors.transparent,
          leading: GlassIconButton(
            icon: Icons.arrow_back_rounded,
            tooltip: 'Back',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          actions: [
            GlassIconButton(
              icon: _saved ? Icons.bookmark_rounded : Icons.bookmark_add_outlined,
              tooltip: _saved ? 'Remove from My List' : 'Add to My List',
              color: _saved ? redSoft : Colors.white,
              onPressed: _toggleSave,
            ),
            const SizedBox(width: 4),
          ],
          flexibleSpace: FlexibleSpaceBar(
            stretchModes: const [StretchMode.zoomBackground],
            background: Stack(fit: StackFit.expand, children: [
              NfImage(art, alignment: backdrop.isNotEmpty ? Alignment.center : Alignment.topCenter, cacheWidth: 1200),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x88000000), Color(0x00000000), Color(0x55000000), bg],
                    stops: [0, .3, .62, 1],
                  ),
                ),
              ),
              Positioned(
                left: 20,
                right: 20,
                bottom: 18,
                child: logo.isNotEmpty
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: Image.network(logo, height: 84, fit: BoxFit.contain, alignment: Alignment.centerLeft,
                            errorBuilder: (_, __, ___) => _TitleText(title)),
                      )
                    : _TitleText(title),
              ),
            ]),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 8, runSpacing: 8, children: facts),
              TrailerPreview(trailer: m['trailer'], alternates: m['trailers']),
              const SizedBox(height: 18),
              if ((!isSeries || seasonNumbers.isEmpty) && !animeHasEpisodes) ...[
                TitleMediaActions(
                  poster: str(_m['poster']),
                  title: title,
                  imdbId: _imdbId,
                  mediaType: isSeries ? 'series' : 'movie',
                  animeQuery: _isAnime ? title : null,
                  year: year.isEmpty ? null : year,
                  request: widget.request,
                  onPlay: widget.onPlay,
                ),
                if (_imdbId.isEmpty && !_isAnime)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Streaming and download sources are not available for this title.',
                        style: TextStyle(color: muted, fontSize: 13)),
                  ),
              ] else ...[
                Row(children: [
                  Expanded(
                    flex: 5,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: red,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed: () {
                        final firstEp = seasonEpisodes.isNotEmpty
                            ? seasonEpisodes.first
                            : <String, dynamic>{'season': currentSeason, 'episode': 1};
                        final epNum = int.tryParse(str(firstEp['episode'])) ?? 1;
                        final epSeason = int.tryParse(str(firstEp['season'] ?? currentSeason)) ?? currentSeason;
                        final epLabel = '$title S${epSeason.toString().padLeft(2, '0')}E${epNum.toString().padLeft(2, '0')}';
                        NativePlayerPage.openStream(
                          context,
                          streamRequest: StreamRequest(
                            title: epLabel,
                            imdbId: _imdbId,
                            mediaType: _isAnime ? 'anime' : 'series',
                            season: epSeason,
                            episode: epNum,
                            animeQuery: _isAnime ? title : null,
                            year: year.isEmpty ? null : year,
                            poster: str(_m['poster']),
                          ),
                          backdropUrl: backdrop.isNotEmpty ? backdrop : str(_m['poster']),
                          request: widget.request,
                        );
                      },
                      icon: const Icon(Icons.play_arrow_rounded, size: 26),
                      label: Text('Watch S$currentSeason E${seasonEpisodes.isNotEmpty ? (int.tryParse(str(seasonEpisodes.first['episode'])) ?? 1) : 1}'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 4,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                      onPressed: _toggleSave,
                      icon: Icon(_saved ? Icons.check_rounded : Icons.add_rounded),
                      label: Text(_saved ? 'In List' : 'My List'),
                    ),
                  ),
                ]),
              ],
              if (_notice != null)
                Padding(padding: const EdgeInsets.only(top: 12), child: Text(_notice!, style: const TextStyle(color: muted, fontSize: 13))),
              const SizedBox(height: 18),
              if (description.isEmpty)
                const Text('No synopsis is available for this title.', style: TextStyle(color: muted, fontSize: 15))
              else
                GestureDetector(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    alignment: Alignment.topCenter,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(description,
                          maxLines: _expanded ? null : 4,
                          overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xDDFFFFFF), height: 1.55, fontSize: 15.5)),
                      if (description.length > 200)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(_expanded ? 'Show less' : 'Read more',
                              style: const TextStyle(color: redSoft, fontWeight: FontWeight.w800, fontSize: 14)),
                        ),
                    ]),
                  ),
                ),
              if (genres.isNotEmpty) ...[
                _label('Genres'),
                Wrap(spacing: 8, runSpacing: 8, children: genres.map((g) => Pill(g)).toList()),
              ],
              if (cast.isNotEmpty) ...[
                _label('Cast'),
                Text(cast.take(10).join('  •  '), style: const TextStyle(color: Colors.white70, height: 1.55, fontSize: 15)),
              ],
              if (str(m['director']).isNotEmpty) ...[
                _label('Director'),
                Text(str(m['director']), style: const TextStyle(color: Colors.white70, fontSize: 15)),
              ],
              if (studios.isNotEmpty) ...[
                _label('Studios'),
                Wrap(spacing: 8, runSpacing: 8, children: studios.map((s) => Pill(s)).toList()),
              ],
              if (staff.isNotEmpty) ...[
                _label('Crew'),
                for (final person in staff.take(6))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('${str(person['name']).isEmpty ? 'Crew' : str(person['name'])}'
                        '${str(person['role']).isEmpty ? '' : '  •  ${str(person['role'])}'}',
                        style: const TextStyle(color: Colors.white70, fontSize: 15)),
                  ),
              ],
              if (showEpisodes) ...[
                _label('Episodes'),
                if (seasonNumbers.isNotEmpty)
                  ChipStrip(
                    padding: EdgeInsets.zero,
                    values: seasonNumbers.map((s) => '$s').toList(),
                    selected: '$currentSeason',
                    labelOf: (s) => s == '0' ? 'Specials' : 'Season $s',
                    onSelected: (v) {
                      final s = int.parse(v);
                      setState(() {
                        _selectedSeason = s;
                        _selectedEpisodes.clear();
                      });
                      if (str(m['source']) == 'TMDB') _loadSeason(s);
                    },
                  ),
                if (seasonNumbers.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: panel,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: hairline),
                    ),
                    child: Row(children: [
                      const Icon(Icons.video_library_rounded, color: redSoft, size: 19),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          currentSeason == 0 ? 'Specials' : 'Season $currentSeason',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                        ),
                      ),
                      Text(
                        '${seasonEpisodes.length} ${seasonEpisodes.length == 1 ? 'episode' : 'episodes'}',
                        style: const TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ]),
                  ),
                ],
                if (seasonEpisodes.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(children: [
                    TextButton(
                      onPressed: () => setState(() {
                        if (_selectedEpisodes.length == seasonEpisodes.length) {
                          _selectedEpisodes.clear();
                        } else {
                          _selectedEpisodes
                            ..clear()
                            ..addAll(List.generate(seasonEpisodes.length, (i) => i));
                        }
                      }),
                      child: Text(_selectedEpisodes.length == seasonEpisodes.length ? 'Clear selection' : 'Select all'),
                    ),
                    const Spacer(),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(minimumSize: const Size(48, 44)),
                      onPressed: canBulk && !_downloadingSelected ? () => _downloadSelected(seasonEpisodes) : null,
                      icon: _downloadingSelected
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.download_rounded, size: 20),
                      label: Text(_selectedEpisodes.isEmpty ? 'Download' : 'Download ${_selectedEpisodes.length}'),
                    ),
                  ]),
                ],
                if (_loadingEpisodes && seasonEpisodes.isEmpty)
                  const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Center(child: CircularProgressIndicator(strokeWidth: 3)))
                else if (seasonEpisodes.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Text('Episode details are not available for this season.', style: TextStyle(color: muted, fontSize: 14)),
                  ),
                for (var i = 0; i < seasonEpisodes.length && i < 80; i++) _episodeTile(seasonEpisodes[i], i, title, currentSeason),
                if (_selectedEpisodes.isNotEmpty && !canBulk)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Bulk download needs a valid source identifier for this series.', style: TextStyle(color: muted, fontSize: 13)),
                  ),
              ],
              if (recommendations.isNotEmpty) ...[
                const SizedBox(height: 10),
                _label('You may also like'),
                SizedBox(
                  height: 216,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    itemCount: recommendations.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (_, i) => PosterCard(
                      item: recommendations[i],
                      width: 118,
                      onTap: () => widget.onOpen(recommendations[i]),
                    ),
                  ),
                ),
              ],
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _episodeTile(Map<String, dynamic> e, int i, String title, int season) {
    final selected = _selectedEpisodes.contains(i);
    final number = int.tryParse(str(e['episode'])) ?? 0;
    final thumb = str(e['thumbnail']);
    final overview = str(e['overview']);
    final epLabel = '$title S${season.toString().padLeft(2, '0')}E${number.toString().padLeft(2, '0')}';

    void playEpisode() {
      NativePlayerPage.openStream(
        context,
        streamRequest: StreamRequest(
          title: epLabel,
          imdbId: _imdbId,
          mediaType: _isAnime ? 'anime' : 'series',
          season: season,
          episode: number > 0 ? number : 1,
          animeQuery: _isAnime ? title : null,
          year: yearOf(_m).isEmpty ? null : yearOf(_m),
          poster: str(_m['poster']),
        ),
        backdropUrl: thumb.isNotEmpty ? thumb : (str(_m['background']).isNotEmpty ? str(_m['background']) : str(_m['poster'])),
        request: widget.request,
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        color: selected ? red.withValues(alpha: .14) : panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: selected ? red.withValues(alpha: .65) : hairline),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          // Tapping an episode plays it immediately (like Netflix/Crunchyroll).
          // Long-press or tap the checkbox to select episodes for bulk download.
          onTap: () {
            if (_selectedEpisodes.isNotEmpty) {
              setState(() => selected ? _selectedEpisodes.remove(i) : _selectedEpisodes.add(i));
            } else {
              playEpisode();
            }
          },
          onLongPress: () => setState(() => selected ? _selectedEpisodes.remove(i) : _selectedEpisodes.add(i)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
            child: Row(children: [
              // Thumbnail with clear play badge overlay
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 118,
                  height: 70,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      thumb.isNotEmpty
                          ? NfImage(thumb, cacheWidth: 320, icon: Icons.play_arrow_rounded)
                          : const ColoredBox(color: panelHigh),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x22000000), Color(0x66000000)],
                          ),
                        ),
                      ),
                      Center(
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: .58),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white70, width: 1.4),
                          ),
                          child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    '${number > 0 ? '$number. ' : ''}${str(e['name']).isEmpty ? 'Episode $number' : str(e['name'])}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    overview.isEmpty ? 'S${season.toString().padLeft(2, '0')} • E${number.toString().padLeft(2, '0')}' : overview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: muted, fontSize: 12.5, height: 1.32),
                  ),
                ]),
              ),
              Checkbox(
                value: selected,
                activeColor: red,
                visualDensity: VisualDensity.compact,
                side: const BorderSide(color: Colors.white38, width: 1.4),
                onChanged: (v) => setState(() => v == true ? _selectedEpisodes.add(i) : _selectedEpisodes.remove(i)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _TitleText extends StatelessWidget {
  final String text;
  const _TitleText(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 32,
          height: 1.05,
          fontWeight: FontWeight.w900,
          shadows: [Shadow(color: Colors.black54, blurRadius: 14)],
        ),
      );
}
