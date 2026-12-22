import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  final String mediaType;
  final MediaRequest request;
  final void Function(String, String) onPlay;
  final int? season;
  final int? episode;
  final String? animeQuery;
  final bool compact;

  final String? poster;

  // Store artwork separately from the transfer engine so offline cards can
  // retain the title's identity across app restarts.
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
    final animeQuery = (widget.animeQuery ?? '').trim();
    final isAnime = animeQuery.isNotEmpty;
    if (!isAnime && widget.imdbId.isEmpty) {
      showNfSnack(context, 'Sources are not available for this title yet.');
      return;
    }
    setState(() {
      _loading = true;
      _pending = mode;
    });
    try {
      final path = isAnime
          ? '/searchAnime?query=${Uri.encodeQueryComponent([
              animeQuery,
              if (widget.season != null && widget.episode != null)
                'S${widget.season.toString().padLeft(2, '0')}E${widget.episode.toString().padLeft(2, '0')}',
            ].join(' '))}'
          : widget.episode == null
              ? '/searchMovie?imdb_id=${Uri.encodeQueryComponent(widget.imdbId)}&type=${Uri.encodeQueryComponent(widget.mediaType)}'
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
        await TitleMediaActions.rememberPoster(widget.title, widget.poster);
        if (!mounted) return;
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
    final progress = ValueNotifier<String>('Preparing your stream…');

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
          style: FilledButton.styleFrom(backgroundColor: red, foregroundColor: Colors.white, elevation: 0),
          onPressed: _loading ? null : () => _openOptions(SourceMode.watch),
          icon: watching
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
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

class _SourceSheet extends StatefulWidget {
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

  @override
  State<_SourceSheet> createState() => _SourceSheetState();
}

class _SourceSheetState extends State<_SourceSheet> {
  String _quality = 'Preferred';
  String _audio = 'All';

  static const _qualities = ['Preferred', '2160p/4K', '1080p', '720p', '480p', '420p', '360p', '320p', 'Other'];

