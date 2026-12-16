import 'dart:async';
import 'package:flutter/material.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:uuid/uuid.dart';
import '../core/auth_error_handler.dart';
import '../domain/plate_recognition_service.dart';
import '../domain/parking_repository.dart';
import '../domain/models.dart';
import '../domain/parking_rules.dart';
export '../domain/models.dart';

class ParkingLot {
  const ParkingLot(
    this.id,
    this.name,
    this.area,
    this.spaces,
    this.hourlyRate, {
    this.latitude,
    this.longitude,
    this.motorcycleRate = 0,
  });
  final String id, name, area;
  final int spaces, hourlyRate, motorcycleRate;
  final double? latitude, longitude;
  String get distance => 'Cập nhật từ hệ thống';
  Color get tint => const Color(0xFFDBEAF9);
}

class Vehicle {
  const Vehicle(
    this.id,
    this.label,
    this.plate, {
    this.kind = 'car',
    this.isDefault = false,
    this.version = 0,
  });
  final String id, label, plate, kind;
  final bool isDefault;
  final int version;
}

class ParkController extends ChangeNotifier with WidgetsBindingObserver {
  ParkController(
    this.backend, {
    this.monitorConnectivity = true,
    this.plateService,
  }) {
    final now = DateTime.now().add(const Duration(minutes: 5));
    date = DateTime(now.year, now.month, now.day);
    start = TimeOfDay.fromDateTime(now);
    end = TimeOfDay.fromDateTime(now.add(const Duration(hours: 2)));
    endDate = DateTime(
      now.add(const Duration(hours: 2)).year,
      now.add(const Duration(hours: 2)).month,
      now.add(const Duration(hours: 2)).day,
    );
  }
  final ParkingRepository backend;
  final PlateRecognitionService? plateService;
  final bool monitorConnectivity;
  ParkingSnapshot _snapshot = ParkingSnapshot.empty;
  ParkingSnapshot get snapshot => _snapshot;
  set snapshot(ParkingSnapshot value) {
    if (identical(_snapshot, value)) return;
    _snapshot = value;
    _invalidateDerivedCaches();
  }

  // Indexed caches derived from _snapshot + userId (avoids O(L*S) and O(B*L*S) work in build()).
  String? _cacheUserId;
  Json? _profileCache;
  bool? _canStaffCache;
  List<ParkingLot>? _lotsCache;
  Map<String, ParkingLot>? _lotByIdCache;
  Map<String, Json>? _slotByIdCache;
  Map<String, List<Json>>? _slotsByLotCache;
  List<ParkingLot>? _assignedLotsCache;
  List<Vehicle>? _vehiclesCache;
  Set<String>? _favoriteLotIdsCache;
  List<Json>? _parkedCache;

  void _invalidateDerivedCaches() {
    _cacheUserId = null;
    _profileCache = null;
    _canStaffCache = null;
    _lotsCache = null;
    _lotByIdCache = null;
    _slotByIdCache = null;
    _slotsByLotCache = null;
    _assignedLotsCache = null;
    _vehiclesCache = null;
    _favoriteLotIdsCache = null;
    _parkedCache = null;
  }

  void _ensureCacheUser() {
    if (_cacheUserId != userId) {
      _invalidateDerivedCaches();
      _cacheUserId = userId;
    }
  }

  bool _appInBackground = false;
  bool _observingLifecycle = false;
  List<PendingOperation> operations = [];
  List<Json> availabilityRows = [];
  String? selectedLotId, selectedSlotId, selectedBookingId, scannedQr;
  String? error;
  bool loading = false, online = false, _disposed = false;
  String? _lastUserId;
  late DateTime date, endDate;
  late TimeOfDay start, end;
  Timer? _timer, _debounce;
  Future<void>? _refreshing;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  String? get userId => backend.userId;
  bool get signedIn => userId != null;
  String get email => backend.email ?? '';
  Json get profile {
    _ensureCacheUser();
    return _profileCache ??=
        snapshot.rows('profiles').where((p) => p['id'] == userId).firstOrNull ??
        const {};
  }

