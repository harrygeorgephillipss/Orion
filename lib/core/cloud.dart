import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'keystore.dart';

/// EIDOS Cloud is the person's own Supabase project. Its URL and public anon
/// key can be built in (`--dart-define`) or pasted in the app at runtime.
class CloudConfig {
  static SupabaseClient? client;
  static String url = '';
  static String anonKey = '';

  static const _envUrl = String.fromEnvironment('SUPABASE_URL');
  static const _envKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  static Future<void> init(KeyStore keys) async {
    url = (await keys.read('supabase_url')) ?? _envUrl;
    anonKey = (await keys.read('supabase_key')) ?? _envKey;
    if (client != null || url.isEmpty || anonKey.isEmpty) return;
    try {
      await Supabase.initialize(url: url, anonKey: anonKey);
      client = Supabase.instance.client;
    } catch (e) {
      debugPrint('EIDOS: cloud init failed: $e');
    }
  }

  /// Saves the project details. Returns false when the app must restart for a
  /// changed project to take effect.
  static Future<bool> configure(KeyStore keys, String newUrl, String newKey) async {
    await keys.write('supabase_url', newUrl.trim());
    await keys.write('supabase_key', newKey.trim());
    if (client != null) return false;
    await init(keys);
    return client != null;
  }

  static String? get userId => client?.auth.currentUser?.id;
}
