import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../backend/api.dart';
import '../backend/source_selector.dart';
import '../player/native_player.dart';
import '../theme.dart';
import 'common.dart';

typedef MediaRequest = Future<Map<String, dynamic>> Function(String, {Map<String, dynamic>? body});

enum SourceMode { watch, download }

/// Watch / Download buttons for a title or episode.
///
/// - **Watch** opens [NativePlayerPage] immediately: source discovery,
///   small-size auto-selection, parallel chunk buffering, failover, and
///   Quality/Audio (Sub & Dub)/Subtitle switching all happen inside the player.
/// - **Download** opens a clean, English-first, small-size download picker
///   powered by the same `/api/resolve_sources` pipeline as streaming.
class TitleMediaActions extends StatefulWidget {
  final String title;
  final String imdbId;
  final String mediaType;
  final MediaRequest request;
  final void Function(String, String) onPlay;
  final int? season;
  final int? episode;
  final String? animeQuery;
  final String? year;
  final String? progressId;
  final bool compact;
  final String? poster;

  static Future<void> rememberPoster(String name, String? poster) async {
    if (poster == null || poster.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('nightflix_art_$name', poster);
    } catch (_) {}
  }

  const TitleMediaActions({
    this.poster,
    super.key,
    required this.title,
    required this.imdbId,
    this.mediaType = 'movie',
    required this.request,
    required this.onPlay,
    this.season,
    this.episode,
    this.animeQuery,
    this.year,
    this.progressId,
    this.compact = false,
  });

  @override
  State<TitleMediaActions> createState() => _TitleMediaActionsState();
}

class _TitleMediaActionsState extends State<TitleMediaActions> {
  bool _loading = false;

  StreamRequest _buildRequest() {
    final animeQuery = (widget.animeQuery ?? '').trim();
    return StreamRequest(
      title: widget.title,
      imdbId: widget.imdbId,
      mediaType: animeQuery.isNotEmpty ? 'anime' : widget.mediaType,
      season: widget.season,
      episode: widget.episode,
      animeQuery: animeQuery.isEmpty ? null : animeQuery,
      year: widget.year,
      progressId: widget.progressId,
      poster: widget.poster,
    );
  }

  void _watchInstantly() {
    final animeQuery = (widget.animeQuery ?? '').trim();
    if (animeQuery.isEmpty && widget.imdbId.isEmpty && widget.title.trim().isEmpty) {
      showNfSnack(context, 'Sources are not available for this title yet.');
      return;
    }
    unawaited(TitleMediaActions.rememberPoster(widget.title, widget.poster));
    unawaited(NativePlayerPage.openStream(
      context,
      streamRequest: _buildRequest(),
      backdropUrl: widget.poster,
      request: widget.request,
    ));
  }

