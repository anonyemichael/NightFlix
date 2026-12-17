import 'package:flutter/material.dart';

import '../backend/api.dart';
import '../theme.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatefulWidget {
  final ApiRequest request;
  const SettingsScreen({super.key, required this.request});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;
  bool _wifiOnly = false;
  bool _metered = false;
  bool _tmdb = false;
  bool _connected = false;
  int _maxConcurrent = 3;
  int _speedLimit = 0;
  String _downloadDir = 'Download/NightFlix';
  String _cacheDir = '';
  String _cloudSeedboxStatus = 'not_configured';
  final TextEditingController _cloudSeedboxUrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _cloudSeedboxUrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = await widget.request('/settings');
      final health = await widget.request('/health');
      Map<String, dynamic> seedbox = const {'status': 'not_configured'};
      try {
        seedbox = await widget.request('/cloud_seedbox/status');
      } catch (_) {
        // A Seedbox outage must not make local download settings unavailable.
      }
      if (!mounted) return;
      setState(() {
        _maxConcurrent = ((s['maxConcurrent'] as num?)?.toInt() ?? 3).clamp(1, 10);
        _speedLimit = (s['speedLimitKBps'] as num?)?.toInt() ?? 0;
        _wifiOnly = s['wifiOnly'] == true;
        _metered = s['onMetered'] == true;
        _downloadDir = str(s['downloadDir']).isEmpty ? 'Download/NightFlix' : str(s['downloadDir']);
        _cacheDir = str(s['streamCacheDir']);
        _cloudSeedboxUrl.text = str(s['cloudSeedboxUrl']);
        _cloudSeedboxStatus = str(seedbox['status']).isEmpty ? 'not_configured' : str(seedbox['status']);
        _tmdb = health['tmdbConfigured'] == true;
        _connected = health['status'] == 'ok';
        _loading = false;
        _dirty = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _connected = false;
          _error = 'Settings could not be loaded.';
        });
      }
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final s = await widget.request('/settings', body: {
        'maxConcurrent': _maxConcurrent,
        'speedLimitKBps': _speedLimit,
        'wifiOnly': _wifiOnly,
        'cloudSeedboxUrl': _cloudSeedboxUrl.text.trim(),
      });
      if (!mounted) return;
      setState(() {
        _saving = false;
        _dirty = false;
        _maxConcurrent = ((s['maxConcurrent'] as num?)?.toInt() ?? _maxConcurrent).clamp(1, 10);
        _speedLimit = (s['speedLimitKBps'] as num?)?.toInt() ?? _speedLimit;
        _wifiOnly = s['wifiOnly'] == true;
      });
      showNfSnack(context, 'Settings saved.');
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showNfSnack(context, 'Could not save settings. Please try again.');
      }
    }
  }

  void _change(VoidCallback fn) => setState(() {
        fn();
        _dirty = true;
      });

  Widget _card(String title, IconData icon, List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: hairline),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: redSoft, size: 20),
            const SizedBox(width: 10),
            Text(title.toUpperCase(),
                style: const TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.3)),
          ]),
          const SizedBox(height: 16),
          ...children,
        ]),
      );

  Widget _statusRow(String label, String value, bool ok) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(shape: BoxShape.circle, color: ok ? success : redSoft)),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15))),
          Text(value, style: TextStyle(color: ok ? success : redSoft, fontWeight: FontWeight.w700, fontSize: 14)),
        ]),
      );

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_dirty,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          final leave = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              backgroundColor: panelHigh,
              title: const Text('Discard changes?'),
              content: const Text('You have unsaved settings.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Keep editing')),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Discard'),
                ),
              ],
            ),
          );
          if (leave == true && context.mounted) Navigator.of(context).pop();
        },
        child: Scaffold(
          appBar: AppBar(
            backgroundColor: bg,
            surfaceTintColor: Colors.transparent,
            title: const Text('Settings', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 22)),
          ),
          bottomNavigationBar: _loading || _error != null
              ? null
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: FilledButton(
                      onPressed: _saving || !_dirty ? null : _save,
                      child: _saving
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                          : Text(_dirty ? 'Save changes' : 'All changes saved'),
                    ),
                  ),
                ),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? EmptyState(
                      icon: Icons.settings_suggest_outlined,
                      title: 'Settings unavailable',
                      message: _error!,
                      actionLabel: 'Retry',
                      onAction: _load,
                    )
                  : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
                      _card('Services', Icons.cloud_done_outlined, [
                        _statusRow('Local engine', _connected ? 'Connected' : 'Unavailable', _connected),
                        _statusRow('TMDB charts', _tmdb ? 'Live' : 'Not configured', _tmdb),
                        Text(
                          _tmdb
                              ? 'Weekly trends and richer metadata are enabled.'
                              : 'Using the Cinemeta catalogue. Add a TMDB_API_KEY build secret to enable live weekly charts.',
                          style: const TextStyle(color: muted, fontSize: 13, height: 1.4),
                        ),
                        const SizedBox(height: 10),
                        _statusRow(
                          'Cloud Seedbox',
                          _cloudSeedboxStatus == 'connected'
                              ? 'Connected'
                              : _cloudSeedboxStatus == 'offline'
                                  ? 'Unavailable'
                                  : _cloudSeedboxStatus == 'invalid_configuration'
                                      ? 'Invalid URL'
                                      : 'Not configured',
                          _cloudSeedboxStatus == 'connected',
                        ),
                        TextField(
                          controller: _cloudSeedboxUrl,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          enableSuggestions: false,
                          style: const TextStyle(color: Colors.white, fontSize: 14),
                          decoration: InputDecoration(
                            labelText: 'Cloud Seedbox HTTPS base URL',
                            hintText: 'https://your-seedbox.example',
                            filled: true,
                            fillColor: panelHigh,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          onChanged: (_) => _change(() {}),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Optional. Enter your own HTTPS service address. NightFlix checks its health when Settings opens; leave blank to disable it.',
                          style: TextStyle(color: muted, fontSize: 12, height: 1.4),
                        ),
                      ]),
                      _card('Downloads', Icons.download_rounded, [
                        Row(children: [
                          const Expanded(child: Text('Simultaneous downloads', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15))),
                          Text('$_maxConcurrent', style: const TextStyle(color: redSoft, fontWeight: FontWeight.w900, fontSize: 17)),
                        ]),
                        Slider(
                          value: _maxConcurrent.toDouble(),
                          min: 1,
                          max: 10,
                          divisions: 9,
                          label: '$_maxConcurrent',
                          onChanged: (v) => _change(() => _maxConcurrent = v.round()),
                        ),
                        const SizedBox(height: 4),
                        Row(children: [
                          const Expanded(child: Text('Speed limit', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15))),
                          Text(_speedLimit == 0 ? 'Unlimited' : '$_speedLimit KB/s',
                              style: const TextStyle(color: redSoft, fontWeight: FontWeight.w900, fontSize: 15)),
                        ]),
                        Slider(
                          value: _speedLimit.clamp(0, 10000).toDouble(),
                          min: 0,
                          max: 10000,
                          divisions: 40,
                          label: _speedLimit == 0 ? 'Unlimited' : '$_speedLimit KB/s',
                          onChanged: (v) => _change(() => _speedLimit = v.round()),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _wifiOnly,
                          activeThumbColor: Colors.white,
                          activeTrackColor: red,
                          title: const Text('Wi-Fi only', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
                          subtitle: Text(
                            _metered ? 'You are on a metered connection right now.' : 'Pause downloads on mobile data.',
                            style: const TextStyle(color: muted, fontSize: 13),
                          ),
                          onChanged: (v) => _change(() => _wifiOnly = v),
                        ),
                      ]),
                      _card('Storage', Icons.folder_outlined, [
                        const Text('Download location', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
                        const SizedBox(height: 4),
                        Text(_downloadDir, style: const TextStyle(color: muted, fontSize: 13)),
                        const SizedBox(height: 14),
                        const Text('Streaming cache', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
                        const SizedBox(height: 4),
                        Text(_cacheDir.isEmpty ? 'Managed by Android' : _cacheDir, style: const TextStyle(color: muted, fontSize: 13)),
                        const SizedBox(height: 12),
                        const Text('Android manages these folders, so they cannot be changed in this build.',
                            style: TextStyle(color: muted, fontSize: 12.5, height: 1.4)),
                      ]),
                      const SizedBox(height: 4),
                      const Center(child: BrandMark(size: 38)),
                      const SizedBox(height: 10),
                      Center(
                        child: Text('NIGHTFLIX • ANDROID',
                            style: TextStyle(color: Colors.white.withValues(alpha: .35), fontSize: 11, letterSpacing: 2.4)),
                      ),
                    ]),
        ),
      );
}