  String get name => profile['name'] as String? ?? '';
  bool get canStaff {
    _ensureCacheUser();
    return _canStaffCache ??=
        profile['role'] == 'owner' ||
        snapshot
            .rows('memberships')
            .any((m) => m['user_id'] == userId && m['active'] == true);
  }

  DateTime get startsAt =>
      DateTime(date.year, date.month, date.day, start.hour, start.minute);
  DateTime get endsAt =>
      DateTime(endDate.year, endDate.month, endDate.day, end.hour, end.minute);
  int get durationMinutes => endsAt.difference(startsAt).inMinutes;

  Map<String, List<Json>> get _slotsByLot {
    _ensureCacheUser();
    if (_slotsByLotCache != null) return _slotsByLotCache!;
    final grouped = <String, List<Json>>{};
    final byId = <String, Json>{};
    for (final s in snapshot.rows('slots')) {
      final lotId = s['lot_id'] as String?;
      final slotId = s['id'] as String?;
      if (lotId != null) (grouped[lotId] ??= <Json>[]).add(s);
      if (slotId != null) byId[slotId] = s;
    }
    _slotByIdCache = byId;
    return _slotsByLotCache = grouped;
  }

  Json? slotById(String? id) {
    if (id == null || id.isEmpty) return null;
    _slotsByLot;
    return _slotByIdCache?[id];
  }

  List<ParkingLot> get lots {
    _ensureCacheUser();
    if (_lotsCache != null) return _lotsCache!;
    final byLot = _slotsByLot;
    final list = <ParkingLot>[];
    final byId = <String, ParkingLot>{};
    for (final l in snapshot.rows('lots')) {
      final id = l['id'] as String;
      final lotSlots = byLot[id] ?? const <Json>[];
      var enabledCount = 0;
      var usedCount = 0;
      for (final s in lotSlots) {
        if (s['enabled'] == true) {
          enabledCount++;
          if (s['occupied'] == true) usedCount++;
        }
      }
      final item = ParkingLot(
        id,
        l['name'] as String? ?? '',
        l['area'] as String? ?? '',
        (enabledCount - usedCount).clamp(0, enabledCount),
        (l['car_rate'] as num?)?.toInt() ?? 0,
        motorcycleRate: (l['motorcycle_rate'] as num?)?.toInt() ?? 0,
        latitude: (l['latitude'] as num?)?.toDouble(),
        longitude: (l['longitude'] as num?)?.toDouble(),
      );
      list.add(item);
      byId[id] = item;
    }
    _lotByIdCache = byId;
    return _lotsCache = List<ParkingLot>.unmodifiable(list);
  }

  ParkingLot? lotById(String? id) {
    if (id == null || id.isEmpty) return null;
    lots;
    return _lotByIdCache?[id];
  }

  List<ParkingLot> get assignedLots {
    _ensureCacheUser();
    if (_assignedLotsCache != null) return _assignedLotsCache!;
    final uid = userId;
    if (uid == null) return _assignedLotsCache = const [];
    final allowedIds = <String>{};
    for (final m in snapshot.rows('memberships')) {
      if (m['user_id'] == uid && m['active'] == true) {
        final lotId = m['lot_id'] as String?;
        if (lotId != null) allowedIds.add(lotId);
      }
    }
    for (final r in snapshot.rows('lots')) {
      if (r['owner_id'] == uid) {
        final lotId = r['id'] as String?;
        if (lotId != null) allowedIds.add(lotId);
      }
    }
    return _assignedLotsCache = List<ParkingLot>.unmodifiable(
      lots.where((l) => allowedIds.contains(l.id)),
    );
  }

  ParkingLot get lot =>
      lotById(selectedLotId) ??
      (lots.firstOrNull ?? const ParkingLot('', 'Chưa có bãi đỗ', '', 0, 0));
  set lot(ParkingLot value) {
    selectedLotId = value.id;
    selectedSlotId = null;
    availabilityRows = [];
    unawaited(loadAvailability());
  }

  List<Json> get slots =>
      availabilityRows.isNotEmpty
          ? availabilityRows
          : (_slotsByLot[lot.id] ?? const <Json>[]);
  String get slot =>
      slots.where((s) => s['id'] == selectedSlotId).firstOrNull?['code']
          as String? ??
      '';
  set slot(String code) {
    selectedSlotId =
        slots.where((s) => s['code'] == code).firstOrNull?['id'] as String?;
  }

