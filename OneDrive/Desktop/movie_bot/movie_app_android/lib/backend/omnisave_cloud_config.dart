import 'package:supabase_flutter/supabase_flutter.dart';

/// NightFlix-only Supabase configuration supplied at build/run time.
/// Never substitute credentials from another app or project.
class OmniSaveCloudConfig {
  static bool _initialized = false;
  static bool get isReady => _initialized;
  static const projectUrl = String.fromEnvironment('NIGHTFLIX_SUPABASE_URL');
  static const publishableKey =
      String.fromEnvironment('NIGHTFLIX_SUPABASE_PUBLISHABLE_KEY');

  static bool get isConfigured =>
      projectUrl.startsWith('https://') && publishableKey.isNotEmpty;

  static Future<void> initialize() async {
    if (!isConfigured) return;
    await Supabase.initialize(
      url: projectUrl,
      anonKey: publishableKey,
    );
    _initialized = true;
  }
}
