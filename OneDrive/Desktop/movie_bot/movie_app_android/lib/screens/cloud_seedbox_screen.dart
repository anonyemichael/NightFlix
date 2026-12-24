import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../backend/api.dart';
import '../backend/cloud_seedbox_client.dart';
import '../backend/omnisave_cloud_config.dart';
import '../theme.dart';
import '../widgets/common.dart';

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
  SupabaseClient? get _client => OmniSaveCloudConfig.isReady ? Supabase.instance.client : null;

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
    try { await action(); }
    on AuthException catch (e) { if (mounted) setState(() => _message = e.message); }
    on CloudSeedboxException catch (e) { if (mounted) setState(() => _message = e.message ?? e.code); }
    catch (_) { if (mounted) setState(() => _message = 'The sync request failed. Please try again.'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _load() async {
    final c = _client;
    if (c == null) return;
    await _run(() async {
      final jobs = await CloudSeedboxClient(c).listJobs();
      if (mounted) setState(() => _jobs = jobs);
    });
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

  Future<void> _refresh(CloudSeedboxJob job) async {
    final c = _client;
    if (c == null) return;
    await _run(() async {
      final updated = await CloudSeedboxClient(c).refreshJob(job.id);
      if (mounted) setState(() => _jobs = [for (final j in _jobs) if (j.id == updated.id) updated else j]);
    });
  }

  Future<void> _cancel(CloudSeedboxJob job) async {
    final c = _client;
    if (c == null) return;
    await _run(() async {
      final updated = await CloudSeedboxClient(c).cancelJob(job.id);
      if (mounted) setState(() => _jobs = [for (final j in _jobs) if (j.id == updated.id) updated else j]);
    });
  }

  Widget _surface({required Widget child, EdgeInsetsGeometry padding = const EdgeInsets.all(16)}) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: hairline),
        ),
        child: child,
      );

  Widget _jobCard(CloudSeedboxJob job) {
    final completed = job.isCompleted;
    final failed = job.status == 'failed';
    final color = completed ? success : failed ? const Color(0xFFFF777F) : redSoft;
    return _surface(
      padding: const EdgeInsets.fromLTRB(16, 15, 12, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
            child: Icon(completed ? Icons.check_rounded : failed ? Icons.error_outline_rounded : Icons.downloading_rounded,
                color: color, size: 20),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(job.title.isEmpty ? 'Device download' : job.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15, height: 1.2)),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: color.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: color.withValues(alpha: .24)),
            ),
            child: Text(job.status.replaceAll('_', ' '),
                style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700)),
          ),
        ]),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: completed ? 1 : (job.progress.clamp(0, 100) / 100),
            minHeight: 5,
            backgroundColor: Colors.white12,
            color: color,
          ),
        ),
        const SizedBox(height: 8),
        Text('${job.progress.toStringAsFixed(0)}%  ·  ${formatBytes(job.completedBytes)} / ${formatBytes(job.totalBytes)}',
            style: const TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w600)),
        if (job.sourceHost != null || job.errorMessage != null) ...[
          const SizedBox(height: 6),
          Text(job.errorMessage ?? 'Source: ${job.sourceHost}',
              maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: failed ? const Color(0xFFFF9AA0) : muted, fontSize: 12, height: 1.35)),
        ],
        const SizedBox(height: 5),
        Wrap(spacing: 6, children: [
          TextButton.icon(
            onPressed: _busy ? null : () => _refresh(job),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Refresh'),
          ),
          if (job.isActive)
            TextButton.icon(
              onPressed: _busy ? null : () => _cancel(job),
              icon: const Icon(Icons.cancel_outlined, size: 18),
              label: const Text('Cancel record'),
            ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _client;
    final signedIn = c?.auth.currentSession != null;
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('Cloud sync', style: TextStyle(fontWeight: FontWeight.w900)),
      ),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
        children: [
          _surface(
            padding: const EdgeInsets.all(18),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(15),
                  color: red.withValues(alpha: .18),
                  border: Border.all(color: red.withValues(alpha: .26)),
                ),
                child: const Icon(Icons.cloud_sync_rounded, color: redSoft, size: 24),
              ),
              const SizedBox(width: 13),
              const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Your downloads, in sync', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                SizedBox(height: 5),
                Text('Keep download history and progress available across your devices.',
                    style: TextStyle(color: muted, fontSize: 13, height: 1.4)),
              ])),
            ]),
          ),
          const SizedBox(height: 14),
          if (c == null)
            const EmptyState(
              icon: Icons.cloud_off_rounded,
              title: 'Sync is unavailable',
              message: 'Cloud sync has not been configured for this app.',
            )
          else if (!signedIn)
            _surface(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Sign in to sync', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 5),
                const Text('Use your NightFlix account to view download history on another device.',
                    style: TextStyle(color: muted, fontSize: 13, height: 1.4)),
                const SizedBox(height: 18),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [AutofillHints.email],
                  style: const TextStyle(color: Colors.white),
                  decoration: nfInput('Email address', icon: Icons.mail_outline_rounded),
                ),
                const SizedBox(height: 11),
                TextField(
                  controller: _password,
                  obscureText: true,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.password],
                  onSubmitted: (_) => _busy ? null : _auth(false),
                  style: const TextStyle(color: Colors.white),
                  decoration: nfInput('Password', icon: Icons.lock_outline_rounded),
                ),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(child: FilledButton(
                    onPressed: _busy ? null : () => _auth(false),
                    child: const Text('Sign in'),
                  )),
                  const SizedBox(width: 10),
                  Expanded(child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 50),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                    onPressed: _busy ? null : () => _auth(true),
                    child: const Text('Create account', maxLines: 1, softWrap: false),
                  )),
                ]),
              ]),
            )
          else ...[
            _surface(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
              child: Row(children: [
                CircleAvatar(
                  radius: 21,
                  backgroundColor: red.withValues(alpha: .18),
                  child: const Icon(Icons.person_outline_rounded, color: redSoft),
                ),
                const SizedBox(width: 11),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Signed in', style: TextStyle(color: muted, fontSize: 12)),
                  Text(c.auth.currentUser?.email ?? 'NightFlix account',
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
                ])),
                IconButton(
                  tooltip: 'Refresh downloads',
                  onPressed: _busy ? null : _load,
                  icon: const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  tooltip: 'Sign out',
                  onPressed: _busy ? null : () => _run(() async {
                    await c.auth.signOut();
                    if (mounted) setState(() => _jobs = []);
                  }),
                  icon: const Icon(Icons.logout_rounded),
                ),
              ]),
            ),
            const SizedBox(height: 12),
            _surface(
              padding: const EdgeInsets.all(14),
              child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.phone_android_rounded, color: redSoft, size: 20),
                SizedBox(width: 10),
                Expanded(child: Text(
                  'Your videos stay on this device. Cloud sync stores download history and progress only.',
                  style: TextStyle(color: muted, fontSize: 13, height: 1.4),
                )),
              ]),
            ),
            const SizedBox(height: 20),
            Row(children: [
              const Expanded(child: Text('Download history', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800))),
              Text('${_jobs.length} ${_jobs.length == 1 ? 'item' : 'items'}', style: const TextStyle(color: muted, fontSize: 12)),
            ]),
            const SizedBox(height: 10),
            if (_jobs.isEmpty)
              const EmptyState(
                icon: Icons.history_rounded,
                title: 'Nothing synced yet',
                message: 'Download progress will appear here after you start a transfer.',
              )
            else
              for (final job in _jobs) ...[
                _jobCard(job),
                const SizedBox(height: 10),
              ],
          ],
          if (_busy) ...[
            const SizedBox(height: 14),
            const LinearProgressIndicator(minHeight: 3),
          ],
          if (_message != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: const Color(0xFFFF6670).withValues(alpha: .10),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFFF6670).withValues(alpha: .28)),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.info_outline_rounded, color: Color(0xFFFF9AA0), size: 18),
                const SizedBox(width: 9),
                Expanded(child: Text(_message!, style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.35))),
              ]),
            ),
          ],
        ],
      ),
    );
  }
}
