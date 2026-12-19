import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smartpark/core/theme/park_theme.dart';
import 'package:smartpark/domain/plate_scanning.dart';
import 'package:smartpark/presentation/features/staff/staff_gate_screen.dart';
import 'package:smartpark/presentation/park_controller.dart';
import 'support/test_repository.dart';

class GateBackend extends TestRepository {
  final commits = <String>[];
  final previews = <Json>[];
  final parked = <String>{};
  ParkFailure? lookupFailure;
  bool loseAck = false;
  String method = 'cash';

  @override
  ParkingSnapshot fixture() {
    final base = super.fixture();
    final lot = base.rows('lots').single;
    return ParkingSnapshot({
      ...base.data,
      'lots': [
        {...lot, 'name': 'Công viên 29/3'},
      ],
      'gate_staff': [
        {'user_id': account, 'lot_id': lot['id']},
      ],
      'bookings': [],
    });
  }

  @override
  Future<Json> execute(String id, String kind, Json payload) async {
    final entry = payload['direction'] == 'entry';
    final plate = payload['plate'] as String;
    if (kind == 'gate.preview') {
      previews.add(payload);
      if (lookupFailure != null) throw lookupFailure!;
      if (!entry && !parked.contains(plate)) {
        throw const ParkFailure('Chưa vào bãi', code: 'ENTRY_REQUIRED');
      }
      if (method == 'cash' && entry && payload['vehicle_kind'] == null) {
        throw const ParkFailure('Chọn loại xe', code: 'GATE_KIND_REQUIRED');
      }
      return {
        ...payload,
        'method': method,
        'vehicle_kind': payload['vehicle_kind'] ?? 'car',
        'rate': 15000,
        'fee': entry || method == 'prepaid' ? 0 : 30000,
        if (!entry) 'checked_in_at': '2026-12-18T10:30:00Z',
      };
    }
    expect(kind, 'gate.commit');
    expect(payload['direction'], (payload['quote'] as Json)['direction']);
    expect(payload['cash_received'], !entry && method == 'cash' ? true : null);
    if (entry) {
      parked.add(plate);
    } else {
      parked.remove(plate);
    }
    commits.add(id);
    if (loseAck) {
      loseAck = false;
      throw const ParkFailure('Mất kết nối', retryable: true);
    }
    return {...payload['quote'] as Json, 'recorded_at': '2026-12-18T12:02:00Z'};
  }
}

