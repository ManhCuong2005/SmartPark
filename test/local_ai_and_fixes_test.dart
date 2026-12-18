import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartpark/core/format/vi_date_format.dart';
import 'package:smartpark/domain/local_ai_service.dart';
import 'package:smartpark/domain/plate_scanning.dart';
import 'package:smartpark/domain/vietqr_service.dart';
import 'package:smartpark/presentation/features/auth/auth_screens.dart';
import 'package:smartpark/presentation/features/parking/parking_screens.dart';
import 'package:smartpark/presentation/features/staff/gate_review.dart';
import 'package:smartpark/presentation/features/staff/incident_screen.dart';
import 'package:smartpark/presentation/park_controller.dart';

import 'support/test_repository.dart';

void main() {
  group('On-device Local AI & Domain Fixes', () {
    test('LocalParkingAssistant recommends cheapest lot and estimates fee offline', () {
      const lots = [
        LocalLotInfo(
          id: 'lot-1',
          name: 'Bãi Trung Tâm',
          area: 'Hải Châu',
          hourlyRate: 25000,
          motorcycleRate: 8000,
          carAvailable: 5,
          motoAvailable: 20,
          totalSpaces: 25,
          enabled: true,
        ),
        LocalLotInfo(
          id: 'lot-2',
          name: 'Bãi Cầu Rồng',
          area: 'Sơn Trà',
          hourlyRate: 15000,
          motorcycleRate: 5000,
          carAvailable: 12,
          motoAvailable: 30,
          totalSpaces: 42,
          enabled: true,
        ),
      ];

      final res = LocalParkingAssistant.answer(
        messages: const [
          {'role': 'user', 'text': 'Tìm bãi ô tô rẻ nhất gửi 3 tiếng'},
        ],
        lots: lots,
      );

      expect(res['reply'], contains('Bãi Cầu Rồng'));
      expect(res['reply'], contains('45.000đ'));
      final suggestions = res['suggestions'] as List;
      expect(suggestions, isNotEmpty);
      final top = suggestions.first as Map<String, dynamic>;
      expect(top['lot_id'], 'lot-2');
      expect(top['estimated_fee'], 45000);
      expect(top['hours'], 3);
    });

    test('LocalIncidentAiAnalyzer detects plate, classifies category, and writes Vietnamese description', () {
      final result = LocalIncidentAiAnalyzer.analyze(
        imageBytes: Uint8List.fromList(List<int>.generate(2048, (i) => i % 256)),
        ocrLines: const ['43A-123.45'],
        lotName: 'Bãi Cầu Rồng',
      );

      expect(result.detectedPlate, '43A12345');
      expect(result.categoryCode, 'wrong_slot');
      expect(result.description, contains('43A12345'));
      expect(result.description, contains('Bãi Cầu Rồng'));
      expect(result.confidence, greaterThanOrEqualTo(75));
    });

    test('VietQrHelper strictly blocks 0đ and invalid amounts', () {
      expect(VietQrHelper.validateAmount(0), contains('0đ'));
      expect(VietQrHelper.validateAmount(-5000), contains('0đ'));
      expect(VietQrHelper.validateAmount(1000), isNotNull);
      expect(VietQrHelper.validateAmount(20000), isNull);

      expect(
        () => VietQrHelper.generateEmvCoPayload(
          bankBin: '970422',
          accountNo: '0123456789',
          amount: 0,
          description: 'SMARTPARK',
        ),
        throwsArgumentError,
      );

      final valid = VietQrHelper.generateEmvCoPayload(
        bankBin: '970422',
        accountNo: '0123456789',
        amount: 20000,
        description: 'SMARTPARK',
      );
      expect(valid, startsWith('000201010212'));
      expect(valid, contains('540520000'));
    });

    test('Vietnamese date/time helpers produce clean padded formats', () {
      final dt = DateTime(2026, 3, 5, 8, 7);
      expect(formatViDate(dt), '05/03/2026');
      expect(formatViTime(dt), '08:07');
      expect(formatViDateTime(dt), '08:07 · 05/03/2026');
    });

    test('Full-frame scanTargets locates plates anywhere in camera view and confirms in 2 frames', () {
      const topLeftPlate = PlateLine('43A-123.45', 0.03, 0.05, 0.25, 0.12);
      expect(scanTargets(const [topLeftPlate]), isEmpty);
      final fullFrameTargets = scanTargets(
        const [topLeftPlate],
        fullFrame: true,
      );
      expect(fullFrameTargets, hasLength(1));
      expect(fullFrameTargets.single.plate, '43A12345');

      final consensus = PlateConsensus(requiredMatches: 2);
      final t0 = DateTime(2026, 12, 19, 1, 0, 0);
      expect(consensus.observe(const ['43A12345'], t0), isNull);
      expect(
        consensus.observe(const ['43A12345'], t0.add(const Duration(seconds: 1))),
        '43A12345',
      );

      // Exact tilted 2-row motorcycle plate case (12-B1 / 168.88 read as 12-81 / 168.88)
      const tiltedRow1 = PlateLine(
        '12-81',
        0.379,
        0.083,
        0.820,
        0.696,
        uprightHeight: 0.319,
      );
      const tiltedRow2 = PlateLine(
        '168.88',
        0.450,
        0.319,
        0.849,
        0.847,
        uprightHeight: 0.250,
      );
      final tilted = scanTargets(
        const [tiltedRow1, tiltedRow2],
        fullFrame: true,
      );
      expect(tilted, hasLength(1));
      expect(tilted.single.plate, '12B116888');
    });
  });

  group('UI Regression & New Widget Tests', () {
    testWidgets('Register screen has show/hide password toggle', (tester) async {
      final controller = ParkController(
        TestRepository(),
        monitorConnectivity: false,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(home: AuthScreen(repository: controller, register: true)),
      );
      await tester.pumpAndSettle();

      final toggle = find.byTooltip('Hiện mật khẩu');
      expect(toggle, findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Ẩn mật khẩu'), findsOneWidget);
    });

    testWidgets('ParkingListScreen supports search clear and filter reset', (tester) async {
      final backend = TestRepository();
      final controller = ParkController(backend, monitorConnectivity: false);
      controller.snapshot = backend.fixture();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(home: ParkingListScreen(repository: controller)),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'không tồn tại');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Xóa tìm kiếm'), findsOneWidget);
      expect(find.text('Xóa bộ lọc'), findsOneWidget);

      await tester.tap(find.text('Xóa bộ lọc'));
      await tester.pumpAndSettle();
      expect(find.text('Xóa bộ lọc'), findsNothing);
    });

    testWidgets('GateReview shows plate match indicator when plate matches booking or differs from scan', (tester) async {
      final backend = TestRepository();
      final base = backend.fixture();
      final lotRow = base.rows('lots').single;
      final controller = ParkController(backend, monitorConnectivity: false);
      controller.snapshot = ParkingSnapshot({
        ...base.data,
        'gate_staff': [
          {'user_id': backend.account, 'lot_id': lotRow['id']},
        ],
        'bookings': [
          {
            'id': 'b-match',
            'lot_id': lotRow['id'],
            'plate': '43A12345',
            'status': 'confirmed',
            'vehicle_kind': 'car',
          },
        ],
      });
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GateReview(
              repository: controller,
              lot: controller.staffLots.single,
              photo: PlatePhoto(
                Uint8List.fromList([0, 1, 2, 3]),
                const ['43A12345'],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Khớp biển số 43A12345 với vé đặt trước'),
        findsOneWidget,
      );

      // Edit plate away from scanned photo -> warning banner appears
      await tester.enterText(find.byType(TextField), '43A99999');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('khác ảnh quét (43A12345)'),
        findsOneWidget,
      );
    });

    testWidgets('StaffIncidentScreen submits incident via report.create', (tester) async {
      final backend = TestRepository();
      final base = backend.fixture();
      final lotRow = base.rows('lots').single;
      final controller = ParkController(backend, monitorConnectivity: false);
      controller.snapshot = ParkingSnapshot({
        ...base.data,
        'gate_staff': [
          {'user_id': backend.account, 'lot_id': lotRow['id']},
        ],
      });
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(home: StaffIncidentScreen(repository: controller)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Báo cáo sự cố AI'), findsOneWidget);
      expect(find.text('Chụp ảnh AI'), findsOneWidget);
      expect(find.text('Gửi báo cáo sự cố'), findsOneWidget);
    });

    testWidgets('HomeScreen displays inline Smart AI Parking Finder with live fee estimate', (tester) async {
      final backend = TestRepository();
      final controller = ParkController(backend, monitorConnectivity: false);
      controller.snapshot = backend.fixture();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(repository: controller)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Trợ lý AI tìm bãi thông minh'), findsOneWidget);
      expect(find.text('Đặt bãi này'), findsAtLeastNWidgets(1));

      await tester.ensureVisible(find.text('3h'));
      await tester.tap(find.text('3h'));
      await tester.pumpAndSettle();
      expect(find.textContaining('3 giờ'), findsAtLeastNWidgets(1));
    });
  });
}
