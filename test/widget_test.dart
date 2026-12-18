import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartpark/app/smartpark_app.dart';
import 'package:smartpark/app/providers.dart';
import 'package:smartpark/presentation/park_controller.dart';
import 'package:smartpark/presentation/features/parking/parking_screens.dart';
import 'support/test_repository.dart';

Future<void> mount(
  WidgetTester tester,
  String route, {
  bool loggedIn = true,
  bool staff = false,
  double width = 390,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = Size(width, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final controller = ParkController(
    TestRepository(loggedIn: loggedIn, staff: staff),
    monitorConnectivity: false,
  );
  await controller.initialize();
  controller.selectedBookingId = '60000000-0000-0000-0000-000000000001';
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        parkControllerProvider.overrideWith((ref) => controller),
        themeModeProvider.overrideWith(
          (ref) =>
              brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
        ),
      ],
      child: SmartParkApp(initialRoute: route, staff: staff),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await (FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    await (FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  testWidgets('protected route shows real login form to signed-out user', (
    tester,
  ) async {
    await mount(tester, '/home', loggedIn: false);
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(find.text('Bạn muốn đỗ xe\nở đâu hôm nay?'), findsNothing);
    await tester.ensureVisible(find.text('Đăng nhập').last);
    await tester.tap(find.text('Đăng nhập').last);
    await tester.pumpAndSettle();
    expect(find.text('Vui lòng nhập Địa chỉ email'), findsOneWidget);
  });
  testWidgets('home only opens the current customer’s active ticket', (
    tester,
  ) async {
    await mount(tester, '/home', brightness: Brightness.dark, width: 320);
    final state = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
    ).read(parkControllerProvider);
    final booking = state.bookings.single;
    state.update(() {
      state.selectedBookingId = null;
      state.snapshot = ParkingSnapshot({
        ...state.snapshot.data,
        'bookings': [
          {
            ...booking,
            'id': 'other',
            'customer_id': 'other',
            'status': 'parked',
          },
          {...booking, 'id': 'old', 'status': 'completed'},
        ],
      });
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Đang gửi xe'), findsNothing);
    expect(find.textContaining('Đã đặt'), findsNothing);
    state.update(
      () =>
          state.snapshot = ParkingSnapshot({
            ...state.snapshot.data,
            'bookings': [
              booking,
              {
                ...booking,
                'status': 'parked',
                'id': 'active',
                'checked_in_at': DateTime.now().toIso8601String(),
              },
            ],
          }),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Đang gửi xe · Test Parking'));
    await tester.pumpAndSettle();
    expect(state.selectedBookingId, 'active');
    expect(find.text('Vé điện tử SmartPark'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home shortcuts open text search and preserve lot selection', (
    tester,
  ) async {
    await mount(tester, '/home');
    expect(find.text('Mở bản đồ').hitTestable(), findsOneWidget);
    expect(find.text('15.000đ/h'), findsOneWidget);
    expect(find.text('5.000đ/h'), findsOneWidget);
    await tester.tap(find.text('Tìm kiếm'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.text('Trang chủ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Parking').last);
    await tester.pumpAndSettle();
    expect(find.text('Đặt chỗ đỗ xe'), findsOneWidget);
  });

  testWidgets('active route reacts to Riverpod data updates and sign-out', (
    tester,
  ) async {
    await mount(tester, '/parking/list');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    final state = container.read(parkControllerProvider);
    final data = Map<String, dynamic>.from(state.snapshot.data);
    final lots = state.snapshot.rows('lots');
    lots.first['name'] = 'Updated from realtime';
    data['lots'] = lots;
    state.update(() => state.snapshot = ParkingSnapshot(data));
    await tester.pumpAndSettle();
    expect(find.text('Updated from realtime'), findsOneWidget);
    await state.signOut();
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNWidgets(2));
  });
  testWidgets(
    'large lot lists build visible cards and refresh remaining spaces',
    (tester) async {
      await mount(tester, '/parking/list');
      final state = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold).first),
      ).read(parkControllerProvider);
      final original = state.snapshot.rows('lots').first;
      state.update(
        () =>
            state.snapshot = ParkingSnapshot({
              ...state.snapshot.data,
              'lots': [
                for (var i = 0; i < 500; i++)
                  {
                    ...original,
                    'id': 'lot$i',
                    'owner_id': i == 499 ? state.userId : 'other',
                    'name': 'Bãi $i',
                  },
              ],
              'capacities': [
                for (var i = 0; i < 500; i++) ...[
                  {'lot_id': 'lot$i', 'remaining': 3},
                  {'lot_id': 'lot$i', 'remaining': 4},
                ],
              ],
            }),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(ParkingCard).evaluate().length,
        inInclusiveRange(1, 15),
      );
      expect(state.staffLots.single.id, 'lot499');
      expect(state.staffLots.single.spaces, 7);
      expect(state.capacities, hasLength(2));
      state.lots.clear();
      expect(state.lots, hasLength(500));
      await tester.enterText(find.byType(TextField), 'Bãi 499');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ParkingCard, 'Bãi 499'), findsOneWidget);
      expect(find.text('7 chỗ trống'), findsOneWidget);
      state.update(
        () =>
            state.snapshot = ParkingSnapshot({
              ...state.snapshot.data,
              'capacities': [],
            }),
      );
      await tester.pumpAndSettle();
      expect(find.text('0 chỗ trống'), findsOneWidget);
    },
  );
  for (final width in [320.0, 390.0, 480.0]) {
    for (final route in [
      '/home',
      '/parking/list',
      '/parking/detail',
      '/booking/capacity',
      '/booking/vehicle-type',
      '/booking/time',
      '/booking/confirm',
      '/booking/payment',
      '/tickets/detail',
      '/tickets',
      '/reports',
      '/vehicles',
      '/profile',
      '/profile/edit',
      '/notifications',
      '/sync',
      '/staff/scan',
    ]) {
      testWidgets('$route responds without overflow at $width', (tester) async {
        await mount(
          tester,
          route,
          width: width,
          staff: route.startsWith('/staff'),
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('dark mode retains readable ticket and form screens', (
    tester,
  ) async {
    await mount(tester, '/tickets/detail', brightness: Brightness.dark);
    expect(
      Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
      Brightness.dark,
    );
    expect(find.text('Vé điện tử SmartPark'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