Future<void> tapLabel(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  test('still OCR keeps complete passes and separates uncertain rows', () {
    expect(photoCandidates(['27-81\n258.88', '27-B1\n258.88']), ['27B125888']);
    expect(photoCandidates(['75-81\n258.88']), ['75B125888']);
    expect(photoCandidates(['75-81\n258.88', '75-B\n258.88']), [
      '75B25888',
      '75B125888',
    ]);
    expect(photoCandidates(['27-B1', '258.88', '27-B1\n8.88']), isEmpty);
    expect(photoCandidates(['27-81\n25888', '27-81\n258.8']), isEmpty);
    expect(photoCandidates(['27A-031.03', '75-A\n145.19']), [
      '27A03103',
      '75A14519',
    ]);
  });

  late GateBackend backend;
  final bytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );
  late List<String> choices;
  late int photos;
  Future<ParkController> mount(
    WidgetTester tester, {
    bool ocrFailed = false,
  }) async {
    backend = GateBackend();
    choices = ['43A12345'];
    photos = 0;
    final state = ParkController(backend, monitorConnectivity: false);
    addTearDown(state.dispose);
    await state.initialize();
    expect(state.canStaff, isFalse);
    expect(state.canOperateGate, isTrue);
    expect(state.staffLots, hasLength(1));
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: parkTheme(),
        home: StaffGateScreen(
          repository: state,
          shutter: () async {
            photos++;
            return PlatePhoto(bytes, choices, ocrFailed: ocrFailed);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    return state;
  }

  testWidgets('OCR errors retain the photo and wait for staff', (tester) async {
    await mount(tester, ocrFailed: true);
    choices = [];
    await tapLabel(tester, 'Chụp biển số');
    expect(find.textContaining('Bộ đọc biển số gặp lỗi'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(backend.previews, isEmpty);
  });

  Future<void> scan(WidgetTester tester) async {
    await tapLabel(tester, 'Chụp biển số');
    await tapLabel(tester, 'Xác nhận biển số');
  }

  testWidgets(
    'one shutter checks the active visit, only confirmation changes it',
    (tester) async {
      await mount(tester);
      expect(find.text('Xe vào'), findsNothing);
      expect(find.text('Xe ra'), findsNothing);
      expect(photos, 0);
      await tapLabel(tester, 'Chụp biển số');
      expect(photos, 1);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '43A12345',
      );
      expect(backend.previews, isEmpty);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(backend.previews, isEmpty);
      await tapLabel(tester, 'Xác nhận biển số');
      expect(backend.previews.map((p) => p['direction']), ['exit', 'entry']);
      expect(backend.previews.last['plate'], '43A12345');
      await tapLabel(tester, 'Ô tô');
      expect(backend.commits, isEmpty);
      await tapLabel(tester, 'Xác nhận xe vào');
      expect(backend.commits, hasLength(1));
      expect(find.text('Đã ghi nhận xe vào'), findsOneWidget);
      await tapLabel(tester, 'Quét xe tiếp theo');
      expect(photos, 1);
      await scan(tester);
      expect(find.text('Kiểm tra xe ra'), findsOneWidget);
      expect(backend.commits, hasLength(1));
      await tapLabel(tester, 'Đã thu 30.000đ · Cho xe ra');
      expect(find.text('Đã ghi nhận xe ra'), findsOneWidget);
      expect(backend.parked, isEmpty);
      await tapLabel(tester, 'Quét xe tiếp theo');
      await scan(tester);
      expect(find.text('Kiểm tra xe vào'), findsOneWidget);
      await tapLabel(tester, 'Chụp lại');
      expect(backend.commits, hasLength(2));
    },
  );

  for (final method in ['cash', 'prepaid', 'wallet']) {
    testWidgets(
      'manual $method exit, a lost acknowledgement reuses the same operation',
      (tester) async {
        await mount(tester);
        backend.method = method;
        backend.loseAck = true;
        backend.parked.add('43A12345');
        await tester.tap(find.byTooltip('Nhập biển số'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '43-A 123.45');
        await tapLabel(tester, 'Kiểm tra biển số');
        expect(backend.previews.single['plate'], '43A12345');
        expect(backend.commits, isEmpty);
        await tapLabel(tester, switch (method) {
          'cash' => 'Đã thu 30.000đ · Cho xe ra',
          'wallet' => 'Trừ ví 30.000đ · Cho xe ra',
          _ => 'Xác nhận xe ra',
        });
        expect(find.text('Đã ghi nhận xe ra'), findsNothing);
        await tapLabel(tester, 'Thử lại cùng lượt');
        expect(backend.commits, hasLength(2));
        expect(backend.commits.first, backend.commits.last);
        expect(find.text('Đã ghi nhận xe ra'), findsOneWidget);
        expect(backend.queued, isEmpty);
      },
    );
  }

  testWidgets(
    'conflicting readings require a choice, correcting a plate invalidates its quote',
    (tester) async {
      final state = await mount(tester);
      backend.method = 'wallet';
      choices = ['43A12345', '43A12346'];
      await tapLabel(tester, 'Chụp biển số');
      expect(backend.previews, isEmpty);
      await tapLabel(tester, '43A12346');
      await tapLabel(tester, 'Xác nhận biển số');
      expect(find.text('Xác nhận xe vào'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '43A12347');
      await tester.pump();
      expect(find.text('Xác nhận xe vào'), findsNothing);
      backend.parked.add('43A12347');
      await tapLabel(tester, 'Xác nhận biển số');
      expect(find.text('Trừ ví 30.000đ · Cho xe ra'), findsOneWidget);
      state.update(() => state.snapshot = ParkingSnapshot.empty);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(backend.commits, isEmpty);
    },
  );

  testWidgets(
    'retake discards OCR, unreadable photos stay available for manual correction',
    (tester) async {
      await mount(tester);
      await tapLabel(tester, 'Chụp biển số');
      await tapLabel(tester, 'Chụp lại');
      choices = [];
      await tapLabel(tester, 'Chụp biển số');
      expect(photos, 2);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tapLabel(tester, 'Xác nhận biển số');
      expect(backend.previews, isEmpty);
      await tester.enterText(find.byType(TextField), '59-X1 123.45');
      await tapLabel(tester, 'Xác nhận biển số');
      expect(backend.previews.last['plate'], '59X112345');
      expect(backend.commits, isEmpty);
    },
  );

  testWidgets('two rows from the same photo need operator approval', (
    tester,
  ) async {
    await mount(tester);
    choices = photoCandidates(['27-81\n258.88', '27-B1\n258.88']);
    await tapLabel(tester, 'Chụp biển số');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '27B125888',
    );
    expect(backend.previews, isEmpty);
    await tapLabel(tester, 'Xác nhận biển số');
    expect(backend.previews.last['plate'], '27B125888');
    expect(backend.commits, isEmpty);
  });

  testWidgets('lookup failure never becomes an entry', (tester) async {
    await mount(tester);
    backend.lookupFailure = const ParkFailure(
      'Sai bãi',
      code: 'VEHICLE_TIME_CONFLICT',
    );
    await scan(tester);
    expect(backend.previews.single['direction'], 'exit');
    expect(find.text('Sai bãi'), findsOneWidget);
    expect(backend.commits, isEmpty);
  });
}