  static String _qualityOf(Map<String, dynamic> source) {
    final raw = '${str(source['quality'])} ${str(source['name'] ?? source['title'])}'
        .toLowerCase()
        .replaceAll(RegExp(r'[_ .-]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (RegExp(r'\b(2160p?|4k|uhd)\b').hasMatch(raw)) return '2160p';
    for (final resolution in ['1080', '720', '480', '420', '360', '320']) {
      if (RegExp(r'\b' + resolution + r'p?\b').hasMatch(raw)) return '${resolution}p';
    }
    return 'Other';
  }

  static int _sizeBytes(Map<String, dynamic> source) {
    final rawBytes = source['rawSize'];
    if (rawBytes is num && rawBytes > 0) return rawBytes.toInt();
    final raw = str(source['rawSize']).isNotEmpty
        ? str(source['rawSize'])
        : str(source['size']);
    final match = RegExp(r'([0-9]+(?:\.[0-9]+)?)\s*(TB|GB|MB|KB|B)?',
            caseSensitive: false)
        .firstMatch(raw);
    if (match == null) return 1 << 62;
    final amount = double.tryParse(match.group(1) ?? '');
    if (amount == null) return 1 << 62;
    final unit = (match.group(2) ?? 'MB').toUpperCase();
    final multiplier = switch (unit) {
      'TB' => 1024 * 1024 * 1024 * 1024,
      'GB' => 1024 * 1024 * 1024,
      'MB' => 1024 * 1024,
      'KB' => 1024,
      'B' => 1,
      _ => 1024 * 1024,
    };
    return (amount * multiplier).round();
  }

  static String _audioBucket(Map<String, dynamic> source) {
    final audio = _audioOf(source);
    if (audio == 'Sub' || audio == 'Dub' || audio == 'Dual') return audio;
    return 'Original';
  }

  /// Keep one smallest source per resolution and audio type. This avoids
  /// showing a long list of equivalent encodes while preserving Sub/Dub choices.
  static List<Map<String, dynamic>> _bestSources(
      List<Map<String, dynamic>> sources) {
    final best = <String, Map<String, dynamic>>{};
    for (final source in sources) {
      final key = '${_qualityOf(source)}:${_audioBucket(source)}';
      final previous = best[key];
      final sourceSeeds = int.tryParse(str(source['seeds'])) ?? 0;
      final previousSeeds = previous == null ? -1 : (int.tryParse(str(previous['seeds'])) ?? 0);
      if (previous == null ||
          sourceSeeds > previousSeeds ||
          (sourceSeeds == previousSeeds && _sizeBytes(source) < _sizeBytes(previous))) {
        best[key] = source;
      }
    }
    return best.values.toList()
      ..sort((a, b) {
        const order = {'2160p': 0, '1080p': 1, '720p': 2, '480p': 3, '420p': 4, '360p': 5, '320p': 6, 'Other': 7};
        final qualityOrder = (order[_qualityOf(a)] ?? 4)
            .compareTo(order[_qualityOf(b)] ?? 4);
        if (qualityOrder != 0) return qualityOrder;
        final seedOrder = (int.tryParse(str(b['seeds'])) ?? 0)
            .compareTo(int.tryParse(str(a['seeds'])) ?? 0);
        if (seedOrder != 0) return seedOrder;
        return _sizeBytes(a).compareTo(_sizeBytes(b));
      });
  }

  static String _audioOf(Map<String, dynamic> source) {
    final name = str(source['name'] ?? source['title']).toLowerCase();
    final raw = str(source['audio']).toLowerCase();
    if (raw.contains('dual') || name.contains('dual audio') || name.contains('dual-audio')) return 'Dual';
    if (raw.contains('dub') || source['isDub'] == true || RegExp(r'\b(dub|dubbed|eng dub)\b').hasMatch(name)) return 'Dub';
    if (raw.contains('sub') || RegExp(r'\b(sub|subbed|eng sub|softsub)\b').hasMatch(name)) return 'Sub';
    return 'Original';
  }

  @override
  Widget build(BuildContext context) {
    final watch = widget.mode == SourceMode.watch;
    final hasAnimeAudio = widget.sources.any((s) {
      final audio = _audioOf(s);
      return audio == 'Sub' || audio == 'Dub' || audio == 'Dual';
    });
    final filtered = _bestSources(widget.sources.where((source) {
      final quality = _qualityOf(source);
      final qualityMatches = _quality == 'Preferred'
          ? const {'2160p', '1080p', '720p', '480p', '420p', '360p', '320p'}.contains(quality)
          : _quality == '2160p/4K'
              ? quality == '2160p'
              : (_quality == 'Other' ? quality == 'Other' : quality == _quality);
      final audio = _audioOf(source);
      final audioMatches = _audio == 'All' ||
          (_audio == 'Sub' && (audio == 'Sub' || audio == 'Dual')) ||
          (_audio == 'Dub' && (audio == 'Dub' || audio == 'Dual'));
      return qualityMatches && audioMatches;
    }).toList());

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(
              watch ? 'Choose a source, quality and audio' : 'Choose a source to download',
              style: const TextStyle(color: muted, fontSize: 14),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 7,
              runSpacing: 6,
              children: _qualities.map((q) => ChoiceChip(
                label: Text(q),
                selected: _quality == q,
                onSelected: (_) => setState(() => _quality = q),
                selectedColor: red.withValues(alpha: .28),
                backgroundColor: panelHigh,
                labelStyle: TextStyle(color: _quality == q ? Colors.white : muted, fontWeight: FontWeight.w700),
                side: BorderSide(color: _quality == q ? red : Colors.white12),
              )).toList(),
            ),
          ),
          if (hasAnimeAudio) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 7,
                children: ['All', 'Sub', 'Dub'].map((a) => ChoiceChip(
                  label: Text(a == 'All' ? 'All audio' : a == 'Sub' ? 'Subbed' : 'Dubbed'),
                  selected: _audio == a,
                  onSelected: (_) => setState(() => _audio = a),
                  selectedColor: red.withValues(alpha: .28),
                  backgroundColor: panelHigh,
                  labelStyle: TextStyle(color: _audio == a ? Colors.white : muted, fontWeight: FontWeight.w700),
                  side: BorderSide(color: _audio == a ? red : Colors.white12),
                )).toList(),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Flexible(
            child: filtered.isEmpty
                ? const Center(child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('No sources match these filters.', style: TextStyle(color: muted)),
                  ))
                : ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final source = filtered[index];
                      final name = str(source['name'] ?? source['title']).isEmpty ? 'Media source' : str(source['name'] ?? source['title']);
                      final quality = str(source['quality']).isEmpty ? 'Other' : str(source['quality']);
                      final size = str(source['size']);
                      final seeds = str(source['seeds']);
                      final audio = _audioOf(source);
                      final audioLabel = audio == 'Sub' ? 'Subbed' : audio == 'Dub' ? 'Dubbed' : audio == 'Dual' ? 'Dual audio' : audio == 'Original' ? 'Original audio' : audio;
                      return Material(
                        color: panelHigh,
                        borderRadius: BorderRadius.circular(16),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => watch ? widget.onWatch(source) : widget.onDownload(source),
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
                                    [audioLabel, if (size.isNotEmpty) size, if (seeds.isNotEmpty) '$seeds seeders'].join(' • '),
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
                                onPressed: () => watch ? widget.onDownload(source) : widget.onWatch(source),
                                icon: Icon(watch ? Icons.download_rounded : Icons.play_circle_outline_rounded, color: Colors.white70),
                              ),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
