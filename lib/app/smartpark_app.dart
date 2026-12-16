import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../presentation/park_controller.dart';
import '../presentation/sync_queue_screen.dart';
import 'providers.dart';
import '../shared/widgets/park_widgets.dart';
import '../presentation/features/auth/auth_screens.dart';
import '../presentation/features/parking/parking_screens.dart';
import '../presentation/features/booking/booking_screens.dart';
import '../presentation/features/tickets/ticket_screens.dart';
import '../presentation/features/account/account_screens.dart';
import '../presentation/features/staff/staff_screens.dart';
import '../presentation/features/staff/incident_screen.dart';

class SmartParkApp extends ConsumerWidget {
  const SmartParkApp({super.key, this.staff = false, this.initialRoute});
  final bool staff;
  final String? initialRoute;

  static final ThemeData _lightTheme = parkTheme();
  static final ThemeData _darkTheme = parkTheme(dark: true);

  Widget _guard(
    BuildContext context,
    ParkController repository,
    Widget view, {
    bool staffOnly = false,
  }) {
    if (!repository.signedIn) {
      return AuthScreen(repository: repository, staff: staffOnly || staff);
    }
    if (staffOnly && !repository.canStaff) {
      return ParkPage(
        child: Column(
          children: [
            const PageHeading('Chưa được phân công'),
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Chủ bãi cần cấp quyền cho tài khoản này.'),
            ),
            TextButton(
              onPressed: () => runAction(context, repository.signOut),
              child: const Text('Đăng xuất'),
            ),
          ],
        ),
      );
    }
    return view;
  }

  Widget _route(
    Widget Function(BuildContext context, ParkController repository) builder,
  ) => Consumer(
    builder: (context, ref, _) {
      final repository = ref.watch(parkControllerProvider);
      return builder(context, repository);
    },
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final initialSignedIn = ref.read(parkControllerProvider).signedIn;

    return MaterialApp(
      title: staff ? 'SmartPark Staff' : 'SmartPark',
      debugShowCheckedModeBanner: false,
      theme: _lightTheme,
      darkTheme: _darkTheme,
      themeMode: ref.watch(themeModeProvider),
      initialRoute:
          initialRoute ??
          (initialSignedIn
              ? (staff ? '/staff/home' : '/home')
              : (staff ? '/staff/login' : '/')),
      builder:
          (context, child) => Column(
            children: [
              const _SyncStatusBanner(),
              Expanded(child: child ?? const SizedBox.shrink()),
            ],
          ),
      routes: <String, WidgetBuilder>{
        '/': (_) => const SplashScreen(),
        '/onboarding': (_) => const OnboardingScreen(),
        '/login': (_) => _route((_, r) => AuthScreen(repository: r)),
        '/register':
            (_) => _route((_, r) => AuthScreen(repository: r, register: true)),
        '/staff/login':
            (_) => _route((_, r) => AuthScreen(repository: r, staff: true)),
        '/home':
            (_) => _route((c, r) => _guard(c, r, HomeScreen(repository: r))),
        '/parking/map':
            (_) =>
                _route((c, r) => _guard(c, r, ParkingMapScreen(repository: r))),
        '/parking/list':
            (_) => _route(
              (c, r) => _guard(c, r, ParkingListScreen(repository: r)),
            ),
        '/parking/detail':
            (_) => _route(
              (c, r) => _guard(c, r, ParkingDetailScreen(repository: r)),
            ),
        '/ai/assistant':
            (_) => _route(
              (c, r) => _guard(c, r, CustomerAiAssistantScreen(repository: r)),
            ),
        '/booking/slots':
            (_) => _route(
              (c, r) => _guard(c, r, SlotSelectionScreen(repository: r)),
            ),
        '/booking/time':
            (_) => _route(
              (c, r) => _guard(c, r, TimeSelectionScreen(repository: r)),
            ),
        '/booking/confirm':
            (_) => _route(
              (c, r) => _guard(c, r, BookingConfirmationScreen(repository: r)),
            ),
        '/booking/payment':
            (_) => _route((c, r) => _guard(c, r, PaymentScreen(repository: r))),
        '/tickets/qr':
            (_) => _route((c, r) => _guard(c, r, TicketScreen(repository: r))),
        '/tickets':
            (_) => _route(
              (c, r) => _guard(c, r, TicketHistoryScreen(repository: r)),
            ),
        '/vehicles':
            (_) =>
                _route((c, r) => _guard(c, r, VehiclesScreen(repository: r))),
        '/profile':
            (_) => _route((c, r) => _guard(c, r, ProfileScreen(repository: r))),
        '/notifications':
            (_) => _route(
              (c, r) => _guard(c, r, NotificationsScreen(repository: r)),
            ),
        '/profile/edit':
            (_) => _route(
              (c, r) => _guard(c, r, ProfileEditScreen(repository: r)),
            ),
        '/help': (_) => const HelpScreen(),
        '/sync':
            (_) =>
                _route((c, r) => _guard(c, r, SyncQueueScreen(repository: r))),
        '/staff/home':
            (_) => _route(
              (c, r) =>
                  _guard(c, r, StaffHomeScreen(repository: r), staffOnly: true),
            ),
        '/staff/scan':
            (_) => _route(
              (c, r) => _guard(
                c,
                r,
                StaffScannerScreen(repository: r),
                staffOnly: true,
              ),
            ),
        '/staff/confirm':
            (_) => _route(
              (c, r) => _guard(
                c,
                r,
                StaffConfirmationScreen(repository: r),
                staffOnly: true,
              ),
            ),
        '/staff/slots':
            (_) => _route(
              (c, r) => _guard(
                c,
                r,
                StaffSlotsScreen(repository: r),
                staffOnly: true,
              ),
            ),
        '/staff/incidents':
            (_) => _route(
              (c, r) => _guard(
                c,
                r,
                StaffIncidentScreen(repository: r),
                staffOnly: true,
              ),
            ),
        '/staff/account':
            (_) => _route(
              (c, r) => _guard(
                c,
                r,
                StaffAccountScreen(repository: r),
                staffOnly: true,
              ),
            ),
      },
    );
  }
}

class _SyncStatusBanner extends ConsumerWidget {
  const _SyncStatusBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(
      parkControllerProvider.select(
        (c) => (
          signedIn: c.signedIn,
          online: c.online,
          message: c.error ?? c.freshness,
        ),
      ),
    );
    if (!status.signedIn) return const SizedBox.shrink();
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: SafeArea(
        bottom: false,
        child: Row(
          children: [
            const SizedBox(width: 8),
            Icon(
              status.online ? Icons.cloud_done : Icons.cloud_off,
              size: 16,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                status.message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.sync, semanticLabel: 'Đồng bộ'),
              onPressed: () => ref.read(parkControllerProvider).refresh(),
            ),
          ],
        ),
      ),
    );
  }
}
