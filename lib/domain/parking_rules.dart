import 'models.dart';

String normalizePlate(String text) =>
    text.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
bool isValidPlate(String text) =>
    RegExp(r'^[0-9]{2}[A-Z]{1,2}[0-9]{4,6}$').hasMatch(normalizePlate(text));

String _repairPlateOcr(String raw) {
  final clean = normalizePlate(raw);
  if (isValidPlate(clean)) return clean;
  if (clean.length < 7 || clean.length > 10) return clean;
  // Never guess a pure-digit number (e.g. phone/date) into a license plate:
  // require a real letter at series position (index 2).
  if (!RegExp(r'[A-Z]').hasMatch(clean[2])) return clean;
  const toDigit = {
    'O': '0',
    'Q': '0',
    'D': '0',
    'I': '1',
    'L': '1',
    'Z': '2',
    'S': '5',
    'G': '6',
    'B': '8',
  };
  final chars = clean.split('');
  chars[0] = toDigit[chars[0]] ?? chars[0];
  chars[1] = toDigit[chars[1]] ?? chars[1];
  final tailStart = chars.length >= 9 ? 4 : 3;
  for (var i = tailStart; i < chars.length; i++) {
    chars[i] = toDigit[chars[i]] ?? chars[i];
  }
  return chars.join();
}

/// Candidate extraction with improved support for Vietnamese plates (single-line & multi-line).
List<String> plateCandidates(String text, {bool repairOcr = false}) {
  final cleanText = text.replaceAll('\r', '\n');
  final candidates = <String>{};

  // 1. Khớp các biển số có format thông thường (dấu gạch ngang, chấm, khoảng trắng)
  final standardMatches = RegExp(
    r'\b\d{2}\s*[-.]?\s*[A-Z]{1,2}\s*[-.]?\s*\d?\s*[-.\s]?\s*\d{2,3}\s*[.\s]?\s*\d{2}\b',
    caseSensitive: false,
  ).allMatches(cleanText);
  for (final m in standardMatches) {
    final norm = normalizePlate(m.group(0)!);
    if (isValidPlate(norm)) candidates.add(norm);
  }

  // 2. Hỗ trợ biển số xe máy 2 dòng thường gặp (ví dụ: dòng 1 "29-V1", dòng 2 "123.45")
  final lines =
      cleanText
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
  for (var i = 0; i < lines.length - 1; i++) {
    final line1 = normalizePlate(lines[i]);
    final line2 = normalizePlate(lines[i + 1]);
    final combined = '$line1$line2';
    if (isValidPlate(combined)) {
      candidates.add(combined);
    } else if (repairOcr) {
      final repaired = _repairPlateOcr(combined);
      if (isValidPlate(repaired)) candidates.add(repaired);
    }
  }

  // 3. Nếu bật sửa lỗi OCR cho luồng quét trực tiếp (O/0, I/1, S/5, B/8 ở phần số)
  if (repairOcr && candidates.isEmpty) {
    for (final line in lines) {
      final repairedLine = _repairPlateOcr(line);
      if (isValidPlate(repairedLine)) candidates.add(repairedLine);
      for (final token in line.split(RegExp(r'\s+'))) {
        final repairedToken = _repairPlateOcr(token);
        if (isValidPlate(repairedToken)) candidates.add(repairedToken);
      }
    }
  }

  return candidates.toList();
}

int calculateFee(
  DateTime start,
  DateTime end,
  int hourlyRate,
  int freeMinutes,
) {
  if (end.isBefore(start) || hourlyRate < 0 || freeMinutes < 0) {
    throw const ParkFailure('Khoảng thời gian hoặc bảng giá không hợp lệ.');
  }
  final seconds = end.difference(start).inMilliseconds / 1000;
  final minutes = (seconds / 60).ceil();
  // The persisted grace value is legacy data. Current policy charges from
  // arrival, with at least one full hour, including an immediate check-out.
  final hours = (minutes / 60).ceil();
  return (hours < 1 ? 1 : hours) * hourlyRate;
}

