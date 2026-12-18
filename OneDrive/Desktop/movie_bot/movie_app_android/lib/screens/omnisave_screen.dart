import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/omnisave_provider.dart';
import '../backend/provider_metadata.dart';
import '../backend/omnisave_cloud_config.dart';
import '../backend/omnisave_cloud_sync.dart';
import '../theme.dart';

class OmniSaveScreen extends StatefulWidget {
  const OmniSaveScreen({super.key});

  @override
  State<OmniSaveScreen> createState() => _OmniSaveScreenState();
}

class _OmniSaveScreenState extends State<OmniSaveScreen> {
  static const _storageKey = 'nightflix_omnisave_links_v1';
  final _url = TextEditingController();
  final _title = TextEditingController();
  final _notes = TextEditingController();
  final _filter = TextEditingController();
  List<Map<String, dynamic>> _links = [];
  bool _loading = true;
  bool _saving = false;
  String? _validation;
  String _providerFilter = 'all';
  Map<String, dynamic>? _metadata;
  bool _previewing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    _notes.dispose();
    _filter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_storageKey) ?? const [];
      final loaded = <Map<String, dynamic>>[];
      for (final value in raw) {
        try {
          loaded.add(Map<String, dynamic>.from(jsonDecode(value) as Map));
        } catch (_) {
          // Ignore a damaged row without discarding the rest of the library.
        }
      }
      if (mounted) setState(() { _links = loaded; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<bool> _persist(List<Map<String, dynamic>> next) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ok = await prefs.setStringList(_storageKey, next.map(jsonEncode).toList());
      if (!ok) throw StateError('Preferences write was not accepted');
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save this link on this device.')),
        );
      }
      return false;
    }
  }

  Future<void> _previewMetadata() async {
    final target = _url.text.trim();
    if (_previewing || target.isEmpty) return;
    setState(() {
      _previewing = true;
      _metadata = null;
      _validation = null;
    });
    try {
      final result = await ProviderMetadataService.fetch(target);
      if (!mounted || _url.text.trim() != target) return;
      setState(() => _metadata = result);
      if (_title.text.trim().isEmpty && result['title'] is String) {
        _title.text = result['title'] as String;
      }
    } on ProviderMetadataException catch (error) {
      if (mounted && _url.text.trim() == target) {
        setState(() => _validation = error.message);
      }
    } catch (_) {
      if (mounted && _url.text.trim() == target) {
        setState(() => _validation = 'Could not preview provider metadata.');
      }
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  Future<void> _saveLink() async {
    if (_saving) return;
    final recognized = OmniSaveProvider.recognize(_url.text);
    if (recognized == null) {
      setState(() => _validation = 'Enter a valid HTTP or HTTPS link.');
      return;
    }
    final normalized = recognized['normalizedUrl'] as String;
    if (_links.any((link) => link['deletedAt'] == null && link['normalizedUrl'] == normalized)) {
      setState(() => _validation = 'This link is already in OmniSave.');
      return;
    }
    setState(() { _saving = true; _validation = null; });
    final entry = <String, dynamic>{
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      ...recognized,
      'title': _title.text.trim(),
      'notes': _notes.text.trim(),
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'deletedAt': null,
      'status': 'saved',
    };
    final next = [entry, ..._links];
    final ok = await _persist(next);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) {
        _links = next;
        _url.clear();
        _title.clear();
        _notes.clear();
      }
    });
  }

  Future<bool> _authenticate(SupabaseClient client) async {
    final email = TextEditingController();
    final password = TextEditingController();
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panelHigh,
        title: const Text('NightFlix account'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: password,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Password'),
          ),
        ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'signup'),
            child: const Text('Create account'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'signin'),
            child: const Text('Sign in'),
          ),
        ],
      ),
    );
    final address = email.text.trim();
    final secret = password.text;
    email.dispose();
    password.dispose();
    if (action == null || address.isEmpty || secret.length < 6) {
      if (action != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a valid email and a password of at least 6 characters.')),
        );
      }
      return false;
    }
    try {
      if (action == 'signup') {
        final response = await client.auth.signUp(email: address, password: secret);
        if (response.session == null) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Check your email to confirm your NightFlix account, then sign in.')),
            );
          }
          return false;
        }
      } else {
        await client.auth.signInWithPassword(email: address, password: secret);
      }
      return client.auth.currentUser != null;
    } on AuthException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Account error: ${error.message}')),
        );
      }
      return false;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not connect to NightFlix cloud authentication.')),
        );
      }
      return false;
    }
  }

  Future<void> _syncCloud() async {
    if (!OmniSaveCloudConfig.isReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cloud sync is waiting for a separate NightFlix Supabase project. Your local links are safe.')),
      );
      return;
    }
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentUser == null && !await _authenticate(client)) return;
      final merged = await OmniSaveCloudSync(client).sync(_links);
      if (!await _persist(merged)) return;
      if (mounted) {
        setState(() => _links = merged);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('OmniSave synced: ${merged.where((row) => row['deletedAt'] == null).length} active links.')),
        );
      }
    } on PostgrestException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Cloud sync is not ready: ${error.message}')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sync failed. Your local OmniSave data remains available.')),
        );
      }
    }
  }

  Future<void> _open(Map<String, dynamic> link) async {
    final uri = Uri.tryParse(link['url']?.toString() ?? '');
    if (uri == null) return;
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open this link.')),
      );
    }
  }

  Future<void> _edit(Map<String, dynamic> link) async {
    final title = TextEditingController(text: link['title']?.toString() ?? '');
    final notes = TextEditingController(text: link['notes']?.toString() ?? '');
    final result = await showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panelHigh,
        title: const Text('Edit saved link'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: title, maxLength: 180, decoration: const InputDecoration(labelText: 'Title')),
          const SizedBox(height: 10),
          TextField(controller: notes, maxLength: 2000, minLines: 2, maxLines: 4,
            decoration: const InputDecoration(labelText: 'Notes')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, [title.text.trim(), notes.text.trim()]),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    title.dispose();
    notes.dispose();
    if (result == null || !mounted) return;
    final next = _links.map((item) {
      if (item['id'] != link['id']) return item;
      return {...item, 'title': result[0], 'notes': result[1],
        'updatedAt': DateTime.now().toUtc().toIso8601String()};
    }).toList();
    if (await _persist(next) && mounted) setState(() => _links = next);
  }

  Future<void> _delete(Map<String, dynamic> link) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: panelHigh,
        title: const Text('Delete saved link?'),
        content: const Text('This removes the saved reference from this device.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final now = DateTime.now().toUtc().toIso8601String();
    final next = _links.map((item) => item['id'] == link['id']
        ? {...item, 'deletedAt': now, 'updatedAt': now}
        : item).toList();
    if (await _persist(next) && mounted) setState(() => _links = next);
  }

  Widget _field(TextEditingController controller, String label, {int maxLines = 1, String? hint, ValueChanged<String>? onChanged}) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      minLines: maxLines == 1 ? 1 : 2,
      onChanged: onChanged,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        filled: true,
        fillColor: panel,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: hairline)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: hairline)),
      ),
    );
  }

  List<Map<String, dynamic>> get _visibleLinks {
    final query = _filter.text.trim().toLowerCase();
    return _links.where((link) {
      if (link['deletedAt'] != null) return false;
      final matchesQuery = query.isEmpty || [
        link['providerName'], link['providerId'], link['title'],
        link['notes'], link['url'], link['host'], link['status'],
      ].any((value) => value?.toString().toLowerCase().contains(query) == true);
      final matchesProvider = _providerFilter == 'all' || link['providerId'] == _providerFilter;
      return matchesQuery && matchesProvider;
    }).toList();
  }

  Widget _linkCard(Map<String, dynamic> link) {
    final provider = link['providerName']?.toString() ?? 'External link';
    final title = link['title']?.toString().trim() ?? '';
    final notes = link['notes']?.toString().trim() ?? '';
    final url = link['url']?.toString() ?? '';
    final created = link['createdAt']?.toString().split('T').first ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(18),
        border: Border.all(color: hairline)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(provider.toUpperCase(),
            style: const TextStyle(color: redSoft, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.2))),
          IconButton(tooltip: 'Edit', onPressed: () => _edit(link),
            icon: const Icon(Icons.edit_outlined, color: Colors.white70, size: 19)),
          IconButton(tooltip: 'Delete', onPressed: () => _delete(link),
            icon: const Icon(Icons.delete_outline_rounded, color: Colors.white70, size: 19)),
        ]),
        Text(title.isEmpty ? provider : title,
          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
        if (notes.isNotEmpty) Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text(notes, style: const TextStyle(color: muted, fontSize: 13, height: 1.4)),
        ),
        const SizedBox(height: 7),
        Text(url, maxLines: 2, overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white54, fontSize: 11)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: Text(created, style: const TextStyle(color: muted, fontSize: 11))),
          if ((link['providerHomepage']?.toString() ?? '').isNotEmpty)
            IconButton(
              tooltip: 'Open provider homepage',
              onPressed: () => _open({...link, 'url': link['providerHomepage']}),
              icon: const Icon(Icons.home_outlined, color: Colors.white70),
            ),
          OutlinedButton.icon(
            onPressed: () => _open(link),
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: const Text('Open link'),
          ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('OmniSave', style: TextStyle(fontWeight: FontWeight.w900)),
        actions: [
          IconButton(
            tooltip: 'Sync across devices',
            onPressed: _syncCloud,
            icon: const Icon(Icons.cloud_sync_outlined),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: panelHigh, borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: hairline)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('SAVE A LINK', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, letterSpacing: 1.1)),
                    const SizedBox(height: 6),
                    const Text('Save a provider page or a link you want to keep. Provider recognition uses the site hostname.',
                      style: TextStyle(color: muted, fontSize: 13, height: 1.4)),
                    const SizedBox(height: 14),
                    _field(
                      _url,
                      'Paste URL',
                      hint: 'https://...',
                      onChanged: (_) => setState(() {
                        _metadata = null;
                        _validation = null;
                      }),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _previewing ? null : _previewMetadata,
                        icon: _previewing
                            ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.preview_outlined, size: 18),
                        label: Text(_previewing ? 'Checking metadata…' : 'Preview provider metadata'),
                      ),
                    ),
                    if (_metadata != null) Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: panel,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: hairline),
                      ),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if ((_metadata!['image']?.toString() ?? '').isNotEmpty)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.network(
                              _metadata!['image'].toString(),
                              width: 68,
                              height: 92,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const SizedBox(
                                width: 68,
                                height: 92,
                                child: Icon(Icons.image_not_supported_outlined, color: muted),
                              ),
                            ),
                          ),
                        if ((_metadata!['image']?.toString() ?? '').isNotEmpty) const SizedBox(width: 12),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(
                            (_metadata!['title']?.toString().isNotEmpty == true)
                                ? _metadata!['title'].toString()
                                : _metadata!['providerName']?.toString() ?? 'Provider page',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                          ),
                          if ((_metadata!['description']?.toString() ?? '').isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Text(
                                _metadata!['description'].toString(),
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: muted, fontSize: 12, height: 1.35),
                              ),
                            ),
                          const Padding(
                            padding: EdgeInsets.only(top: 7),
                            child: Text(
                              'Metadata only · no playback or download links are extracted.',
                              style: TextStyle(color: muted, fontSize: 10),
                            ),
                          ),
                        ])),
                      ]),
                    ),
                    const SizedBox(height: 10),
                    _field(_title, 'Title (optional)'),
                    const SizedBox(height: 10),
                    _field(_notes, 'Notes (optional)', maxLines: 3),
                    if (_validation != null) Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(_validation!, style: const TextStyle(color: redSoft, fontSize: 12)),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _saving ? null : _saveLink,
                        icon: _saving
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.bookmark_add_outlined),
                        label: Text(_saving ? 'Saving…' : 'Save link'),
                      ),
                    ),
                  ]),
                ),
                const SizedBox(height: 22),
                TextField(
                  controller: _filter,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded, color: muted),
                    hintText: 'Search title, provider, URL or notes',
                    filled: true,
                    fillColor: panel,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: _providerFilter,
                  dropdownColor: panelHigh,
                  decoration: InputDecoration(
                    labelText: 'Provider',
                    filled: true,
                    fillColor: panel,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('All providers')),
                    DropdownMenuItem(value: 'hianime', child: Text('HiAnime')),
                    DropdownMenuItem(value: 'netnaija', child: Text('NetNaija')),
                    DropdownMenuItem(value: 'external', child: Text('External links')),
                  ],
                  onChanged: (value) => setState(() => _providerFilter = value ?? 'all'),
                ),
                const SizedBox(height: 14),
                Row(children: [
                  const Expanded(child: Text('SAVED LINKS',
                    style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900, letterSpacing: 1.2))),
                  Text('${_visibleLinks.length} / ${_links.length}', style: const TextStyle(color: muted, fontSize: 12)),
                ]),
                const SizedBox(height: 12),
                if (_links.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: hairline)),
                    child: const Column(children: [
                      Icon(Icons.link_rounded, color: muted, size: 34),
                      SizedBox(height: 8),
                      Text('No saved links yet', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                      SizedBox(height: 4),
                      Text('Links you save will appear here and remain available after restarting NightFlix.',
                        textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12, height: 1.4)),
                    ]),
                  )
                else if (_visibleLinks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(22),
                    child: Text('No links match this search.', textAlign: TextAlign.center,
                      style: TextStyle(color: muted)),
                  )
                else
                  for (final link in _visibleLinks) _linkCard(link),
              ],
            ),
    );
  }
}