  Future<void> _openDownloadOptions() async {
    if (_loading) return;
    final animeQuery = (widget.animeQuery ?? '').trim();
    final isAnime = animeQuery.isNotEmpty || widget.mediaType == 'anime';
    if (!isAnime && widget.imdbId.isEmpty && widget.title.trim().isEmpty) {
      showNfSnack(context, 'Download sources are not available for this title yet.');
      return;
    }
    setState(() => _loading = true);
    try {
      final streamReq = _buildRequest();
      final q = streamReq.toQueryParams();
      final qs = q.entries
          .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent('${e.value}')}')
          .join('&');
      final resolved = await widget.request('/resolve_sources?$qs').timeout(const Duration(seconds: 25));
      var candidates = asMaps(resolved['candidates'])
          .map(StreamCandidate.fromJson)
          .where((c) => !c.isLocal)
          .toList();

      // Legacy fallback if resolve_sources returned nothing.
      if (candidates.isEmpty && (isAnime || widget.imdbId.isNotEmpty)) {
        final path = isAnime
            ? '/searchAnime?query=${Uri.encodeQueryComponent(animeQuery)}'
                '${widget.season != null ? '&season=${widget.season}' : ''}'
                '${widget.episode != null ? '&episode=${widget.episode}' : ''}'
            : widget.episode == null
                ? '/searchMovie?imdb_id=${Uri.encodeQueryComponent(widget.imdbId)}&type=${Uri.encodeQueryComponent(widget.mediaType)}'
                : '/episodeSources?imdb_id=${Uri.encodeQueryComponent(widget.imdbId)}'
                    '&season=${widget.season}&episode=${widget.episode}';
        final fallback = await widget.request(path).timeout(const Duration(seconds: 20));
        final raw = asMaps(fallback['torrents'])
            .map(SourceSelector.fromTorrentMap)
            .whereType<StreamCandidate>()
            .toList();
        candidates = SourceSelector.rankAll(
          raw: raw,
          isEpisode: streamReq.isEpisode,
          preferredAudio: isAnime ? 'Sub' : 'Original',
        );
      }

      if (!mounted) return;
      setState(() => _loading = false);
      if (candidates.isEmpty) {
        showNfSnack(context, 'No download sources found for this title right now.');
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: panel,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .78),
        builder: (sheetContext) => _DownloadSheet(
          title: widget.title,
          poster: widget.poster,
          candidates: candidates,
          isEpisode: streamReq.isEpisode,
          isAnime: isAnime,
          onDownload: (c) {
            Navigator.pop(sheetContext);
            _downloadCandidate(c);
          },
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
        showNfSnack(context, 'Could not load sources. Check your connection and try again.');
      }
    }
  }

  Future<void> _downloadCandidate(StreamCandidate c) async {
    try {
      final body = <String, dynamic>{
        if (c.isTorrent) 'magnet': c.url else 'url': c.url,
        if (c.fileIdx != null) 'fileIdx': c.fileIdx,
        if (c.isDirect && c.headers.isNotEmpty) 'headers': c.headers,
        'name': widget.title,
      };
      final result = await widget.request('/download', body: body);
      if (!mounted) return;
      if (result['status'] == 'success') {
        await TitleMediaActions.rememberPoster(widget.title, widget.poster);
        if (!mounted) return;
        showNfSnack(context, 'Added ${c.displayQuality} to Downloads.');
      } else {
        showNfSnack(
          context,
          str(result['message']).isEmpty ? 'Download could not be queued.' : str(result['message']),
        );
      }
    } catch (_) {
      if (mounted) showNfSnack(context, 'Download could not be queued. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return IconButton(
        tooltip: 'Watch episode',
        onPressed: _watchInstantly,
        icon: const Icon(Icons.play_circle_outline_rounded, color: Colors.white, size: 28),
      );
    }
    return Row(children: [
      Expanded(
        flex: 5,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: red, foregroundColor: Colors.white, elevation: 0),
          onPressed: _watchInstantly,
          icon: const Icon(Icons.play_arrow_rounded, size: 26),
          label: const Text('Watch'),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        flex: 4,
        child: OutlinedButton.icon(
          onPressed: _loading ? null : _openDownloadOptions,
          icon: _loading
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.download_rounded),
          label: Text(_loading ? 'Finding…' : 'Download'),
        ),
      ),
    ]);
  }
}

class _DownloadSheet extends StatefulWidget {
  final String title;
  final String? poster;
  final List<StreamCandidate> candidates;
  final bool isEpisode;
  final bool isAnime;
  final ValueChanged<StreamCandidate> onDownload;

  const _DownloadSheet({
    required this.title,
    this.poster,
    required this.candidates,
    required this.isEpisode,
    required this.isAnime,
    required this.onDownload,
  });

  @override
  State<_DownloadSheet> createState() => _DownloadSheetState();
}

class _DownloadSheetState extends State<_DownloadSheet> {
  String _quality = 'All';
  String _audio = 'All';
  bool _showLarger = false;

