import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/api.dart';
import '../theme.dart';

class OmniSaveScreen extends StatefulWidget {
  final ApiRequest request;
  final bool enabled;

  const OmniSaveScreen({super.key, required this.request, required this.enabled});

  @override
  State<OmniSaveScreen> createState() => _OmniSaveScreenState();
}

class _OmniSaveScreenState extends State<OmniSaveScreen> {
  List<Map<String, dynamic>> _links = [];
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _query = '';
  String _providerFilter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!widget.enabled) {
      setState(() { _loading = false; _links = []; });
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final data = await widget.request('/omnisave/links');
      if (mounted) setState(() => _links = asMaps(data['links']));
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load saved links. Check your connection and retry.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _visible {
    final q = _query.trim().toLowerCase();
    return _links.where((item) {
      final sourceMatches = _providerFilter == 'all' || str(item['providerId']) == _providerFilter;
      final textMatches = q.isEmpty || '${item['title'] ?? ''} ${item['providerName'] ?? ''} ${item['url'] ?? ''} ${item['notes'] ?? ''}'
          .toLowerCase().contains(q);
      return sourceMatches && textMatches;
    }).toList();
  }

  Future<void> _add() async {
    final url = TextEditingController();
    final title = TextEditingController();
    final notes = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final accepted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: panel,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
        padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.viewInsetsOf(sheetContext).bottom + 24),
        child: Form(
          key: formKey,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Save a link', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
            const SizedBox(height: 7),
            const Text('Keep a provider page in your personal link library. NightFlix stores the URL; it does not extract media from it.',
              style: TextStyle(color: muted, fontSize: 12, height: 1.45)),
            const SizedBox(height: 18),
            TextFormField(
              controller: url,
              autofocus: true,
              keyboardType: TextInputType.url,
              onChanged: (_) => setSheetState(() {}),
              decoration: const InputDecoration(labelText: 'Website URL', hintText: 'https://…', prefixIcon: Icon(Icons.link_rounded)),
              validator: (value) {
                final uri = Uri.tryParse((value ?? '').trim());
                if (uri == null || !{'http', 'https'}.contains(uri.scheme.toLowerCase()) || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
                  return 'Enter a valid HTTP or HTTPS link';
                }
                return null;
              },
            ),
            const SizedBox(height: 7),
            Text('Detected source: ${_providerName(url.text)}', style: const TextStyle(color: redSoft, fontSize: 11, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            TextFormField(controller: title, decoration: const InputDecoration(labelText: 'Title (optional)', prefixIcon: Icon(Icons.title_rounded))),
            const SizedBox(height: 10),
            TextFormField(controller: notes, maxLines: 2, decoration: const InputDecoration(labelText: 'Episode notes (optional)', prefixIcon: Icon(Icons.notes_rounded))),
            const SizedBox(height: 18),
            SizedBox(width: double.infinity, child: FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() == true) Navigator.pop(sheetContext, true);
              },
              child: const Text('Save link'),
            )),
          ]),
        ),
      ),
      ),
    );
    if (accepted == true) {
      setState(() => _saving = true);
      try {
        await widget.request('/omnisave/links', body: {'url': url.text.trim(), 'title': title.text.trim(), 'notes': notes.text.trim()});
        if (mounted) _toast('Link saved');
        await _load();
      } catch (e) {
        if (mounted) _toast(e.toString().contains('409') ? 'This link is already saved' : 'Could not save this link');
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    }
    url.dispose();
    title.dispose();
    notes.dispose();
  }

  Future<void> _edit(Map<String, dynamic> item) async {
    final title = TextEditingController(text: '${item['title'] ?? ''}');
    final notes = TextEditingController(text: '${item['notes'] ?? ''}');
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panelHigh,
        title: const Text('Edit saved link'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: title, maxLength: 200, decoration: const InputDecoration(labelText: 'Title')),
          const SizedBox(height: 8),
          TextField(controller: notes, maxLength: 2000, maxLines: 3, decoration: const InputDecoration(labelText: 'Episode notes')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Save')),
        ],
      ),
    );
    if (accepted == true) {
      try {
        await widget.request('/omnisave/links/${Uri.encodeComponent(str(item['id']))}',
          method: 'PATCH', body: {'title': title.text.trim(), 'notes': notes.text.trim()});
        await _load();
        if (mounted) _toast('Changes saved');
      } catch (_) {
        if (mounted) _toast('Could not update this link');
      }
    }
    title.dispose();
    notes.dispose();
  }

  Future<void> _delete(Map<String, dynamic> item) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panelHigh,
        title: const Text('Delete saved link?'),
        content: Text('Remove "${item['title']?.toString().isNotEmpty == true ? item['title'] : item['providerName']}" from OmniSave?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Delete')),
        ],
      ),
    );
    if (accepted == true) {
      try {
        await widget.request('/omnisave/links/${Uri.encodeComponent(str(item['id']))}', method: 'DELETE');
        await _load();
        if (mounted) _toast('Link deleted');
      } catch (_) {
        if (mounted) _toast('Could not delete this link');
      }
    }
  }

  Future<void> _open(Map<String, dynamic> item) async {
    final uri = Uri.tryParse(str(item['url']));
    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (mounted) _toast('Could not open this link');
    }
  }

  String _providerName(String value) {
    final host = Uri.tryParse(value.trim())?.host.toLowerCase() ?? '';
    if (host == 'hianime123.me' || host.endsWith('.hianime123.me')) return 'HiAnime';
    if (host == 'netnaijafilm.run' || host.endsWith('.netnaijafilm.run')) return 'NetNaija';
    return host.isEmpty ? 'Paste a link to detect its source' : 'External link';
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        title: const Text('OmniSave', style: TextStyle(fontWeight: FontWeight.w900)),
        actions: [
          IconButton(onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh_rounded), tooltip: 'Refresh'),
          IconButton(onPressed: _saving ? null : _add, icon: const Icon(Icons.add_link_rounded), tooltip: 'Add link'),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: const LinearGradient(colors: [Color(0xFF282044), Color(0xFF171522)]),
              border: Border.all(color: Colors.white10),
            ),
            child: Row(children: [
              Container(width: 46, height: 46, decoration: BoxDecoration(color: red.withValues(alpha: .2), borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.bookmarks_rounded, color: redSoft)),
              const SizedBox(width: 13),
              const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Your saved links', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                SizedBox(height: 4),
                Text('Save pages, add episode notes, and open them later.', style: TextStyle(color: muted, fontSize: 11, height: 1.35)),
              ])),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: TextField(
            onChanged: (value) => setState(() => _query = value),
            decoration: InputDecoration(
              hintText: 'Search title, source or notes',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.isEmpty ? null : IconButton(onPressed: () => setState(() => _query = ''), icon: const Icon(Icons.close_rounded)),
              filled: true, fillColor: panel,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide.none),
            ),
          ),
        ),
        const SizedBox(height: 9),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(children: [
            for (final option in const [
              ('all', 'All sources'),
              ('hianime', 'HiAnime'),
              ('netnaija', 'NetNaija'),
              ('external', 'Other'),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 7),
                child: ChoiceChip(
                  label: Text(option.$2),
                  selected: _providerFilter == option.$1,
                  onSelected: (_) => setState(() => _providerFilter = option.$1),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 7),
        Expanded(child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
            ? _empty(Icons.cloud_off_rounded, _error!, action: 'Retry', onAction: _load)
            : _visible.isEmpty
              ? _empty(Icons.bookmark_add_outlined, _links.isEmpty ? 'No saved links yet' : 'No matching links',
                  action: _links.isEmpty ? 'Add your first link' : null, onAction: _add)
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
                  itemCount: _visible.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, index) => _linkCard(_visible[index]),
                )),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _saving ? null : _add,
        icon: const Icon(Icons.add_link_rounded),
        label: const Text('Save link'),
      ),
    );
  }

  Widget _empty(IconData icon, String message, {String? action, VoidCallback? onAction}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(30),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 42, color: muted),
        const SizedBox(height: 13),
        Text(message, textAlign: TextAlign.center, style: const TextStyle(color: muted, fontWeight: FontWeight.w700)),
        if (action != null) ...[
          const SizedBox(height: 16),
          OutlinedButton(onPressed: onAction, child: Text(action)),
        ],
      ]),
    ),
  );

  Widget _linkCard(Map<String, dynamic> item) {
    final title = str(item['title']).trim().isEmpty ? str(item['providerName']) : str(item['title']);
    final host = str(item['host']);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(17), border: Border.all(color: hairline)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 38, height: 38, decoration: BoxDecoration(color: red.withValues(alpha: .16), borderRadius: BorderRadius.circular(12)),
            child: Icon(item['providerId'] == 'hianime' ? Icons.animation_rounded : item['providerId'] == 'netnaija' ? Icons.movie_rounded : Icons.public_rounded, color: redSoft)),
          const SizedBox(width: 11),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900)),
            const SizedBox(height: 3),
            Text(host, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 11)),
          ])),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'edit') _edit(item);
              if (value == 'delete') _delete(item);
              if (value == 'copy') {
                Clipboard.setData(ClipboardData(text: str(item['url'])));
                _toast('Link copied');
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit')),
              PopupMenuItem(value: 'copy', child: Text('Copy link')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ]),
        if (str(item['notes']).isNotEmpty) ...[
          const SizedBox(height: 9),
          Text(str(item['notes']), style: const TextStyle(color: muted, fontSize: 12)),
        ],
        const SizedBox(height: 11),
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(color: gold.withValues(alpha: .12), borderRadius: BorderRadius.circular(20)),
            child: const Text('EXTERNAL LINK', style: TextStyle(color: gold, fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: .7)),
          ),
          const Spacer(),
          TextButton.icon(onPressed: () => _open(item), icon: const Icon(Icons.open_in_new_rounded, size: 16), label: const Text('Open')),
        ]),
      ]),
    );
  }
}