  Set<String> get occupied =>
      slots
          .where((s) => s['occupied'] == true || s['enabled'] == false)
          .map((s) => s['code'] as String)
          .toSet();

  /// Các ô đang trong trạng thái vừa được đặt trước (trong vòng 10 phút gần đây)
  Set<String> get recentlyReserved {
    final tenMinutesAgo = DateTime.now().subtract(const Duration(minutes: 10));
    final slotIds =
        bookings
            .where(
              (b) =>
                  b['lot_id'] == lot.id &&
                  b['status'] == 'confirmed' &&
                  b['created_at'] != null &&
                  DateTime.tryParse(
                        b['created_at'] as String,
                      )?.isAfter(tenMinutesAgo) ==
                      true,
            )
            .map((b) => b['slot_id'] as String)
            .toSet();

    return slots
        .where((s) => slotIds.contains(s['id']))
        .map((s) => s['code'] as String)
        .toSet();
  }

  List<Vehicle> get vehicles {
    _ensureCacheUser();
    return _vehiclesCache ??= List<Vehicle>.unmodifiable(
      snapshot
          .rows('vehicles')
          .where((v) => v['user_id'] == userId && v['deleted'] != true)
          .map(
            (v) => Vehicle(
              v['id'] as String,
              v['label'] as String? ?? '',
              v['plate'] as String? ?? '',
              kind: v['kind'] as String? ?? 'car',
              isDefault: v['is_default'] == true,
              version: (v['version'] as num?)?.toInt() ?? 0,
            ),
          ),
    );
  }

  String? selectedVehicleId;
  Vehicle get vehicle {
    final list = vehicles;
    if (list.isEmpty) return const Vehicle('', 'Chưa có phương tiện', '');
    if (selectedVehicleId != null) {
      for (final v in list) {
        if (v.id == selectedVehicleId) return v;
      }
    }
    for (final v in list) {
      if (v.isDefault) return v;
    }
    return list.first;
  }
  int get total =>
      durationMinutes <= 0
          ? 0
          : (durationMinutes / 60).ceil() *
              (vehicle.kind == 'motorcycle'
                  ? lot.motorcycleRate
                  : lot.hourlyRate);
  List<Json> get bookings => snapshot.rows('bookings');
  Json? get ticket {
    final saved =
        bookings.where((b) => b['id'] == selectedBookingId).firstOrNull;
    if (saved == null) return null;
    var projected = Map<String, dynamic>.from(saved);
    for (final op in operations.where(
      (o) => o.payload['booking_id'] == selectedBookingId,
    )) {
      if (op.state != 'pending') break;
      if (op.kind == 'staff.check_in' && projected['status'] == 'confirmed') {
        projected = {
          ...projected,
          'status': 'parked',
          'checked_in_at': op.payload['occurred_at'],
          'version': (projected['version'] as int) + 1,
          'local_pending': true,
        };
      } else if (op.kind == 'staff.check_out' &&
          projected['status'] == 'parked') {
        projected = {
          ...projected,
          'status': 'completed',
          'checked_out_at': op.payload['occurred_at'],
          'version': (projected['version'] as int) + 1,
          'local_pending': true,
        };
      }
    }
    return projected;
  }

  List<Json> get notifications => snapshot.rows('notifications');
  Future<Json> reportIncident(String lotId, String? bookingId, String category, String description) =>
      backend.reportIncident(lotId, bookingId, category, description);
  Future<Json> analyzeIncidentImage({
    required String imageBase64,
    required String mimeType,
    String? note,
    String? lotName,
  }) => backend.analyzeIncidentImage(
    imageBase64: imageBase64,
    mimeType: mimeType,
    note: note,
    lotName: lotName,
  );
  Future<Json> askCustomerAssistant({
    required String message,
    String? previousInteractionId,
    double? latitude,
    double? longitude,
  }) => backend.askCustomerAssistant(
    message: message,
    previousInteractionId: previousInteractionId,
    latitude: latitude,
    longitude: longitude,
  );
  List<Json> get parked {
    _ensureCacheUser();
    return _parkedCache ??= List<Json>.unmodifiable(
      bookings.where((b) => b['status'] == 'parked'),
    );
  }
  String get freshness {
    if (!online) return 'Ngoại tuyến · dữ liệu đã lưu có thể thay đổi';
    final synced = displayTime(snapshot.data['server_time'] as String?);
    return synced.isEmpty ? 'Đã kết nối' : 'Đã kết nối · cập nhật $synced';
  }
  void update(VoidCallback change) {
    change();
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasBg = _appInBackground;
    _appInBackground =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (wasBg && !_appInBackground && signedIn) {
      unawaited(refresh());
    }
  }

