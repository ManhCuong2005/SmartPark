// Composition root: Presentation depends on Domain contracts; only this module
// selects concrete Supabase/Drift/platform implementations.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/local/parking_database.dart';
import '../data/payos_topup_repository.dart';
import '../data/plate_recognizer.dart';
import '../data/device_location_service.dart';
import '../data/map_tile_provider.dart';
import '../data/firebase_device_notifications.dart';
import '../data/supabase_parking_repository.dart';
import '../domain/local_ai_service.dart';
import '../domain/parking_repository.dart';
import '../domain/location_service.dart';
import '../presentation/park_controller.dart';

const themeModePrefsKey = 'smartpark_theme_mode';

Future<void> setAppThemeMode(WidgetRef ref, ThemeMode mode) async {
  ref.read(themeModeProvider.notifier).state = mode;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(themeModePrefsKey, mode.name);
  } catch (_) {
    // Ignore storage restriction on ephemeral web contexts.
  }
}

final parkingRepositoryProvider = Provider<ParkingRepository>(
  (ref) =>
      SupabaseParkingRepository(Supabase.instance.client, ParkingDatabase()),
);
final payosTopupRepositoryProvider = Provider(
  (ref) => PayosTopupRepository(Supabase.instance.client),
);

/// Trợ lý AI chạy trực tiếp trên thiết bị (không cần API key, không gọi Cloud AI).
final parkingChatProvider = Provider<Future<Json> Function(List<Json>)>((ref) {
  return (messages) async {
    final controller = ref.read(parkControllerProvider);
    final capRows = controller.snapshot.rows('capacities');
    int remainingFor(String lotId, String kind, int fallback) {
      for (final row in capRows) {
        if (row['lot_id'] == lotId && row['vehicle_kind'] == kind) {
          final rem = (row['remaining'] as num?)?.toInt();
          if (rem != null) return rem;
        }
      }
      return fallback;
    }

    final lots =
        controller.lots
            .map(
              (l) => LocalLotInfo(
                id: l.id,
                name: l.name,
                area: l.area,
                hourlyRate: l.hourlyRate,
                motorcycleRate:
                    l.motorcycleRate > 0 ? l.motorcycleRate : l.hourlyRate,
                carAvailable: remainingFor(l.id, 'car', l.spaces),
                motoAvailable: remainingFor(l.id, 'motorcycle', l.spaces),
                totalSpaces: l.spaces,
                enabled: true,
                latitude: l.latitude,
                longitude: l.longitude,
              ),
            )
            .toList();
    return LocalParkingAssistant.answer(messages: messages, lots: lots);
  };
});

final parkControllerProvider = ChangeNotifierProvider<ParkController>((ref) {
  final controller = ParkController(
    ref.watch(parkingRepositoryProvider),
    plateService: PlateRecognizer(),
    deviceNotifications: FirebaseDeviceNotifications(Supabase.instance.client),
  );
  unawaited(controller.initialize());
  return controller;
});
final themeModeProvider = StateProvider<ThemeMode>((ref) => ThemeMode.system);
final appNavigatorKeyProvider = Provider((ref) => GlobalKey<NavigatorState>());
final locationServiceProvider = Provider<LocationService>(
  (ref) => DeviceLocationService(),
);
final mapTileProviderFactoryProvider = Provider<TileProvider Function()>(
  (ref) => createParkingTileProvider,
);
