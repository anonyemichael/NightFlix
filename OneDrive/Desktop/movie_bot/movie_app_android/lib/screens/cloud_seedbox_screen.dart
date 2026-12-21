import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../backend/cloud_seedbox_client.dart';
import '../backend/omnisave_cloud_config.dart';

class CloudSeedboxScreen extends StatefulWidget {
  const CloudSeedboxScreen({super.key});
  @override
  State<CloudSeedboxScreen> createState() => _CloudSeedboxScreenState();
}

class _CloudSeedboxScreenState extends State<CloudSeedboxScreen> {
  final _email = TextEditingController(), _password = TextEditingController();
  final _title = TextEditingController(), _source = TextEditingController();
  bool _busy = false;
  String? _message;
  List<CloudSeedboxJob> _jobs = [];
  SupabaseClient? get _client => OmniSaveCloudConfig.isReady ? Supabase.instance.client : null;

  @override
  void initState() {
    super.initState();
    if (_client?.auth.currentSession != null) _load();
  }

  @override
  void dispose() {
    _email.dispose(); _password.dispose(); _title.dispose(); _source.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try { await action(); }
    on AuthException catch (e) { if (mounted) setState(() => _message = e.message); }
    on CloudSeedboxException catch (e) { if (mounted) setState(() => _message = e.message ?? e.code); }
    catch (e) { if (mounted) setState(() => _message = e.toString()); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _load() async {
    final c = _client;
    if (c == null) return;
    await _run(() async { final jobs = await CloudSeedboxClient(c).listJobs(); if (mounted) setState(() => _jobs = jobs); });
  }

  Future<void> _auth(bool register) async {
    final c = _client;
    if (c == null) return;
    if (_email.text.trim().isEmpty || _password.text.length < 6) {
      setState(() => _message = 'Enter an email and a password of at least 6 characters.');
      return;
    }
    await _run(() async {
      final result = register
        ? await c.auth.signUp(email: _email.text.trim(), password: _password.text)
        : await c.auth.signInWithPassword(email: _email.text.trim(), password: _password.text);
      if (!mounted) return;
      _password.clear();
      if (result.session == null) {
        setState(() => _message = 'Check your email to confirm your account, then sign in.');
      } else {
        final jobs = await CloudSeedboxClient(c).listJobs();
        if (mounted) setState(() => _jobs = jobs);
      }
    });
  }

  Future<void> _create() async {
    final c = _client;
    final uri = Uri.tryParse(_source.text.trim());
    if (c == null) return;
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      setState(() => _message = 'Enter a valid HTTPS direct-media URL from an approved provider.');
      return;
    }
    await _run(() async {
      await CloudSeedboxClient(c).createJob(sourceUrl: uri.toString(), title: _title.text.trim());
      _source.clear(); _title.clear();
      final jobs = await CloudSeedboxClient(c).listJobs();
      if (mounted) setState(() { _jobs = jobs; _message = 'Cloud download queued.'; });
    });
  }

  Future<void> _refresh(CloudSeedboxJob job) async {
    final c = _client; if (c == null) return;
    await _run(() async {
      final updated = await CloudSeedboxClient(c).refreshJob(job.id);
      if (mounted) setState(() => _jobs = [for (final j in _jobs) if (j.id == updated.id) updated else j]);
    });
  }

  Future<void> _cancel(CloudSeedboxJob job) async {
    final c = _client; if (c == null) return;
    await _run(() async {
      final updated = await CloudSeedboxClient(c).cancelJob(job.id);
      if (mounted) setState(() => _jobs = [for (final j in _jobs) if (j.id == updated.id) updated else j]);
    });
  }

  Future<void> _download(CloudSeedboxJob job) async {
    final c = _client; if (c == null) return;
    await _run(() async {
      final url = await CloudSeedboxClient(c).getDownloadUrl(job.id);
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) setState(() => _message = 'Private download link copied. It expires in 10 minutes.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _client;
    final signedIn = c?.auth.currentSession != null;
    return Scaffold(
      appBar: AppBar(title: const Text('NightFlix Cloud Downloads')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (c == null)
          const Text('Supabase cloud service is not configured.')
        else if (!signedIn) ...[
          const Text('Sign in to view and manage your cloud downloads.'),
          TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email')),
          TextField(controller: _password, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
          const SizedBox(height: 12),
          FilledButton(onPressed: _busy ? null : () => _auth(false), child: const Text('Sign in')),
          TextButton(onPressed: _busy ? null : () => _auth(true), child: const Text('Create account')),
        ] else ...[
          Text(c.auth.currentUser?.email ?? 'Signed in'),
          const SizedBox(height: 12),
          TextField(controller: _title, decoration: const InputDecoration(labelText: 'Media title (optional)')),
          const SizedBox(height: 8),
          TextField(controller: _source, keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: 'Authorized direct-media HTTPS URL')),
          const SizedBox(height: 8),
          const Text('Only direct media links from approved providers are accepted. Website pages and unapproved sources are rejected.',
            style: TextStyle(fontSize: 12)),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: _busy ? null : _create,
            icon: const Icon(Icons.cloud_download_outlined), label: const Text('Queue cloud download')),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: _busy ? null : () => _run(() async {
              await c.auth.signOut(); if (mounted) setState(() => _jobs = []);
            }), child: const Text('Sign out')),
            TextButton(onPressed: _busy ? null : _load, child: const Text('Refresh all')),
          ]),
          if (_jobs.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Text('No cloud jobs yet.')),
          for (final job in _jobs)
            Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(job.title.isEmpty ? 'Cloud media' : job.title,
                    style: const TextStyle(fontWeight: FontWeight.w700))),
                  Text(job.status.replaceAll('_', ' ')),
                ]),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: job.progress / 100),
                const SizedBox(height: 6),
                Text('${job.progress.toStringAsFixed(0)}% · ${job.completedBytes} / ${job.totalBytes} bytes'),
                if (job.errorMessage != null) Text(job.errorMessage!, style: const TextStyle(color: Colors.redAccent)),
                Wrap(spacing: 6, children: [
                  TextButton.icon(onPressed: _busy ? null : () => _refresh(job), icon: const Icon(Icons.refresh), label: const Text('Refresh')),
                  if (job.isActive) TextButton.icon(onPressed: _busy ? null : () => _cancel(job), icon: const Icon(Icons.cancel_outlined), label: const Text('Cancel')),
                  if (job.isCompleted) TextButton.icon(onPressed: _busy ? null : () => _download(job), icon: const Icon(Icons.link), label: const Text('Copy link')),
                ]),
              ],
            ))),
        ],
        if (_busy) const LinearProgressIndicator(),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
      ]),
    );
  }
}