  Future<void> initialize() async {
    _lastUserId = userId;
    try {
      final results = await Future.wait<dynamic>([
        backend.cachedSnapshot(),
        backend.pending(),
      ]);
      snapshot = (results[0] as ParkingSnapshot?) ?? ParkingSnapshot.empty;
      operations = results[1] as List<PendingOperation>;
      _notify();
    } catch (e) {
      error = 'Không mở được bộ nhớ cục bộ: $e';
      _notify();
    }
    _subscriptions.add(
      backend.authChanges.listen((_) {
        if (_lastUserId != userId) {
          snapshot = ParkingSnapshot.empty;
          availabilityRows = [];
          operations = [];
          selectedLotId = null;
          selectedSlotId = null;
          selectedBookingId = null;
          scannedQr = null;
          _lastUserId = userId;
          _notify();
        }
        backend.subscribe();
        unawaited(refresh());
      }),
    );
    _subscriptions.add(
      backend.changes.listen((_) {
        _debounce?.cancel();
        _debounce = Timer(
          const Duration(milliseconds: 400),
          () => unawaited(refresh()),
        );
      }),
    );
    if (monitorConnectivity) {
      WidgetsBinding.instance.addObserver(this);
      _observingLifecycle = true;
      _subscriptions.add(
        Connectivity().onConnectivityChanged.listen((_) {
          if (!_appInBackground && signedIn) unawaited(refresh());
        }),
      );
      _timer = Timer.periodic(const Duration(seconds: 45), (_) {
        if (!_appInBackground && signedIn) unawaited(refresh());
      });
    }
    backend.subscribe();
    await refresh();
  }

  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  Future<void> _refresh() async {
    if (!signedIn || _disposed) return;
    final id = userId;
    try {
      await backend.synchronize();
      final next = await backend.refresh();
      if (userId != id || _disposed) return;
      snapshot = next;
      online = true;
      error = null;
      operations = await backend.pending();
      if (lot.id.isNotEmpty && availabilityRows.isNotEmpty) {
        await loadAvailability(notify: false);
      }
    } catch (e) {
      online = false;
      error = e.toString();
      operations = await backend.pending();
    }
    _notify();
  }

  Future<void> loadAvailability({bool notify = true}) async {
    final id = lot.id;
    if (id.isEmpty || !endsAt.isAfter(startsAt)) return;
    final startTime = startsAt, endTime = endsAt;
    try {
      final next = await backend.availability(id, startTime, endTime);
      if (lot.id == id && startsAt == startTime && endsAt == endTime) {
        availabilityRows = next;
        if (selectedSlotId != null &&
            next.any(
              (s) =>
                  s['id'] == selectedSlotId &&
                  (s['occupied'] == true || s['enabled'] == false),
            )) {
          selectedSlotId = null;
        }
        // Attach availability metadata to the active snapshot in memory.
        snapshot = ParkingSnapshot({
          ...snapshot.data,
          'availability': next,
          'availability_lot': id,
          'availability_start': startTime.toIso8601String(),
          'availability_end': endTime.toIso8601String(),
        });
      }
    } catch (_) {
      /* Cache remains visibly stale; server still decides booking. */
    }
    if (notify) _notify();
  }

