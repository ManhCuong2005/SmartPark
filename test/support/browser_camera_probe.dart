// Browser integration target only; never used by the shipped app.
import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:js_interop';
import 'package:smartpark/data/scan_feedback.dart';
import 'package:smartpark/presentation/features/staff/automatic_scanner_screen.dart';
import 'package:smartpark/presentation/park_controller.dart';
import 'test_repository.dart';

@JS('testBookingActive')
external JSBoolean get _bookingActive;

class _Repository extends TestRepository {
  _Repository() : super(staff: true);
  @override
  Future<Json> execute(String id, String kind, Json payload) async {
    if (kind == 'kiosk.open') return {'session_id': id, ...payload};
    if (kind != 'kiosk.scan') throw StateError('Unexpected command: $kind');
    debugPrint('KIOSK_SCAN:${jsonEncode(payload)}');
    if (!_bookingActive.toDart) {
      throw const ParkFailure('No ticket', code: 'VALID_TICKET_REQUIRED');
    }
    return {
      'action': payload['direction'] == 'entry' ? 'entered' : 'exited',
      'booking': {
        ...fixture().rows('bookings').single,
        'vehicle_kind': 'car',
        'status': payload['direction'] == 'entry' ? 'parked' : 'completed',
      },
    };
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  WidgetsBinding.instance.ensureSemantics();
  final state = ParkController(_Repository(), monitorConnectivity: false);
  await state.initialize();
  runApp(
    MaterialApp(
      home: StaffScannerScreen(
        repository: state,
        feedbackFactory: DeviceScanFeedback.new,
      ),
    ),
  );
}
