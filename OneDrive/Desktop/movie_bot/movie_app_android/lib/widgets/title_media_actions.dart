import 'dart:async';

import 'package:flutter/material.dart';

import '../backend/api.dart';
import '../theme.dart';
import 'common.dart';

typedef MediaRequest = Future<Map<String, dynamic>> Function(String, {Map<String, dynamic>? body});

enum SourceMode { watch, download }

/// Watch / Download buttons for a title or episode. Both open the same source
/// picker (quality, audio and seeders from the backend); the chosen button only
/// decides which action a tap on a source performs.
class TitleMediaActions extends StatefulWidget {
  final String title;
  final String imdbId;
  final MediaRequest request;
  final void Function(String, String) onPlay;
  final int? season;
  final int? episode;
  final bool compact;

  const TitleMediaActions({
    super.key,
    required this.title,
    required this.imdbId,
    required this.request,
    required this.onPlay,
    this.season,
    this.episode,
    this.compact = false,
  });

  @override
  State<TitleMediaActions> createState() => _TitleMediaActionsState();
}

class _TitleMediaActionsState extends State<TitleMediaActions> {
  bool _loading = false;
  SourceMode? _pending;

  Future<void> _openOptions(SourceMode mode) async {
    if (_loading) return;
    if (widget.imdbId.isEmpty) {
      showNfSnack(context, 'Sources are not available for this title yet.');
      return;
    }
    setState(() {
      _loading = true;
      _pending = mode;
    });
    try {
      final path = widget.episode == null
          ? '/searchMovie?imdb_id=${Uri.encodeQueryComponent(widget.imdbId)}&type=movie'
          : '/episodeSources?imdb_id=${Uri.encodeQueryComponent(widget.imdbId)}'
              '&season=${widget.season}&episode=${widget.episode}';
      final result = await widget.request(path).timeout(const Duration(seconds: 25));
      final sources = asMaps(result['torrents']);
      if (!mounted) return;
      setState(() => _loading = false);
      if (sources.isEmpty) {
        showNfSnack(context, 'No sources found for this title right now. Try again later.');
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .82),
        builder: (sheetContext) => _SourceSheet(
          title: widget.title,
          mode: mode,
          sources: sources,
          onWatch: (s) {
            Navigator.pop(sheetContext);
            _watch(s);
          },
          onDownload: (s) {
            Navigator.pop(sheetContext);
            _download(s);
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

  Future<void> _download(Map<String, dynamic> source) async {
    try {
      final magnet = str(source['magnet']).isNotEmpty ? str(source['magnet']) : str(source['url']);
      final result = await widget.request('/download', body: {
        'magnet': magnet,
        'fileIdx': source['fileIdx'],
        'name': widget.title,
      });
      if (!mounted) return;
      if (result['status'] == 'success') {
        showNfSnack(context, 'Added to Downloads.');
      } else {
        showNfSnack(context, str(result['message']).isEmpty ? 'Download could not be queued.' : str(result['message']));
      }
    } catch (_) {
      if (mounted) showNfSnack(context, 'Download could not be queued. Please try again.');
    }
  }

  Future<void> _watch(Map<String, dynamic> source) async {
    final magnetAddress = str(source['magnet']);
    final sourceAddress = magnetAddress.isNotEmpty ? magnetAddress : str(source['url']);
    final isDirectUrl = sourceAddress.startsWith('http://') || sourceAddress.startsWith('https://');
    // The backend treats direct HTTP media URLs differently from torrent magnets.
    final body = {
      if (isDirectUrl) 'url': sourceAddress else 'magnet': sourceAddress,
      'fileIdx': source['fileIdx'],
      'name': widget.title,
    };
    var cancelled = false;
    var dialogVisible = true;
    String? streamId;

    Future<void> cancelStream() async {
      final id = streamId;
      if (id == null || id.isEmpty) return;
      try {
        await widget.request('/cancel_stream', body: {'streamId': id})
            .timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    final progress = ValueNotifier<String>('Adding source to the torrent engine…');

    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: AlertDialog(
          backgroundColor: panelHigh,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          content: ValueListenableBuilder<String>(
            valueListenable: progress,
            builder: (_, message, __) => Row(children: [
              const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
              const SizedBox(width: 18),
              Expanded(
                child: Text(message, style: const TextStyle(color: Colors.white, fontSize: 14)),
              ),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () {
                cancelled = true;
                dialogVisible = false;
                Navigator.pop(dialogContext);
                unawaited(cancelStream());
              },
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    ));

    void closeDialog() {
      if (dialogVisible && mounted) {
        dialogVisible = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    try {
      // Keep a single bounded startup window; the previous loop could spend
      // 90 x 30 seconds waiting on repeated requests.
      final deadline = DateTime.now().add(const Duration(seconds: 90));
      var result = await widget.request('/prepare_stream', body: body)
          .timeout(const Duration(seconds: 15));
      final firstStreamId = str(result['streamId']);
      if (firstStreamId.isNotEmpty) streamId = firstStreamId;
      if (cancelled) { await cancelStream(); return; }
      var polls = 0;
      while (!cancelled && result['status'] == 'buffering' && DateTime.now().isBefore(deadline)) {
        final message = str(result['message']);
        final bytes = (result['bufferedBytes'] as num?)?.toInt() ?? 0;
        final total = (result['totalBytes'] as num?)?.toInt() ?? 0;
        final speed = str(result['speed']);
        final peers = result['seeds'];
        final details = <String>[
          if (message.isNotEmpty) message,
          if (bytes > 0) '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB buffered',
          if (speed.isNotEmpty) speed,
          if (peers != null) '$peers peers',
          if (total > 0) 'of ${(total / (1024 * 1024)).toStringAsFixed(0)} MB',
        ];
        progress.value = details.isEmpty ? 'Preparing your stream…' : details.join(' • ');
        await Future<void>.delayed(Duration(milliseconds: polls < 8 ? 650 : 1100));
        if (cancelled || !mounted) break;
        result = await widget.request('/prepare_stream', body: body)
            .timeout(const Duration(seconds: 10));
        final returnedStreamId = str(result['streamId']);
        if (returnedStreamId.isNotEmpty) streamId = returnedStreamId;
        if (cancelled) { await cancelStream(); break; }
        polls++;
      }
      if (cancelled || !mounted) return;
      closeDialog();
      if (result['status'] == 'ready' && str(result['streamUrl']).isNotEmpty) {
        widget.onPlay(str(result['streamUrl']), widget.title);
      } else {
        if (result['status'] == 'error') await cancelStream();
        final message = str(result['message']);
        showNfSnack(
          context,
          message.isNotEmpty
              ? message
              : result['status'] == 'buffering'
                  ? 'This source is taking too long to start. Try another source.'
                  : 'The stream did not start. Try another source.',
        );
      }
    } on TimeoutException {
      if (!mounted || cancelled) return;
      closeDialog();
      await cancelStream();
      showNfSnack(context, 'The source took too long to respond. Try another source.');
    } catch (_) {
      if (!mounted || cancelled) return;
      closeDialog();
      await cancelStream();
      showNfSnack(context, 'Could not start playback. Try another source.');
    } finally {
      progress.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return IconButton(
        tooltip: 'Watch or download episode',
        onPressed: _loading ? null : () => _openOptions(SourceMode.watch),
        icon: _loading
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.play_circle_outline_rounded, color: Colors.white, size: 28),
      );
    }
    final watching = _loading && _pending == SourceMode.watch;
    final downloading = _loading && _pending == SourceMode.download;
    return Row(children: [
      Expanded(
        flex: 5,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
          onPressed: _loading ? null : () => _openOptions(SourceMode.watch),
          icon: watching
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
              : const Icon(Icons.play_arrow_rounded, size: 26),
          label: Text(watching ? 'Finding sources…' : 'Watch'),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        flex: 4,
        child: OutlinedButton.icon(
          onPressed: _loading ? null : () => _openOptions(SourceMode.download),
          icon: downloading
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.download_rounded),
          label: Text(downloading ? 'Finding…' : 'Download'),
        ),
      ),
    ]);
  }
}

class _SourceSheet extends StatelessWidget {
  final String title;
  final SourceMode mode;
  final List<Map<String, dynamic>> sources;
  final void Function(Map<String, dynamic>) onWatch;
  final void Function(Map<String, dynamic>) onDownload;

  const _SourceSheet({
    required this.title,
    required this.mode,
    required this.sources,
    required this.onWatch,
    required this.onDownload,
  });

  static String audioOf(String name, Map<String, dynamic> source) {
    final lower = name.toLowerCase();
    if (lower.contains('dual audio') || lower.contains('dual-audio') || lower.contains('multi audio')) return 'Dual audio';
    if (lower.contains('dubbed') || lower.contains('english dub') || lower.contains('eng dub')) return 'Dub';
    if (lower.contains('subbed') || lower.contains('english sub') || lower.contains('eng sub') || lower.contains('softsub') || lower.contains('multi subs')) return 'Sub';
    final audio = str(source['audio']);
    return audio.isEmpty ? 'Original audio' : audio;
  }

  @override
  Widget build(BuildContext context) {
    final shown = sources.take(30).toList();
    final watch = mode == SourceMode.watch;
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Text(
            watch ? 'Tap a source to start watching' : 'Tap a source to download it',
            style: const TextStyle(color: muted, fontSize: 14),
          ),
        ),
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            itemCount: shown.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, index) {
              final source = shown[index];
              final name = str(source['name'] ?? source['title']).isEmpty ? 'Media source' : str(source['name'] ?? source['title']);
              final quality = str(source['quality']).isEmpty ? 'Unknown' : str(source['quality']);
              final size = str(source['size']);
              final seeds = str(source['seeds']);
              final audio = audioOf(name, source);
              return Material(
                color: panelHigh,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => watch ? onWatch(source) : onDownload(source),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                    child: Row(children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(color: red.withValues(alpha: .18), borderRadius: BorderRadius.circular(10)),
                        child: Text(quality,
                            style: const TextStyle(color: redSoft, fontWeight: FontWeight.w900, fontSize: 13)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(
                            [audio, if (size.isNotEmpty) size, if (seeds.isNotEmpty) '$seeds seeders'].join(' • '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                          const SizedBox(height: 3),
                          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: muted, fontSize: 12)),
                        ]),
                      ),
                      IconButton(
                        tooltip: watch ? 'Download instead' : 'Watch instead',
                        onPressed: () => watch ? onDownload(source) : onWatch(source),
                        icon: Icon(watch ? Icons.download_rounded : Icons.play_circle_outline_rounded, color: Colors.white70),
                      ),
                    ]),
                  ),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }
}
