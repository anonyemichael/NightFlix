import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../backend/api.dart';
import '../theme.dart';
import '../widgets/common.dart';

class DownloadsScreen extends StatefulWidget {
  final ApiRequest request;
  final bool enabled;

  /// True while this tab is the visible one; polling only runs then.
  final bool active;
  final VoidCallback onBrowse;

  const DownloadsScreen({
    super.key,
    required this.request,
    required this.enabled,
    required this.active,
    required this.onBrowse,
  });

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  static const _snapshotKey = 'nightflix_downloads_snapshot_v1';
  static const filters = ['all', 'active', 'done', 'failed'];

  Timer? _timer;
  List<Map<String, dynamic>> _items = [];
  Map<String, dynamic> _stats = {};
  String _filter = 'all';
  bool _loaded = false;
  bool _offline = false;
  bool _refreshInFlight = false;

  bool get _shouldPoll => widget.enabled && widget.active;

  @override
  void initState() {
    super.initState();
    _restoreSnapshot();
    if (_shouldPoll) _startPolling();
  }

  Future<void> _restoreSnapshot() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_snapshotKey);
      if (raw == null || raw.isEmpty) return;
      final snapshot = jsonDecode(raw);
      if (snapshot is! Map) return;
      final cachedItems = asMaps(snapshot['downloads']);
      final cachedStats = snapshot['stats'] is Map
          ? Map<String, dynamic>.from(snapshot['stats'] as Map)
          : <String, dynamic>{};
      if (!mounted || _items.isNotEmpty) return;
      setState(() {
        _items = cachedItems;
        _stats = cachedStats;
        _loaded = true;
        _offline = true;
      });
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant DownloadsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasPolling = oldWidget.enabled && oldWidget.active;
    if (_shouldPoll && !wasPolling) {
      _startPolling();
    } else if (!_shouldPoll && wasPolling) {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startPolling() {
    _timer?.cancel();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
  }

  Future<void> _refresh() async {
    if (_refreshInFlight) return;
    _refreshInFlight = true;
    try {
      final result = await widget.request('/downloads');
      if (!mounted) return;
      setState(() {
        _items = asMaps(result['downloads']);
        _stats = result['stats'] is Map ? Map<String, dynamic>.from(result['stats'] as Map) : <String, dynamic>{};
        _loaded = true;
        _offline = false;
      });
      unawaited(_saveSnapshot());
    } catch (_) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _offline = true;
        });
      }
    } finally {
      _refreshInFlight = false;
    }
  }

  Future<void> _saveSnapshot() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_snapshotKey, jsonEncode({
        'downloads': _items,
        'stats': _stats,
      }));
    } catch (_) {}
  }

  Future<void> _act(String path, Map<String, dynamic> body) async {
    try {
      final result = await widget.request(path, body: body);
      if (result['status'] == 'error' || result['detail'] != null) {
        if (mounted) {
          showNfSnack(
            context,
            str(result['message']).isNotEmpty ? str(result['message']) : 'The download action failed.',
          );
        }
        return;
      }
      if (path == '/downloads/export' && mounted) {
        showNfSnack(context, 'Video exported to your selected folder.');
      }
      await _refresh();
    } catch (_) {
      if (mounted) {
        showNfSnack(
          context,
          path == '/downloads/export'
              ? 'Export failed. Choose an export folder in Settings and try again.'
              : 'That action could not be completed. Please try again.',
        );
      }
    }
  }

  Future<void> _play(Map<String, dynamic> item) async {
    try {
      final result = await widget.request('/open_player', body: {'gid': item['gid'], 'name': item['name']});
      if (result['status'] != 'success' && mounted) {
        showNfSnack(
          context,
          str(result['message']).isEmpty ? 'This video is not ready to play yet.' : str(result['message']),
        );
      }
    } catch (_) {
      if (mounted) showNfSnack(context, 'Could not open the video. Try again in a moment.');
    }
  }

  Future<void> _remove(Map<String, dynamic> item, {required bool deleteFile}) async {
    if (deleteFile) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: panelHigh,
          title: const Text('Delete this download?'),
          content: const Text('This removes the task and downloaded file from your device.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    await _act('/cancel', {'gid': str(item['gid']), 'delete_files': deleteFile});
  }

  bool _isDone(Map<String, dynamic> d) => str(d['status']) == 'complete';
  bool _isFailed(Map<String, dynamic> d) => str(d['status']) == 'error';

  List<Map<String, dynamic>> get _visible {
    switch (_filter) {
      case 'active':
        return _items.where((d) => !_isDone(d) && !_isFailed(d)).toList();
      case 'done':
        return _items.where(_isDone).toList();
      case 'failed':
        return _items.where(_isFailed).toList();
      default:
        return _items;
    }
  }

  int _count(String filter) {
    switch (filter) {
      case 'active':
        return _items.where((d) => !_isDone(d) && !_isFailed(d)).length;
      case 'done':
        return _items.where(_isDone).length;
      case 'failed':
        return _items.where(_isFailed).length;
      default:
        return _items.length;
    }
  }

  String _filterLabel(String filter) {
    const names = {'all': 'All', 'active': 'Active', 'done': 'Completed', 'failed': 'Failed'};
    final count = _count(filter);
    return count == 0 ? names[filter]! : '${names[filter]} · $count';
  }

  @override
  Widget build(BuildContext context) {
    final activeCount = (_stats['active'] as num?)?.toInt() ?? 0;
    final speed = (_stats['downloadSpeed'] as num?)?.toInt() ?? 0;
    final totalBytes = _items.fold<int>(0, (sum, d) => sum + ((d['completedBytes'] as num?)?.toInt() ?? 0));
    final visible = _visible;
    final hasMultipleBuckets =
        [_count('active'), _count('done'), _count('failed')].where((n) => n > 0).length > 1;
    final showFilters = _items.isNotEmpty && (hasMultipleBuckets || _items.length >= 4);
    if (!showFilters && _filter != 'all') _filter = 'all';

    return RefreshIndicator(
      color: red,
      backgroundColor: panel,
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
        slivers: [
          SliverToBoxAdapter(
            child: PageHeader(
              title: 'Downloads',
              subtitle: _items.isEmpty
                  ? 'Your offline library'
                  : '${_items.length} ${_items.length == 1 ? 'item' : 'items'}'
                      '${totalBytes > 0 ? ' • ${formatBytes(totalBytes)}' : ''}',
              actions: [
                if (activeCount > 0) ...[
                  IconButton(
                    tooltip: 'Pause all',
                    onPressed: () => _act('/downloads/pause_all', {}),
                    icon: const Icon(Icons.pause_rounded, color: Colors.white, size: 22),
                  ),
                  IconButton(
                    tooltip: 'Resume all',
                    onPressed: () => _act('/downloads/resume_all', {}),
                    icon: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 24),
                  ),
                ],
                PopupMenuButton<String>(
                  tooltip: 'More',
                  color: panelHigh,
                  icon: const Icon(Icons.more_vert_rounded, color: Colors.white70),
                  onSelected: (value) {
                    if (value == 'folder') _act('/downloads/open_folder', {});
                    if (value == 'clear') _act('/downloads/clear', {});
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'folder', child: Text('Open downloads folder')),
                    PopupMenuItem(value: 'clear', child: Text('Clear finished tasks')),
                  ],
                ),
              ],
            ),
          ),

          // ── Live transfer banner ONLY when something is actively downloading ──
          if (activeCount > 0)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    gradient: const LinearGradient(
                      colors: [Color(0xFF281D45), Color(0xFF161522)],
                    ),
                    border: Border.all(color: red.withValues(alpha: .35)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: red.withValues(alpha: .22),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.downloading_rounded, color: redSoft, size: 19),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$activeCount downloading now',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13.5),
                            ),
                            Text(
                              speed > 0 ? formatSpeed(speed) : 'Connecting…',
                              style: const TextStyle(color: redSoft, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () => _act('/downloads/pause_all', {}),
                        child: const Text('Pause all', style: TextStyle(fontSize: 12.5)),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          if (_offline)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: red.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: red.withValues(alpha: .35)),
                  ),
                  child: const Row(children: [
                    Icon(Icons.wifi_off_rounded, color: redSoft, size: 18),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                         'Engine unavailable. Pull down to retry. Saved videos still work offline.',
                        style: TextStyle(color: Colors.white, fontSize: 13),
                      ),
                    ),
                  ]),
                ),
              ),
            ),

          if (showFilters) ...[
            SliverToBoxAdapter(
              child: ChipStrip(
                values: filters,
                selected: _filter,
                labelOf: _filterLabel,
                onSelected: (v) => setState(() => _filter = v),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
          ] else
            const SliverToBoxAdapter(child: SizedBox(height: 4)),

          if (!_loaded && widget.enabled)
            SliverList.builder(
              itemCount: 4,
              itemBuilder: (_, _) => const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: ShimmerBox(height: 112, radius: 18),
              ),
            )
          else if (_items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.download_for_offline_outlined,
                title: 'No downloads yet',
                message: 'Tap Download on any title to save it for offline viewing.',
                actionLabel: 'Browse titles',
                actionIcon: Icons.travel_explore_rounded,
                onAction: widget.onBrowse,
              ),
            )
          else if (visible.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.filter_list_off_rounded,
                title: 'Nothing here',
                message: 'Switch filters to view your other downloads.',
              ),
            )
          else
            SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: _DownloadCard(
                  item: visible[i],
                  onPlay: _play,
                  onAction: _act,
                  onRemove: _remove,
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}

