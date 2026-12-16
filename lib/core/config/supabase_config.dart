import 'package:flutter/foundation.dart';

abstract final class SupabaseConfig {
  // Both values are public client configuration, never privileged credentials.
  static const url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://odpxmbkzdqutxitsdfaw.supabase.co',
  );
  static const publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
    defaultValue: 'sb_publishable_FW7A4HEtGwng-PPHQVZzsg_6WQx6Zd0',
  );
  static const _configuredAiUrl = String.fromEnvironment(
    'SMARTPARK_AI_URL',
    defaultValue: '',
  );

  /// Returns an explicit AI server URL or defaults to the local AI proxy on
  /// localhost web / debug builds so local ONNX & AI runs without Supabase Cloud Edge Functions.
  static String? get aiUrl {
    if (_configuredAiUrl.isNotEmpty) return _configuredAiUrl;
    if (kIsWeb) {
      final host = Uri.base.host;
      if (host == '127.0.0.1' || host == 'localhost') {
        return 'http://127.0.0.1:8787/smartpark-ai';
      }
    }
    if (!kDebugMode) return null;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:8787/smartpark-ai';
    }
    return 'http://127.0.0.1:8787/smartpark-ai';
  }
}
