import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/api.dart';

class TrailerPreview extends StatelessWidget {
  final dynamic trailer;
  const TrailerPreview({super.key, required this.trailer});

  String? get _videoId {
    String value;
    if (trailer is Map) {
      final item = Map<String, dynamic>.from(trailer as Map);
      final site = str(item['site']).toLowerCase();
      if (site.isNotEmpty && site != 'youtube') return null;
      value = str(item['id'] ?? item['key'] ?? item['source']).trim();
    } else {
      value = str(trailer).trim();
    }
    if (value.isEmpty) return null;
    final uri = Uri.tryParse(value);
    if (uri != null && uri.hasAuthority) {
      if (uri.host == 'youtu.be' || uri.host.endsWith('.youtu.be')) {
        return uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
      }
      if (uri.host.contains('youtube.com')) {
        final id = uri.queryParameters['v'];
        if (id != null && id.isNotEmpty) return id;
        final index = uri.pathSegments.indexOf('embed');
        if (index >= 0 && index + 1 < uri.pathSegments.length) return uri.pathSegments[index + 1];
      }
      return null;
    }
    return RegExp(r'^[A-Za-z0-9_-]{6,}$').hasMatch(value) ? value : null;
  }

  Future<void> _open(BuildContext context, String id) async {
    // Open the official YouTube watch page in the device's browser/app.
    // Embedded WebViews can fail with YouTube Error 153 when no valid
    // embed Referer is supplied, and a modal can leave the app player
    // visible underneath it.
    final uri = Uri.https('www.youtube.com', '/watch', {'v': id});
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the trailer. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = _videoId;
    if (id == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Material(
        color: const Color(0xFF171A23),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _open(context, id),
          child: Row(children: [
            SizedBox(
              width: 132,
              height: 76,
              child: Stack(fit: StackFit.expand, children: [
                Image.network('https://img.youtube.com/vi/$id/hqdefault.jpg',
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF242838))),
                const Center(child: Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 42)),
              ]),
            ),
            const SizedBox(width: 14),
            const Expanded(child: Text('Watch trailer',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15))),
            const Padding(
              padding: EdgeInsets.only(right: 14),
              child: Icon(Icons.play_arrow_rounded, color: Color(0xFF9B7BFF), size: 28),
            ),
          ]),
        ),
      ),
    );
  }
}