/// Cleans raw torrent/file names into neat human-readable movie/episode titles.
({String title, String? quality, String? format}) _cleanDownloadMeta(String rawName) {
  var s = rawName.trim();
  String? ext;
  final extMatch = RegExp(r'\.(mkv|mp4|webm|avi|m4v|mov|ts)$', caseSensitive: false).firstMatch(s);
  if (extMatch != null) {
    ext = extMatch.group(1)!.toUpperCase();
    s = s.substring(0, extMatch.start);
  }
  String? quality;
  final qMatch = RegExp(r'\b(2160p|4k|1080p|720p|480p|360p)\b', caseSensitive: false).firstMatch(s);
  if (qMatch != null) {
    final q = qMatch.group(1)!.toLowerCase();
    quality = q == '2160p' || q == '4k' ? '4K' : q;
  }
  // Cut release tags once technical markers start.
  s = s.replaceAll(RegExp(r'\[[^\]]*\]'), ' ');
  s = s.replaceAll(RegExp(r'[._]+'), ' ');
  s = s.replaceFirst(
    RegExp(
      r'\s+\b(2160p|1080p|720p|480p|360p|4k|web[\s-]?dl|webrip|bluray|brrip|bdrip|hdrip|dvdscr|hdtc|camrip|x264|x265|hevc|h[\s]?264|h[\s]?265|aac|ac3|ddp|dts|yify|yts|bone|psa|rarbg|eztv|multi)\b.*$',
      caseSensitive: false,
    ),
    '',
  );
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.isEmpty) s = rawName.replaceAll(RegExp(r'\.(mkv|mp4|webm|avi|m4v|mov|ts)$', caseSensitive: false), '').trim();
  return (title: s.isEmpty ? 'Download' : s, quality: quality, format: ext);
}

