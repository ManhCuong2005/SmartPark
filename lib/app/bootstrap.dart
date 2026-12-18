import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/config/supabase_config.dart';
import 'providers.dart';
import 'smartpark_app.dart';

Future<ThemeMode> _loadSavedThemeMode() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(themeModePrefsKey);
    return switch (saved) {
      'dark' => ThemeMode.dark,
      'light' => ThemeMode.light,
      _ => ThemeMode.system,
    };
  } catch (_) {
    return ThemeMode.system;
  }
}

Future<void> bootstrap({bool staff = false, bool kiosk = false}) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final savedTheme = await _loadSavedThemeMode();
    await Supabase.initialize(
      url: SupabaseConfig.url,
      publishableKey: SupabaseConfig.publishableKey,
    );
    runApp(
      ProviderScope(
        overrides: [themeModeProvider.overrideWith((ref) => savedTheme)],
        child: SmartParkApp(staff: staff, kiosk: kiosk),
      ),
    );
  } catch (e) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'Không khởi tạo được SmartPark. Kiểm tra cấu hình và khởi động lại.\n$e',
              ),
            ),
          ),
        ),
      ),
    );
  }
}
