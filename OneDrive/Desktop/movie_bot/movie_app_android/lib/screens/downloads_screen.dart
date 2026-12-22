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
    } catch (_) {
      // A damaged snapshot must not prevent the live downloads list loading.
    }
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
    // A slow request must not overlap the next polling tick and allow an older
    // response to overwrite newer download state.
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
      // Persist the snapshot without holding the polling lock. Disk storage
      // must not delay the next refresh after the network response has arrived.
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
    } catch (_) {
      // The live download list remains usable if snapshot storage is full.
    }
  }

  Future<void> _act(String path, Map<String, dynamic> body) async {
    try {
      final result = await widget.request(path, body: body);
      if (result['status'] == 'error' || result['detail'] != null) {
        if (mounted) showNfSnack(context, str(result['message']).isNotEmpty
            ? str(result['message']) : 'The download action failed.');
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
        showNfSnack(context, str(result['message']).isEmpty ? 'This video is not ready to play yet.' : str(result['message']));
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
          content: const Text('The task and the downloaded file will be removed from this device.'),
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
    final engine = _stats['engineOnline'] == true;
    final visible = _visible;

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
                  : _items.length.toString() + (_items.length == 1 ? ' title' : ' titles') + ' in your library',
              actions: [
                IconButton(
                  tooltip: 'Pause all',
                  onPressed: _items.isEmpty ? null : () => _act('/downloads/pause_all', {}),
                  icon: const Icon(Icons.pause_circle_outline_rounded, color: Colors.white, size: 24),
                ),
                IconButton(
                  tooltip: 'Resume all',
                  onPressed: _items.isEmpty ? null : () => _act('/downloads/resume_all', {}),
                  icon: const Icon(Icons.play_circle_outline_rounded, color: Colors.white, size: 24),
                ),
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
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF30204F), Color(0xFF21182F), Color(0xFF12121C)],
                  ),
                  border: Border.all(color: red.withValues(alpha: .38)),
                  boxShadow: [
                    BoxShadow(color: red.withValues(alpha: .10), blurRadius: 24, offset: const Offset(0, 10)),
                  ],
                ),
                child: Row(children: [
                  Expanded(child: _Metric(icon: Icons.downloading_rounded, label: 'Active', value: '$activeCount')),
                  Container(width: 1, height: 48, color: Colors.white12),
                  Expanded(child: _Metric(icon: Icons.speed_rounded, label: 'Speed', value: formatSpeed(speed))),
                  Container(width: 1, height: 48, color: Colors.white12),
                  Expanded(
                    child: _Metric(
                      icon: Icons.memory_rounded,
                      label: 'Engine',
                      value: engine ? 'Ready' : 'Offline',
                      valueColor: engine ? success : redSoft,
                    ),
                  ),
                ]),
              ),
            ),
          ),
          if (_offline)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: red.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: red.withValues(alpha: .4)),
                  ),
                  child: const Row(children: [
                    Icon(Icons.wifi_off_rounded, color: redSoft, size: 20),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Cannot reach the download engine. Pull down to retry.',
                        style: TextStyle(color: Colors.white, fontSize: 14),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          if (_items.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: ChipStrip(
                  values: filters,
                  selected: _filter,
                  labelOf: _filterLabel,
                  onSelected: (v) => setState(() => _filter = v),
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 14)),
          if (!_loaded && widget.enabled)
            SliverList.builder(
              itemCount: 4,
              itemBuilder: (_, __) => const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: ShimmerBox(height: 178, radius: 22),
              ),
            )
          else if (_items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.download_for_offline_outlined,
                title: 'No downloads yet',
                message: 'Open any title, tap Download and pick a source. Progress and finished files show up here.',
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
                title: 'Nothing in this view',
                message: 'Switch to another filter to see the rest of your downloads.',
              ),
            )
          else
            SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: _DownloadCard(
                  item: visible[i],
                  onPlay: _play,
                  onAction: _act,
                  onRemove: _remove,
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 18)),
        ],
      ),
    );
  }
}
class _Metric extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color valueColor;

  const _Metric({required this.icon, required this.label, required this.value, this.valueColor = Colors.white});

  @override
  Widget build(BuildContext context) => Column(children: [
        Icon(icon, color: const Color(0xFFB8A4FF), size: 23),
        const SizedBox(height: 6),
        Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: valueColor, fontWeight: FontWeight.w900, fontSize: 17)),
        const SizedBox(height: 2),
        Text(label.toUpperCase(),
            style: const TextStyle(color: Color(0xFFA7A5B8), fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.35)),
      ]);
}