class _DownloadArtwork extends StatelessWidget {
  final String rawName;
  final String cleanTitle;
  const _DownloadArtwork({required this.rawName, required this.cleanTitle});

  Future<String> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final direct = prefs.getString('nightflix_art_$rawName');
    if (direct != null && direct.isNotEmpty) return direct;
    final byClean = prefs.getString('nightflix_art_$cleanTitle');
    if (byClean != null && byClean.isNotEmpty) return byClean;
    // Also check case-insensitive key match against stripped title.
    final target = cleanTitle.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    if (target.isNotEmpty) {
      for (final key in prefs.getKeys()) {
        if (!key.startsWith('nightflix_art_')) continue;
        final stored = key.substring('nightflix_art_'.length).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
        if (stored == target || (stored.length >= 5 && target.startsWith(stored))) {
          final val = prefs.getString(key) ?? '';
          if (val.isNotEmpty) return val;
        }
      }
    }
    return '';
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
        future: _load(),
        builder: (context, snapshot) {
          final url = snapshot.data ?? '';
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 68,
              height: 96,
              child: url.isNotEmpty
                  ? NfImage(url, cacheWidth: 220)
                  : DecoratedBox(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF2B1F4C), Color(0xFF171524)],
                        ),
                      ),
                      child: Center(
                        child: Icon(
                          Icons.movie_rounded,
                          color: redSoft.withValues(alpha: .55),
                          size: 28,
                        ),
                      ),
                    ),
            ),
          );
        },
      );
}

class _DownloadCard extends StatelessWidget {
  final Map<String, dynamic> item;
  final Future<void> Function(Map<String, dynamic>) onPlay;
  final Future<void> Function(String, Map<String, dynamic>) onAction;
  final Future<void> Function(Map<String, dynamic>, {required bool deleteFile}) onRemove;

