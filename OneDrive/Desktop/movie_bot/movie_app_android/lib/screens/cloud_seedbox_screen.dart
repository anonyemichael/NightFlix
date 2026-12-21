import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../backend/cloud_seedbox_client.dart';
import '../backend/omnisave_cloud_config.dart';

class CloudSeedboxScreen extends StatefulWidget {
  const CloudSeedboxScreen({super.key});
  @override
  State<CloudSeedboxScreen> createState() => _CloudSeedboxScreenState();
}

class _CloudSeedboxScreenState extends State<CloudSeedboxScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _message;
  List<CloudSeedboxJob> _jobs = [];
  SupabaseClient? get _client =>
      OmniSaveCloudConfig.isReady ? Supabase.instance.client : null;

  @override
  void initState() {
    super.initState();
    if (_client?.auth.currentSession != null) _load();
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on AuthException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (_) {
      if (mounted) setState(() => _message = 'Cloud service unavailable. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    final client = _client;
    if (client == null) return;
    await _run(() async {
      final jobs = await CloudSeedboxClient(client).listJobs();
      if (mounted) setState(() => _jobs = jobs);
    });
  }

  Future<void> _auth(bool register) async {
    final client = _client;
    if (client == null) return;
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || password.length < 6) {
      setState(() => _message = 'Enter an email and a password of at least 6 characters.');
      return;
    }
    await _run(() async {
      final result = register
          ? await client.auth.signUp(email: email, password: password)
          : await client.auth.signInWithPassword(email: email, password: password);
      if (!mounted) return;
      _password.clear();
      if (result.session == null) {
        setState(() => _message = 'Check your email to confirm your account, then sign in.');
      } else {
        final jobs = await CloudSeedboxClient(client).listJobs();
        if (mounted) setState(() => _jobs = jobs);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final client = _client;
    final signedIn = client?.auth.currentSession != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Cloud Seedbox')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (client == null)
          const Text('Cloud service is not configured.')
        else if (!signedIn) ...[
          const Text('Sign in to view your cloud jobs.'),
          TextField(controller: _email, keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email')),
          TextField(controller: _password, obscureText: true,
            decoration: const InputDecoration(labelText: 'Password')),
          const SizedBox(height: 16),
          FilledButton(onPressed: _busy ? null : () => _auth(false), child: const Text('Sign in')),
          TextButton(onPressed: _busy ? null : () => _auth(true), child: const Text('Create account')),
        ] else ...[
          Text(client.auth.currentUser?.email ?? 'Signed in'),
          TextButton(onPressed: _busy ? null : () => _run(() async {
            await client.auth.signOut();
            if (mounted) setState(() => _jobs = []);
          }), child: const Text('Sign out')),
          OutlinedButton(onPressed: _busy ? null : _load, child: const Text('Refresh jobs')),
          if (_jobs.isEmpty) const Text('No cloud jobs yet.'),
          for (final job in _jobs)
            Card(child: ListTile(
              title: Text(job.title.isEmpty ? 'Cloud job' : job.title),
              subtitle: Text('${job.status} · ${job.progress.toStringAsFixed(0)}%'),
              trailing: IconButton(icon: const Icon(Icons.refresh), onPressed: _busy ? null : () => _run(() async {
                final updated = await CloudSeedboxClient(client).refreshJob(job.id);
                if (mounted) setState(() => _jobs = [for (final j in _jobs) if (j.id == updated.id) updated else j]);
              })),
            )),
        ],
        if (_busy) const LinearProgressIndicator(),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
      ]),
    );
  }
}