void validateReservation(DateTime start, DateTime end, DateTime now) {
  if (!end.isAfter(start) ||
      start.isBefore(now.subtract(const Duration(minutes: 5))) ||
      !end.isAfter(now) ||
      end.difference(start) > const Duration(days: 7)) {
    throw const ParkFailure('Chọn giờ vào/ra hợp lệ, tối đa 7 ngày.');
  }
}

int checkoutAmount(Json booking, DateTime exit) {
  if (booking['prepaid'] == true) {
    final paidUntil = DateTime.parse(
      (booking['paid_until'] ?? booking['ends_at']) as String,
    );
    return exit.isAfter(paidUntil)
        ? calculateFee(paidUntil, exit, booking['hourly_rate'] as int, 0)
        : 0;
  }
  return calculateFee(
    DateTime.parse(booking['checked_in_at'] as String),
    exit,
    booking['hourly_rate'] as int,
    0,
  );
}

int extensionFee(Json booking, DateTime newEnd) =>
    checkoutAmount(booking, newEnd);

DateTime noShowDeadline(DateTime scheduledEnd) => scheduledEnd;

/// Only early, valid admission changes the reserved start; never shift an expired ticket.
({DateTime start, DateTime end}) admissionPeriod(
  DateTime scheduledStart,
  DateTime scheduledEnd,
  DateTime arrival,
) => (
  start: arrival.isBefore(scheduledStart) ? arrival : scheduledStart,
  end: scheduledEnd,
);

bool isTransientCode(String? code) =>
    code == null ||
    code.startsWith('08') ||
    [
      '429',
      '502',
      '503',
      '504',
      '40001',
      '40P01',
      '53300',
      '57014',
      'PGRST000',
      'PGRST001',
      'PGRST002',
    ].contains(code);

Duration retryDelay(int attempts) =>
    Duration(seconds: 2 * (1 << attempts.clamp(0, 8)));

