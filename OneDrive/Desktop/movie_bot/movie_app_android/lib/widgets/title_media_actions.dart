import 'dart:async';
import 'package:flutter/material.dart';

typedef MediaRequest = Future<Map<String, dynamic>> Function(String, {Map<String, dynamic>? body});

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
  bool loading = false;
  List<Map<String, dynamic>> sources = [];

  Future<void> openOptions() async {
    if (loading) return;
    if (widget.imdbId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This title has no IMDb ID for source lookup.')),
      );
      return;
    }
    setState(() => loading = true);
    try {
      final path = widget.episode == null
          ? '/searchMovie?imdb_id=' + Uri.encodeQueryComponent(widget.imdbId) + '&type=movie'
          : '/episodeSources?imdb_id=' + Uri.encodeQueryComponent(widget.imdbId) +
              '&season=' + widget.season.toString() + '&episode=' + widget.episode.toString();
      final result = await widget.request(path);
      sources = List<Map<String, dynamic>>.from(result['torrents'] ?? []);
      if (!mounted) return;
      setState(() => loading = false);
      if (sources.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No source options were returned for this title.')),
        );
        return;
      }
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF11151D),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (sheetContext) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.title, style: const TextStyle(
                  color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800,
                )),
                const SizedBox(height: 5),
                const Text('Choose quality and audio version', style: TextStyle(color: Colors.white60, fontSize: 12)),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: sources.length > 30 ? 30 : sources.length,
                    separatorBuilder: (_, __) => const Divider(color: Colors.white12),
                    itemBuilder: (_, index) {
                      final source = sources[index];
                      final name = (source['name'] ?? source['title'] ?? 'Media source').toString();
                      final quality = (source['quality'] ?? 'Unknown quality').toString();
                      final audio = _audio(name, source);
                      final size = (source['size'] ?? 'Size unknown').toString();
                      final seeds = (source['seeds'] ?? '?').toString();
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(quality + ' • ' + audio, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                        subtitle: Text(name + '\n' + size + ' • ' + seeds + ' seeders',
                          maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white60, fontSize: 11)),
                        trailing: Wrap(
                          spacing: 0,
                          children: [
                            IconButton(
                              tooltip: 'Watch',
                              icon: const Icon(Icons.play_circle_outline, color: Colors.white),
                              onPressed: () async {
                                Navigator.pop(sheetContext);
                                await _watch(source);
                              },
                            ),
                            IconButton(
                              tooltip: 'Download',
                              icon: const Icon(Icons.download, color: Color(0xFFFF626A)),
                              onPressed: () async {
                                Navigator.pop(sheetContext);
                                await _download(source);
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() => loading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not load source options: ' + error.toString())));
      }
    }
  }

  String _audio(String name, Map source) {
    final lower = name.toLowerCase();
    if (lower.contains('dual audio') || lower.contains('dual-audio') || lower.contains('multi audio')) return 'Dual audio';
    if (lower.contains('dubbed') || lower.contains('english dub') || lower.contains('eng dub')) return 'Dub';
    if (lower.contains('subbed') || lower.contains('english sub') || lower.contains('eng sub') || lower.contains('softsub') || lower.contains('multi subs')) return 'Sub';
    return (source['audio'] ?? 'Original audio').toString();
  }

  Future<void> _download(Map source) async {
    try {
      final magnet = (source['magnet'] ?? source['url'] ?? '').toString();
      final result = await widget.request('/download', body: {
        'magnet': magnet,
        'fileIdx': source['fileIdx'],
        'name': widget.title,
      });
      if (!mounted) return;
      if (result['status'] == 'success') {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Added to Downloads.')));
      } else {
        throw StateError((result['message'] ?? 'Download could not be queued.').toString());
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _watch(Map source) async {
    try {
      final magnet = (source['magnet'] ?? source['url'] ?? '').toString();
      var result = await widget.request('/prepare_stream', body: {
        'magnet': magnet,
        'fileIdx': source['fileIdx'],
        'name': widget.title,
      });
      for (var i = 0; i < 90 && result['status'] == 'buffering'; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        result = await widget.request('/prepare_stream', body: {
          'magnet': magnet,
          'fileIdx': source['fileIdx'],
          'name': widget.title,
        });
        if (!mounted) return;
      }
      if (result['status'] == 'ready' && (result['streamUrl'] ?? '').toString().isNotEmpty) {
        widget.onPlay(result['streamUrl'].toString(), widget.title);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text((result['message'] ?? 'Stream did not become ready. Try another source.').toString())),
        );
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  @override
  Widget build(BuildContext context) => widget.compact
      ? IconButton(
          tooltip: 'Watch or download episode',
          onPressed: loading ? null : openOptions,
          icon: loading
              ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.download_for_offline_outlined, color: Colors.white70, size: 20),
        )
      : Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: loading ? null : openOptions,
                icon: loading
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.play_arrow_rounded),
                label: Text(loading ? 'Finding options…' : 'Watch'),
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE50914), foregroundColor: Colors.white),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: loading ? null : openOptions,
                icon: const Icon(Icons.download_rounded),
                label: const Text('Download'),
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white30)),
              ),
            ),
          ],
        );
}