class _DownloadArtwork extends StatelessWidget {
  final String name;
  const _DownloadArtwork(this.name);

  Future<String> _load() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('nightflix_art_$name') ?? '';
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
        future: _load(),
        builder: (context, snapshot) => ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: SizedBox(
            width: 104,
            height: 138,
            child: Stack(
              fit: StackFit.expand,
              children: [
                NfImage(snapshot.data ?? '', cacheWidth: 260),
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white.withValues(alpha: .08)),
                    borderRadius: BorderRadius.circular(15),
                  ),
                ),
              ],
            ),
          ),
        ),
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

    final Color tint = complete ? success : failed ? redSoft : paused ? gold : redSoft;
    final String label = complete
        ? 'Completed'
        : failed
            ? 'Failed'
            : paused
                ? 'Paused'
                : retrying
                    ? 'Retrying'
                    : status == 'queued'
                        ? 'Queued'
                        : status == 'connecting'
                            ? 'Connecting'
                            : 'Downloading';

    final details = <String>[
      if (complete) (total > 0 ? formatBytes(total) : 'Ready to watch')
      else if (total > 0) formatBytes(done) + ' of ' + formatBytes(total),
      if (!complete && rate > 0) formatSpeed(rate),
      if (!complete && eta > 0) formatEta(eta) + ' left',
    ];

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1D1A2B), Color(0xFF171622), Color(0xFF12121C)],
        ),
        borderRadius: BorderRadius.circular(23),
        border: Border.all(color: red.withValues(alpha: .20)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: .22), blurRadius: 18, offset: const Offset(0, 8)),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _DownloadArtwork(str(item['name'])),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      str(item['name']).isEmpty ? 'Download' : str(item['name']),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15, height: 1.25),
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                  tooltip: 'More actions',
                  color: panelHigh,
                  icon: const Icon(Icons.more_vert_rounded, color: Colors.white70, size: 22),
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
                    const PopupMenuItem(value: 'delete', child: Text('Delete file too')),
                  ],
                ),
              ]),
              const SizedBox(height: 10),
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                if (running) ...[
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: Stack(alignment: Alignment.center, children: [
                      SizedBox.expand(
                        child: CircularProgressIndicator(
                          value: pct / 100,
                          strokeWidth: 3.5,
                          color: redSoft,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                      Text(
                        pct.toStringAsFixed(0) + '%',
                        style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 9),
                ],
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: tint.withValues(alpha: .12)),
                  ),
                  child: Text(label, style: TextStyle(color: tint, fontSize: 11.5, fontWeight: FontWeight.w800)),
                ),
              ]),
              if (details.isNotEmpty) ...[
                const SizedBox(height: 9),
                Text(
                  details.join('  •  '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: muted, fontSize: 11.5, height: 1.3),
                ),
              ],
            ]),
          ),
        ]),
        if (!complete) ...[
          const SizedBox(height: 13),
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: LinearProgressIndicator(
              value: failed ? 0 : pct / 100,
              minHeight: 4,
              backgroundColor: Colors.white12,
              color: tint,
            ),
          ),
        ],
        if (failed && str(item['error']).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 9),
            child: Text(str(item['error']), style: const TextStyle(color: redSoft, fontSize: 12)),
          ),
        const SizedBox(height: 10),
        Row(children: [
          if (complete)
            FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(108, 42),
                padding: const EdgeInsets.symmetric(horizontal: 18),
                shape: const StadiumBorder(),
              ),
              onPressed: () => onPlay(item),
              icon: const Icon(Icons.play_arrow_rounded, size: 20),
              label: const Text('Play'),
            )
          else if (canWatchNow)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(112, 42),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: const StadiumBorder(),
                side: BorderSide(color: red.withValues(alpha: .55)),
              ),
              onPressed: () => onPlay(item),
              icon: const Icon(Icons.play_arrow_rounded, size: 19),
              label: const Text('Watch now'),
            ),
          const Spacer(),
          if (failed)
            TextButton.icon(
              onPressed: () => onAction('/downloads/retry', {'gid': gid}),
              icon: const Icon(Icons.refresh_rounded, size: 19),
              label: const Text('Retry'),
            )
          else if (!complete && item['canPause'] != false && (paused || running))
            TextButton.icon(
              onPressed: () => onAction(paused ? '/downloads/resume' : '/downloads/pause', {'gid': gid}),
              icon: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 20),
              label: Text(paused ? 'Resume' : 'Pause'),
            ),
        ]),
      ]),
    );
  }
}
