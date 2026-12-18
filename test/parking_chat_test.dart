import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartpark/app/providers.dart';
import 'package:smartpark/app/smartpark_app.dart';
import 'package:smartpark/presentation/features/chat/parking_chat_screen.dart';
import 'package:smartpark/presentation/park_controller.dart';

import 'support/test_payos_repository.dart';
import 'support/test_repository.dart';

void main() {
  setUpAll(() async {
    await (FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    await (FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  testWidgets('failed messages stay visible and retry without duplication', (
    tester,
  ) async {
    final controller = ParkController(
      TestRepository(),
      monitorConnectivity: false,
    );
    addTearDown(controller.dispose);
    final requests = <List<String>>[];
    const question = 'cầu rồng đồ còn chỗ ko';
    await tester.pumpWidget(
      MaterialApp(
        home: ParkingChatScreen(
          repository: controller,
          send: (messages) async {
            requests.add(
              messages.map((message) => message['text'] as String).toList(),
            );
            if (requests.length == 1 || requests.length == 3) {
              throw const ParkFailure('Chưa tải được số chỗ trống.');
            }
            return {'reply': 'Đã kiểm tra.'};
          },
        ),
      ),
    );

    Future<void> send(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.tap(find.byTooltip('Gửi tin nhắn'));
      await tester.pumpAndSettle();
    }

    await send(question);
    expect(find.text(question), findsOneWidget);
    expect(find.text('Chưa tải được số chỗ trống.'), findsOneWidget);
    await tester.tap(find.text('Gửi lại'));
    await tester.pumpAndSettle();
    expect(find.text(question), findsOneWidget);
    expect(find.text('Đã kiểm tra.'), findsOneWidget);
    expect(requests, [
      [question],
      [question],
    ]);

    await send('Bãi khác còn chỗ không?');
    await send('Xem giá bãi Cầu Rồng');
    expect(requests.last, [question, 'Đã kiểm tra.', 'Xem giá bãi Cầu Rồng']);
    expect(find.text('Bãi khác còn chỗ không?'), findsOneWidget);
  });

  testWidgets(
    'mobile chat opens from the home shortcut, fits the keyboard and confirms payment',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      final backend = TestRepository();
      final controller = ParkController(backend, monitorConnectivity: false);
      final snapshot = backend.fixture();
      controller.snapshot = snapshot;
      final lot = snapshot.rows('lots').single;
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      final start = DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 8);
      final end = start.add(const Duration(hours: 2));
      final result = {
        'lot': {'id': lot['id'], 'name': lot['name'], 'area': lot['area']},
        'start': start.toUtc().toIso8601String(),
        'end': end.toUtc().toIso8601String(),
        'kind': 'car',
        'current': false,
      };
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            parkControllerProvider.overrideWith((ref) => controller),
            payosTopupRepositoryProvider.overrideWithValue(
              TestPayosRepository(),
            ),
            parkingChatProvider.overrideWithValue((messages) async {
              if (messages.length == 1) {
                return {...result, 'intent': 'availability'};
              }
              expect(messages[1]['text'], contains('1 chỗ ô tô'));
              return {...result, 'intent': 'booking'};
            }),
          ],
          child: const SmartParkApp(initialRoute: '/home'),
        ),
      );
      await tester.pumpAndSettle();

      final launcher = find.text('Trợ lý');
      expect(launcher.hitTestable(), findsOneWidget);
      expect(find.text('Chat với SmartPark'), findsNothing);
      await tester.tap(launcher);
      await tester.pumpAndSettle();

      final panel = find.byType(ParkingChatScreen);
      final close = find.byTooltip('Đóng chat');
      expect(tester.getSize(panel).height, closeTo(844 * 0.7, 1));
      expect(tester.getCenter(close).dx, greaterThan(195));
      tester.view.viewInsets = const FakeViewPadding(bottom: 330);
      await tester.pumpAndSettle();
      expect(tester.getRect(panel).bottom, closeTo(844 - 330, 1));
      expect(
        tester.getRect(find.byType(TextField)).bottom,
        lessThan(844 - 330),
      );
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();

      Future<void> send(String text) async {
        await tester.enterText(find.byType(TextField), text);
        await tester.tap(find.byTooltip('Gửi tin nhắn'));
        await tester.pumpAndSettle();
      }

      await send('Ngày mai Test Parking còn chỗ ô tô không?');
      expect(find.textContaining('Còn 1 chỗ ô tô'), findsOneWidget);
      expect(find.text('Xem phí và thanh toán'), findsNothing);
      await send('Đặt chỗ khung giờ đó cho tôi');
      final open = find.text('Xem phí và thanh toán');
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(backend.executions, 0);
      expect(controller.startsAt, start);
      expect(controller.endsAt, end);

      final wallet = find.text('Số dư gửi xe');
      await tester.ensureVisible(wallet);
      await tester.tap(wallet);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Thanh toán ${money(30000)}'));
      await tester.pumpAndSettle();
      expect(backend.executions, 1);
      expect(find.textContaining('Đã đặt chỗ thành công'), findsOneWidget);
      expect(find.text('Xem vé'), findsOneWidget);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(launcher, findsOneWidget);
    },
  );
}