  @override
  Widget build(BuildContext context) {
    final filteredResult = SourceSelector.filterForDownload(
      widget.candidates,
      isEpisode: widget.isEpisode,
      isAnime: widget.isAnime,
      includeLargerOrMulti: _showLarger,
    );
    final pool = filteredResult.items;
    final hiddenCount = filteredResult.hiddenCount;

    // Show ONLY quality chips that actually exist in the current list.
    const order = ['480p', '720p', '1080p', '360p', '420p', '320p', '2160p'];
    final existingQualities = order.where((q) => pool.any((c) => c.quality == q)).toList();
    final qualityChips = ['All', ...existingQualities];
    if (!qualityChips.contains(_quality)) _quality = 'All';

    // Only show Sub / Dub chips for Anime when both actually exist.
    final hasSub = widget.isAnime && pool.any((c) => c.audioBucket == 'Sub' || c.audioBucket == 'Dual');
    final hasDub = widget.isAnime && pool.any((c) => c.audioBucket == 'Dub' || c.audioBucket == 'Dual');
    final showAudioRow = hasSub && hasDub;
    if (!showAudioRow) _audio = 'All';

    final visible = pool.where((c) {
      final qOk = _quality == 'All' || c.quality == _quality;
      final aOk = _audio == 'All' ||
          (_audio == 'Sub' && (c.audioBucket == 'Sub' || c.audioBucket == 'Dual')) ||
          (_audio == 'Dub' && (c.audioBucket == 'Dub' || c.audioBucket == 'Dual'));
      return qOk && aOk;
    }).toList();

    final posterUrl = (widget.poster ?? '').trim();

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 10, bottom: 14),
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)),
            ),
          ),
          // ── Cinematic header with poster thumbnail ──
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
            child: Row(
              children: [
                if (posterUrl.isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 44,
                      height: 62,
                      child: NfImage(posterUrl, cacheWidth: 160),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'DOWNLOAD',
                        style: TextStyle(
                          color: redSoft,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.4,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.isAnime ? 'Compact • Pick quality & audio' : 'Compact • Single English audio',
                        style: const TextStyle(color: muted, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // ── Single compact horizontal filter strip ──
          if (qualityChips.length > 2 || showAudioRow)
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                children: [
                  if (qualityChips.length > 2)
                    for (final q in qualityChips)
                      Padding(
                        padding: const EdgeInsets.only(right: 7),
                        child: _filterPill(
                          q == '2160p' ? '4K' : q,
                          selected: _quality == q,
                          onTap: () => setState(() => _quality = q),
                        ),
                      ),
                  if (showAudioRow) ...[
                    Container(
                      width: 1,
                      height: 18,
                      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                      color: Colors.white12,
                    ),
                    for (final a in const ['Sub', 'Dub'])
                      Padding(
                        padding: const EdgeInsets.only(right: 7),
                        child: _filterPill(
                          a == 'Sub' ? 'Subbed' : 'Dubbed',
                          selected: _audio == a,
                          onTap: () => setState(() => _audio = _audio == a ? 'All' : a),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 12),
          Flexible(
            child: visible.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No compact options match this filter.', style: TextStyle(color: muted)),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 9),
                    itemBuilder: (_, index) {
                      final c = visible[index];
                      final isBest = index == 0 && _quality == 'All' && _audio == 'All';
                      final sizeText = c.sizeLabel.isNotEmpty ? c.sizeLabel : 'Unknown';
                      final audioText = SourceSelector.friendlyAudioLabel(c);
                      final metaText = SourceSelector.friendlyMetaLine(c);
                      return Container(
                        decoration: BoxDecoration(
                          color: isBest ? panelHigh : Colors.white.withValues(alpha: .045),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: isBest ? red.withValues(alpha: .48) : Colors.white.withValues(alpha: .07),
                            width: isBest ? 1.1 : 0.8,
                          ),
                        ),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () => widget.onDownload(c),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
                              child: Row(
                                children: [
                                  // Left: bold quality + tiny BEST dot
                                  SizedBox(
                                    width: 58,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          c.displayQuality,
                                          style: TextStyle(
                                            color: isBest ? redSoft : Colors.white,
                                            fontWeight: FontWeight.w900,
                                            fontSize: 15.5,
                                            letterSpacing: -.2,
                                          ),
                                        ),
                                        if (isBest)
                                          const Text(
                                            'BEST',
                                            style: TextStyle(
                                              color: red,
                                              fontSize: 9,
                                              fontWeight: FontWeight.w900,
                                              letterSpacing: 0.9,
                                            ),
                                          )
                                        else if (c.isDirect)
                                          const Text(
                                            'FAST',
                                            style: TextStyle(
                                              color: success,
                                              fontSize: 9,
                                              fontWeight: FontWeight.w900,
                                              letterSpacing: 0.9,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  Container(width: 1, height: 30, color: Colors.white12),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              sizeText,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w800,
                                                fontSize: 14.5,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Flexible(
                                              child: Text(
                                                audioText,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: Colors.white70,
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: 12.5,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          [
                                            metaText,
                                            if (c.isTorrent && c.seeds > 0) '${c.seeds} seeds',
                                          ].join(' • '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(color: muted, fontSize: 11.5),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: isBest ? red : Colors.white.withValues(alpha: .09),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.download_rounded, color: Colors.white, size: 19),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (hiddenCount > 0 || _showLarger)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextButton.icon(
                  onPressed: () => setState(() => _showLarger = !_showLarger),
                  icon: Icon(_showLarger ? Icons.filter_alt_off_rounded : Icons.expand_more_rounded,
                      size: 16, color: muted),
                  label: Text(
                    _showLarger ? 'Compact English only' : 'More sizes ($hiddenCount)',
                    style: const TextStyle(color: muted, fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _filterPill(String label, {required bool selected, required VoidCallback onTap}) => Material(
        color: selected ? red : Colors.white.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : muted,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      );
}