  Future<bool> authenticate(
    String mail,
    String password, {
    String? fullName,
    String phone = '',
    bool staff = false,
  }) async {
    loading = true;
    error = null;
    _notify();
    try {
      if (fullName != null) {
        final active = await backend.signUp(mail, password, fullName, phone);
        if (!active) {
          error = 'Đã đăng ký. Kiểm tra email xác nhận rồi đăng nhập.';
          return false;
        }
      } else {
        await backend.signIn(mail, password);
      }
      await refresh();
      if (staff && !canStaff) {
        error =
            'Tài khoản chưa được chủ bãi phân công. Có thể đăng nhập giao diện khách.';
        return false;
      }
      return true;
    } catch (e) {
      error = AuthErrorHandler.message(
        e,
        operation:
            fullName == null ? AuthOperation.signIn : AuthOperation.signUp,
      );
      return false;
    } finally {
      loading = false;
      _notify();
    }
  }

  String? _bookingOperation;
  Json? _bookingPayload;
  Future<void> book() async {
    validateReservation(startsAt, endsAt, DateTime.now());
    if (selectedSlotId == null || vehicle.id.isEmpty) {
      throw const ParkFailure('Chọn chỗ đỗ và thêm phương tiện trước.');
    }
    final request = <String, dynamic>{
      'vehicle_id': vehicle.id,
      'slot_id': selectedSlotId,
      'starts_at': startsAt.toUtc().toIso8601String(),
      'ends_at': endsAt.toUtc().toIso8601String(),
    };
    // Keep IDs on an ambiguous network failure, so retry cannot double-book.
    if (_bookingPayload == null ||
        request.entries.any((e) => _bookingPayload![e.key] != e.value)) {
      _bookingOperation = const Uuid().v4();
      _bookingPayload = {...request, 'id': const Uuid().v4()};
    }
    final result = await backend.execute(
      _bookingOperation!,
      'booking.create',
      _bookingPayload!,
    );
    selectedBookingId = result['id'] as String;
    snapshot = ParkingSnapshot({
      ...snapshot.data,
      'bookings': [
        result,
        ...bookings.where((b) => b['id'] != selectedBookingId),
      ],
    });
    _bookingPayload = null;
    _bookingOperation = null;
    _notify();
    await refresh();
  }

  Future<void> cancelBooking(Json booking) async {
    await backend.execute(const Uuid().v4(), 'booking.cancel', {
      'booking_id': booking['id'],
      'expected_version': booking['version'],
    });
    await refresh();
  }

  Future<void> saveVehicle({
    Vehicle? old,
    required String label,
    required String plate,
    String kind = 'car',
    bool isDefault = false,
    bool deleted = false,
  }) async {
    if (!isValidPlate(plate)) {
      throw const ParkFailure(
        'Biển số chưa đúng định dạng Việt Nam. Vui lòng kiểm tra.',
      );
    }
    final id = old?.id ?? const Uuid().v4();
    if (operations.any(
      (o) => o.kind == 'vehicle.save' && o.payload['id'] == id,
    )) {
      throw const ParkFailure('Phương tiện này còn thao tác chờ đồng bộ.');
    }
    await _queue('vehicle.save', {
      'id': id,
      'label': label.trim(),
      'plate': normalizePlate(plate),
      'kind': kind,
      'is_default': isDefault,
      'deleted': deleted,
      'expected_version': old?.version ?? 0,
    });
  }

  Future<void> markNotificationsRead() => _queue('notifications.read', {});
  bool isFavorite(String lotId) {
    _ensureCacheUser();
    _favoriteLotIdsCache ??= {
      for (final f in snapshot.rows('favorites'))
        if (f['lot_id'] is String) f['lot_id'] as String,
    };
    return _favoriteLotIdsCache!.contains(lotId);
  }
  Future<void> toggleFavorite(String lotId) async {
    await backend.execute(const Uuid().v4(), 'favorite.set', {
      'lot_id': lotId,
      'enabled': !isFavorite(lotId),
    });
    await refresh();
  }

  Future<void> updateProfile(String name, String phone) async {
    await backend.execute(const Uuid().v4(), 'profile.update', {
      'name': name,
      'phone': phone,
    });
    await refresh();
  }