  const _DownloadCard({
    required this.item,
    required this.onPlay,
    required this.onAction,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final rawName = str(item['name']).isEmpty ? 'Download' : str(item['name']);
    final meta = _cleanDownloadMeta(rawName);
    final status = str(item['status']).isEmpty ? 'unknown' : str(item['status']);
    final pct = ((item['pct'] as num?) ?? 0).toDouble().clamp(0.0, 100.0).toDouble();
    final gid = str(item['gid']);
    final total = (item['totalBytes'] as num?)?.toInt() ?? 0;
    final done = (item['completedBytes'] as num?)?.toInt() ?? 0;
    final rate = (item['downloadSpeed'] as num?)?.toInt() ?? 0;
    final eta = (item['etaSeconds'] as num?)?.toInt() ?? -1;

    final complete = status == 'complete';
    final failed = status == 'error';
    final paused = status == 'paused';
    final retrying = status == 'retrying';
    final running = status == 'downloading' || status == 'connecting' || status == 'queued' || retrying;
    final canWatchNow = !complete && item['canPlayWhileDownloading'] == true;

    final Color statusColor = complete
        ? success
        : failed
            ? const Color(0xFFFF6B73)
            : paused
                ? gold
                : redSoft;

    final String statusText = complete
        ? 'Downloaded'
        : failed
            ? 'Failed'
            : paused
                ? 'Paused'
                : retrying
                    ? 'Retrying'
                    : status == 'queued'
                        ? 'Queued'
                        : status == 'connecting'
                            ? 'Connecting…'
                            : '${pct.toStringAsFixed(0)}%';

    final subtitleParts = <String>[
      if (meta.quality != null) meta.quality!,
      if (complete && total > 0) formatBytes(total),
      if (complete && meta.format != null) meta.format!,
      if (!complete && total > 0) '${formatBytes(done)} / ${formatBytes(total)}',
      if (!complete && rate > 0) formatSpeed(rate),
      if (!complete && eta > 0) '${formatEta(eta)} left',
    ];

    return Container(
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: failed
              ? const Color(0xFFFF6B73).withValues(alpha: .32)
              : complete
                  ? Colors.white.withValues(alpha: .07)
                  : red.withValues(alpha: .28),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: (complete || canWatchNow) ? () => onPlay(item) : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _DownloadArtwork(rawName: rawName, cleanTitle: meta.title),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        meta.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 5),
                      if (subtitleParts.isNotEmpty)
                        Text(
                          subtitleParts.join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w500),
                        ),
                      if (!complete) ...[
                        const SizedBox(height: 9),
                        Row(
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(99),
                                child: LinearProgressIndicator(
                                  value: failed ? 0 : (pct / 100),
                                  minHeight: 3.5,
                                  backgroundColor: Colors.white12,
                                  color: statusColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              statusText,
                              style: TextStyle(
                                color: statusColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        if (failed && str(item['error']).isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            str(item['error']),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xFFFF8F95), fontSize: 11),
                          ),
                        ],
                      ] else ...[
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            const Icon(Icons.check_circle_rounded, color: success, size: 14),
                            const SizedBox(width: 5),
                            const Text(
                              'Ready offline',
                              style: TextStyle(color: success, fontSize: 11.5, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                if (complete || canWatchNow)
                  IconButton(
                    tooltip: 'Play',
                    onPressed: () => onPlay(item),
                    icon: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                    style: IconButton.styleFrom(
                      backgroundColor: complete ? red : red.withValues(alpha: .2),
                      minimumSize: const Size(38, 38),
                      shape: const CircleBorder(),
                    ),
                  )
                else if (failed)
                  IconButton(
                    tooltip: 'Retry',
                    onPressed: () => onAction('/downloads/retry', {'gid': gid}),
                    icon: const Icon(Icons.refresh_rounded, color: Colors.white, size: 20),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white12,
                      minimumSize: const Size(38, 38),
                      shape: const CircleBorder(),
                    ),
                  )
                else if (item['canPause'] != false && (paused || running))
                  IconButton(
                    tooltip: paused ? 'Resume' : 'Pause',
                    onPressed: () => onAction(paused ? '/downloads/resume' : '/downloads/pause', {'gid': gid}),
                    icon: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, color: Colors.white, size: 21),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white10,
                      minimumSize: const Size(38, 38),
                      shape: const CircleBorder(),
                    ),
                  ),
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  tooltip: 'More actions',
                  color: panelHigh,
                  icon: const Icon(Icons.more_vert_rounded, color: Colors.white54, size: 20),
                  onSelected: (value) {
                    if (value == 'remove') onRemove(item, deleteFile: false);
                    if (value == 'delete') onRemove(item, deleteFile: true);
                    if (value == 'retry') onAction('/downloads/retry', {'gid': gid});
                    if (value == 'export') onAction('/downloads/export', {'gid': gid, 'name': item['name']});
                  },
                  itemBuilder: (_) => [
                    if (failed) const PopupMenuItem(value: 'retry', child: Text('Retry')),
                    if (complete && ['file', 'direct', 'torrent'].contains(item['kind']))
                      const PopupMenuItem(value: 'export', child: Text('Export to folder')),
                    const PopupMenuItem(value: 'remove', child: Text('Remove from list')),
                    const PopupMenuItem(value: 'delete', child: Text('Delete file')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