String backendMessage(String code) {
  const errors = {
    'ALREADY_PARKED': 'Xe đã vào bãi. Hãy kiểm tra biển số và chiều quét.',
    'GATE_BOOKING_MISMATCH':
        'Xe có vé ở bãi khác hoặc chưa đến giờ vào. Kiểm tra lại vé trước khi nhận xe.',
    'GATE_CHANGED':
        'Lượt gửi hoặc phí đã thay đổi. Hãy kiểm tra lại trước khi xác nhận.',
    'GATE_CASH_REQUIRED': 'Cần xác nhận đã thu tiền mặt trước khi cho xe ra.',
    'GATE_KIND_REQUIRED': 'Chọn loại xe để tính phí vãng lai.',
    'KIOSK_SESSION_REQUIRED':
        'Cần chọn bãi và chiều camera trên phiên bản mới.',
    'KIOSK_DIRECTION_MISMATCH': 'Chiều quét không khớp quyền của phiên camera.',
    'ENTRY_REQUIRED': 'Xe chưa được ghi nhận vào bãi. Vui lòng kiểm tra lại.',
    'PAY_LATER_BALANCE_REQUIRED':
        'Thanh toán sau cần số dư lớn hơn 100.000đ. Vui lòng nạp thêm hoặc chọn thanh toán ngay.',
    'OVERDUE_INSUFFICIENT_BALANCE':
        'Bạn đã gửi quá giờ, và số dư không đủ, vui lòng nạp thêm tiền.',
    'PAYMENT_REVIEW_REQUIRED':
        'Chưa xác định được thời gian đã thanh toán. Vui lòng liên hệ hỗ trợ.',
    'BOOKING_PAYMENT_SCHEMA_REQUIRED':
        'Máy chủ chưa được cập nhật tính năng thanh toán vé. Vui lòng liên hệ quản trị viên.',
    'UNKNOWN_OPERATION':
        'Máy chủ chưa hỗ trợ thao tác này. Vui lòng cập nhật phiên bản backend tương ứng.',
    'INSUFFICIENT_BALANCE':
        'Số dư chưa đủ. Hãy nạp thêm hoặc thanh toán bằng QR.',
    'PAYMENT_REQUIRED':
        'Vé cần được thanh toán trước. Vui lòng mở lại bước thanh toán.',
    'PRICE_CHANGED':
        'Bảng giá đã thay đổi. Hãy tải lại thông tin và kiểm tra số tiền trước khi thanh toán.',
    'QR_AMOUNT_UNSUPPORTED':
        'QR hỗ trợ từ 2.000đ đến 5.000.000đ. Hãy dùng số dư để thanh toán khoản này.',
    'OPERATION_ID_REUSED':
        'Yêu cầu thanh toán đã thay đổi. Hãy mở lại thông tin vé.',
    'PLATE_AMBIGUOUS':
        'Có nhiều vé cũ cùng biển số đang hiệu lực. Liên hệ chủ bãi kiểm tra trước khi nhận xe.',
    'CAPACITY_FULL':
        'Bãi đã hết chỗ cho loại xe này trong thời gian đã chọn. Hãy đổi giờ hoặc bãi.',
    'VALID_TICKET_REQUIRED':
        'Không tìm thấy vé hợp lệ tại bãi trong thời gian này. Vé chưa vào đã quá giờ ra không được check-in.',
    'INVALID_PLATE': 'Biển số không hợp lệ. Vui lòng kiểm tra lại.',
    'REPORT_NOT_FOUND': 'Không tìm thấy báo cáo được cấp quyền.',
    'PARKED_OWNER_NOT_FOUND':
        'Chưa tìm thấy xe đang gửi với biển số này. Có thể giao nhân viên kiểm tra.',
    'STAFF_NOT_ASSIGNED': 'Nhân viên chưa được phân công tại bãi này.',
    'VERSION_CONFLICT':
        'Dữ liệu đã thay đổi trên thiết bị khác. Tải lại và kiểm tra thao tác.',
    'SLOT_UNAVAILABLE': 'Chỗ đỗ không còn khả dụng. Vui lòng chọn lại.',
    '23P01': 'Lịch của ô đỗ hoặc phương tiện bị trùng. Vui lòng kiểm tra lại.',
    'VEHICLE_TIME_CONFLICT':
        'Xe này đã có vé trùng giờ. Hãy đổi xe/giờ hoặc xem vé hiện có.',
    'SLOT_TIME_CONFLICT':
        'Ô đỗ đã có lịch trùng khoảng giờ bạn chọn. Vui lòng chọn ô hoặc giờ khác.',
    '23505': 'Thao tác bị trùng hoặc chỗ đỗ đang được sử dụng.',
    'FORBIDDEN': 'Bạn không có quyền thực hiện thao tác ở bãi này.',
    '42501': 'Bạn không có quyền thực hiện thao tác.',
    'INVALID_STATE':
        'Trạng thái hoặc thời gian vé không cho phép thao tác này.',
    'PLATE_MISMATCH': 'Biển số không khớp vé. Kiểm tra lại trước khi xác nhận.',
    'CLOCK_REVIEW_REQUIRED':
        'Thời gian thiết bị cần được kiểm tra bởi chủ bãi.',
    'VEHICLE_IN_USE':
        'Xe đang có vé đặt chỗ hoặc đang gửi trong bãi. Hãy kết thúc lượt gửi hoặc hủy vé trước khi đổi biển số, loại xe hoặc xóa xe.',
    'VEHICLE_NOT_FOUND':
        'Phương tiện không còn tồn tại. Vui lòng tải lại danh sách xe.',
    'INVALID_TIME': 'Thời gian đặt chỗ không hợp lệ. Vui lòng chọn lại.',
    'SLOT_IN_USE': 'Vị trí đang có vé hoạt động, chưa thể tắt vị trí này.',
    'LOT_UNAVAILABLE': 'Bãi đỗ hiện không nhận đặt chỗ.',
    'TICKET_NOT_FOUND':
        'Không tìm thấy vé hoặc bạn chưa được phân công vào bãi.',
  };
  return errors[code] ?? 'Không thể hoàn thành yêu cầu ($code).';
}