  Future<void> openTicket(String qr) async {
    final identity = TicketIdentity.parse(qr);
    Json? findLocal() =>
        bookings
            .where(
              (b) => b['id'] == identity.id && b['qr_token'] == identity.token,
            )
            .firstOrNull;
    var found = findLocal();
    if (found == null) {
      await refresh();
      found = findLocal();
    } else if (online) {
      // Refresh in background to keep version/status fresh without blocking QR UI.
      unawaited(refresh());
    }
    if (found == null) {
      throw const ParkFailure(
        'Vé chưa có trong dữ liệu được cấp quyền. Kết nối mạng để tải vé.',
      );
    }
    selectedBookingId = identity.id;
    scannedQr = identity.encoded;
    _notify();
  }

  Future<void> staffAction(bool entering, String plate) async {
    final b = ticket;
    if (b == null || scannedQr == null) {
      throw const ParkFailure('Quét QR của vé trước.');
    }
    if (!canStaff) throw const ParkFailure('Tài khoản chưa được phân công.');
    if (normalizePlate(plate) != b['plate']) {
      throw const ParkFailure('Biển số không khớp vé.');
    }
    final pending =
        operations.where((o) => o.payload['booking_id'] == b['id']).toList();
    if (pending.isNotEmpty &&
        (pending.any((o) => o.state == 'conflict') ||
            entering ||
            pending.last.kind != 'staff.check_in')) {
      throw const ParkFailure(
        'Vé này đang có thao tác chờ đồng bộ hoặc xung đột.',
      );
    }
    if (b['status'] != (entering ? 'confirmed' : 'parked')) {
      throw const ParkFailure('Trạng thái vé không cho phép thao tác.');
    }
    await _queue(entering ? 'staff.check_in' : 'staff.check_out', {
      'booking_id': b['id'],
      'qr_token': TicketIdentity.parse(scannedQr!).token,
      'expected_version': b['version'],
      'plate': normalizePlate(plate),
      'occurred_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Future<List<String>?> recognizePlate() async {
    if (plateService == null) {
      throw const ParkFailure('Dịch vụ OCR chưa được khởi tạo.');
    }
    return plateService!.captureAndRecognize();
  }

  Future<void> _queue(String kind, Json payload) async {
    if (userId == null) throw const ParkFailure('Vui lòng đăng nhập.');
    await backend.enqueue(
      PendingOperation(
        id: const Uuid().v4(),
        userId: userId!,
        kind: kind,
        payload: payload,
      ),
    );
    operations = await backend.pending();
    _notify();
    await refresh();
  }

  Future<void> retryOperation(String id) async {
    await backend.retry(id);
    await refresh();
  }

  Future<void> discardOperation(String id) async {
    await backend.discard(id);
    operations = await backend.pending();
    _notify();
  }

  Future<void> signOut() async {
    await backend.signOut();
    snapshot = ParkingSnapshot.empty;
    operations = [];
    _notify();
  }

  Future<void> resetPassword(String email) async {
    try {
      await backend.resetPassword(email);
    } catch (error) {
      throw ParkFailure(
        AuthErrorHandler.message(error, operation: AuthOperation.passwordReset),
      );
    }
  }

  Future<void> resendConfirmationEmail(String email) async {
    try {
      await backend.resendConfirmationEmail(email);
    } catch (error) {
      throw ParkFailure(
        AuthErrorHandler.message(
          error,
          operation: AuthOperation.resendConfirmation,
        ),
      );
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_observingLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
      _observingLifecycle = false;
    }
    _timer?.cancel();
    _debounce?.cancel();
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    unawaited(backend.dispose());
    super.dispose();
  }
}

final _moneyPattern = RegExp(r'(\d)(?=(\d{3})+(?!\d))');

String money(int amount) =>
    '${amount.toString().replaceAllMapped(_moneyPattern, (m) => '${m[1]}.')}đ';
String clock(TimeOfDay t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
String displayDate(DateTime t) =>
    '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}/${t.year}';
String displayDateTime(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  final dt = DateTime.tryParse(raw)?.toLocal();
  if (dt == null) return raw;
  return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} '
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
}

String displayTime(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  final dt = DateTime.tryParse(raw)?.toLocal();
  if (dt == null) return '';
  return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';
}
String statusLabel(String s) =>
    const {
      'confirmed': 'Đã xác nhận',
      'parked': 'Đang sử dụng',
      'completed': 'Hoàn thành',
      'cancelled': 'Đã hủy',
    }[s] ??
    s;
