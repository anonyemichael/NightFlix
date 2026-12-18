import 'package:supabase_flutter/supabase_flutter.dart';

/// NightFlix-only Supabase client configuration.
///
/// The publishable key is designed for client apps and is protected by the
/// project's Row Level Security policies. Never place a service-role/secret
/// key in this file.
class OmniSaveCloudConfig {
  static bool _initialized = false;
  static bool get isReady => _initialized;

  static const projectUrl = String.fromEnvironment(
    'NIGHTFLIX_SUPABASE_URL',
    defaultValue: 'https://omohksrscdnxhdloalbg.supabase.co',
  );
  static const publishableKey = String.fromEnvironment(
    'NIGHTFLIX_SUPABASE_PUBLISHABLE_KEY',
    defaultValue: 'sb_publishable_vmk1RGGJUrqBztoOZhVdbQ_7sLDc1Ar',
  );

  static bool get isConfigured =>
      projectUrl.startsWith('https://') && publishableKey.startsWith('sb_publishable_');

  static Future<void> initialize() async {
    if (!isConfigured || _initialized) return;
    await Supabase.initialize(
      url: projectUrl,
      anonKey: publishableKey,
    );
    _initialized = true;
  }
}
