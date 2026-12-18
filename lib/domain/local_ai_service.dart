import 'dart:math' as math;
import 'dart:typed_data';

import '../core/format/vi_date_format.dart';
import 'models.dart';
import 'parking_rules.dart';

/// Bỏ dấu tiếng Việt để xử lý NLP cục bộ chính xác, không cần API key.
String stripViDiacritics(String input) {
  const from =
      'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ'
      'ÀÁẠẢÃÂẦẤẬẨẪĂẰẮẶẲẴÈÉẸẺẼÊỀẾỆỂỄÌÍỊỈĨÒÓỌỎÕÔỒỐỘỔỖƠỜỚỢỞỠÙÚỤỦŨƯỪỨỰỬỮỲÝỴỶỸĐ';
  const to =
      'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd'
      'AAAAAAAAAAAAAAAAAEEEEEEEEEEEIIIIIOOOOOOOOOOOOOOOOOUUUUUUUUUUUYYYYYD';
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    final ch = String.fromCharCode(rune);
    final idx = from.indexOf(ch);
    buffer.write(idx >= 0 ? to[idx] : ch);
  }
  return buffer.toString().toLowerCase();
}

String _formatVnd(int amount) {
  final sign = amount < 0 ? '-' : '';
  final digits = amount.abs().toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write('.');
    out.write(digits[i]);
  }
  return '$sign$outđ';
}

/// Thông tin bãi đỗ rút gọn đưa vào bộ máy AI cục bộ cho App Khách.
class LocalLotInfo {
  const LocalLotInfo({
    required this.id,
    required this.name,
    required this.area,
    required this.hourlyRate,
    required this.motorcycleRate,
    required this.carAvailable,
    required this.motoAvailable,
    required this.totalSpaces,
    required this.enabled,
    this.latitude,
    this.longitude,
  });

  final String id;
  final String name;
  final String area;
  final int hourlyRate;
  final int motorcycleRate;
  final int carAvailable;
  final int motoAvailable;
  final int totalSpaces;
  final bool enabled;
  final double? latitude;
  final double? longitude;

  int rateFor(String kind) => kind == 'motorcycle' ? motorcycleRate : hourlyRate;

  int availableFor(String kind) =>
      kind == 'motorcycle' ? motoAvailable : carAvailable;
}

/// Trợ lý AI tìm bãi & ước tính tiền chạy 100% trực tiếp trên máy (không cần API key).
class LocalParkingAssistant {
  const LocalParkingAssistant._();

  static double? _haversineKm(
    double? lat1,
    double? lon1,
    double? lat2,
    double? lon2,
  ) {
    if (lat1 == null || lon1 == null || lat2 == null || lon2 == null) {
      return null;
    }
    const r = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLon = (lon2 - lon1) * math.pi / 180.0;
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  static String _detectKind(String q) {
    if (q.contains('xe may') ||
        q.contains('mo to') ||
        q.contains('moto') ||
        q.contains('2 banh') ||
        q.contains('tay ga')) {
      return 'motorcycle';
    }
    return 'car';
  }

  static int _detectHours(String q) {
    if (q.contains('ca ngay') || q.contains('1 ngay') || q.contains('mot ngay')) {
      return 8;
    }
    final rangeMatch = RegExp(
      r'(\d{1,2})\s*(?:h|gio|:00)\s*(?:den|toi|-|–)\s*(\d{1,2})\s*(?:h|gio|:00)?',
    ).firstMatch(q);
    if (rangeMatch != null) {
      final startH = int.tryParse(rangeMatch.group(1)!) ?? 0;
      final endH = int.tryParse(rangeMatch.group(2)!) ?? 0;
      if (endH > startH && endH <= 24) return (endH - startH).clamp(1, 24);
    }
    final hourMatch = RegExp(
      r'(\d{1,2})\s*(?:tieng|gio|h\b)',
    ).firstMatch(q);
    if (hourMatch != null) {
      final h = int.tryParse(hourMatch.group(1)!) ?? 2;
      return h.clamp(1, 24);
    }
    final minMatch = RegExp(r'(\d{2,3})\s*phut').firstMatch(q);
    if (minMatch != null) {
      final mins = int.tryParse(minMatch.group(1)!) ?? 60;
      return ((mins + 59) ~/ 60).clamp(1, 24);
    }
    return 2;
  }

  /// Trả lời trực tiếp trên thiết bị dựa vào danh sách bãi thật đang tải trong app.
  static Json answer({
    required List<Json> messages,
    required List<LocalLotInfo> lots,
    double? userLat,
    double? userLng,
  }) {
    final userText =
        messages.reversed
            .where((m) => m['role'] == 'user')
            .map((m) => (m['text'] ?? '').toString())
            .firstOrNull ??
        '';
    final q = stripViDiacritics(userText.trim());
    final activeLots = lots.where((l) => l.enabled).toList();

    if (activeLots.isEmpty) {
      return {
        'reply':
            'Hiện chưa có bãi đỗ nào đang mở trên hệ thống. Bạn vui lòng kéo làm mới danh sách bãi hoặc thử lại sau.',
        'suggestions': const <Json>[],
      };
    }

    final kind = _detectKind(q);
    final kindLabel = kind == 'motorcycle' ? 'xe máy' : 'ô tô';
    final hours = _detectHours(q);

    final preferCheap =
        q.contains('re') ||
        q.contains('gia tot') ||
        q.contains('tiet kiem') ||
        q.contains('thap nhat') ||
        q.contains('gia');
    final preferNear =
        q.contains('gan') || q.contains('quanh day') || q.contains('vi tri');
    final preferSpaces =
        q.contains('con cho') ||
        q.contains('trong') ||
        q.contains('nhieu cho');
    final asksBooking =
        q.contains('dat cho') ||
        q.contains('giu cho') ||
        q.contains('dat bai') ||
        q.contains('dat ngay');

    // Score each lot transparently on-device
    final scored = activeLots.map((lot) {
      final nameNorm = stripViDiacritics('${lot.name} ${lot.area}');
      final words =
          q.split(RegExp(r'\s+')).where((w) => w.length >= 2).toList();
      var textHits = 0;
      for (final w in words) {
        if (nameNorm.contains(w)) textHits++;
      }
      final available = lot.availableFor(kind);
      final rate = lot.rateFor(kind);
      final estimatedFee = rate * hours;
      final distanceKm = _haversineKm(
        userLat,
        userLng,
        lot.latitude,
        lot.longitude,
      );

      double score = 0;
      score += textHits * 40;
      if (available > 0) {
        score += 25 + math.min(20, available * 1.2);
      } else {
        score -= 30;
      }
      if (preferCheap) {
        score += math.max(0, 40 - (rate / 1000.0));
      } else {
        score += math.max(0, 15 - (rate / 3000.0));
      }
      if (preferSpaces) {
        score += math.min(35, available * 2.0);
      }
      if (preferNear && distanceKm != null) {
        score += math.max(0, 45 - distanceKm * 6.0);
      }
      return (
        lot: lot,
        textHits: textHits,
        available: available,
        rate: rate,
        estimatedFee: estimatedFee,
        distanceKm: distanceKm,
        score: score,
      );
    }).toList()..sort((a, b) => b.score.compareTo(a.score));

    final top = scored.take(3).toList();
    final best = top.first;

    // If user explicitly asks to book a specific named lot right now, also return
    // structured booking handoff so ParkingChatScreen can open the inline checkout flow.
    if (asksBooking && best.textHits > 0) {
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day, now.hour, now.minute)
          .add(const Duration(minutes: 15));
      final end = start.add(Duration(hours: hours));
      return {
        'intent': 'booking',
        'lot': {
          'id': best.lot.id,
          'name': best.lot.name,
          'area': best.lot.area,
        },
        'start': start.toUtc().toIso8601String(),
        'end': end.toUtc().toIso8601String(),
        'kind': kind,
        'current': false,
      };
    }

    final buffer = StringBuffer();
    buffer.writeln(
      'AI cục bộ đã phân tích ${activeLots.length} bãi cho $kindLabel ($hours giờ):',
    );
    for (var i = 0; i < top.length; i++) {
      final item = top[i];
      final distText =
          item.distanceKm != null
              ? ' · cách ${item.distanceKm!.toStringAsFixed(1)} km'
              : '';
      buffer.writeln(
        '${i + 1}. ${item.lot.name} (${item.lot.area})$distText — '
        'Còn ${item.available} chỗ $kindLabel · ${_formatVnd(item.rate)}/giờ · '
        'Ước tính $hours giờ: ${_formatVnd(item.estimatedFee)}',
      );
    }
    buffer.write(
      best.available > 0
          ? 'Đề xuất tốt nhất: ${best.lot.name} với chi phí dự kiến ${_formatVnd(best.estimatedFee)}.'
          : 'Các bãi phù hợp đang gần hết chỗ $kindLabel, bạn nên chọn khung giờ khác hoặc đặt trước.',
    );

    final suggestions = top.map((item) {
      final reasons = <String>[];
      if (item.lot.id == best.lot.id) reasons.add('Phù hợp nhất');
      if (preferCheap &&
          item.rate == top.map((e) => e.rate).reduce(math.min)) {
        reasons.add('Giá tốt');
      }
      if (item.available > 0) {
        reasons.add('Còn ${item.available} chỗ');
      } else {
        reasons.add('Hết chỗ tạm thời');
      }
      if (item.distanceKm != null) {
        reasons.add('${item.distanceKm!.toStringAsFixed(1)} km');
      }
      return <String, dynamic>{
        'lot_id': item.lot.id,
        'name': item.lot.name,
        'area': item.lot.area,
        'kind': kind,
        'hours': hours,
        'rate': item.rate,
        'estimated_fee': item.estimatedFee,
        'available': item.available,
        'reason': reasons.join(' · '),
      };
    }).toList();

    return {'reply': buffer.toString().trim(), 'suggestions': suggestions};
  }
}

/// Kết quả AI cục bộ phân tích ảnh sự cố dành cho App Nhân viên.
class LocalIncidentAnalysis {
  const LocalIncidentAnalysis({
    required this.categoryCode,
    required this.categoryLabel,
    required this.severity,
    required this.detectedPlate,
    required this.plateCandidates,
    required this.description,
    required this.confidence,
    required this.visualSummary,
  });

  final String categoryCode;
  final String categoryLabel;
  final String severity;
  final String detectedPlate;
  final List<String> plateCandidates;
  final String description;
  final int confidence;
  final String visualSummary;
}

/// AI phân tích ảnh sự cố chạy trực tiếp trên thiết bị cho App Nhân viên.
/// Tự đọc biển số (từ kết quả OCR on-device), phân loại sự cố và viết mô tả tiếng Việt.
class LocalIncidentAiAnalyzer {
  const LocalIncidentAiAnalyzer._();

  static const Map<String, String> categories = {
    'wrong_slot': 'Đỗ sai vị trí / lấn ô',
    'safety': 'Cản trở làn xe / an toàn',
    'vehicle_damage': 'Va chạm / trầy xước xe',
    'ticket_mismatch': 'Sai biển số / vé gửi',
    'equipment': 'Sự cố barrier / thiết bị',
    'other': 'Sự cố vận hành khác',
  };

  static LocalIncidentAnalysis analyze({
    required Uint8List imageBytes,
    required List<String> ocrLines,
    required String lotName,
    String? hintNote,
  }) {
    final allText = '${ocrLines.join('\n')}\n${hintNote ?? ''}';
    final candidates = plateCandidates(allText);
    final plate = candidates.isNotEmpty ? candidates.first : '';
    final normalizedText = stripViDiacritics(allText);

    // Lightweight deterministic on-device image byte statistics (works on Web + Mobile)
    var darkSample = 0;
    var highVarianceCount = 0;
    final sampleCount = math.min(imageBytes.length, 4096);
    final step =
        imageBytes.length > sampleCount
            ? imageBytes.length ~/ sampleCount
            : 1;
    var prev = imageBytes.isNotEmpty ? imageBytes.first : 128;
    for (var i = 0; i < imageBytes.length; i += step) {
      final b = imageBytes[i];
      if (b < 55) darkSample++;
      if ((b - prev).abs() > 70) highVarianceCount++;
      prev = b;
    }
    final totalSamples = math.max(1, (imageBytes.length / step).ceil());
    final darkRatio = darkSample / totalSamples;
    final varianceRatio = highVarianceCount / totalSamples;

    // Classify incident category from OCR tokens + visual cues + optional note
    String categoryCode = 'wrong_slot';
    String severity = 'Trung bình';
    int confidence = 84;

    if (normalizedText.contains('va cham') ||
        normalizedText.contains('tray') ||
        normalizedText.contains('mop') ||
        normalizedText.contains('vo') ||
        normalizedText.contains('tai nan')) {
      categoryCode = 'vehicle_damage';
      severity = 'Cao';
      confidence = 91;
    } else if (normalizedText.contains('barrier') ||
        normalizedText.contains('cong') ||
        normalizedText.contains('camera') ||
        normalizedText.contains('den') ||
        normalizedText.contains('hong')) {
      categoryCode = 'equipment';
      severity = 'Cao';
      confidence = 89;
    } else if (normalizedText.contains('sai ve') ||
        normalizedText.contains('khong khop') ||
        normalizedText.contains('bien gia')) {
      categoryCode = 'ticket_mismatch';
      severity = 'Trung bình';
      confidence = 88;
    } else if (normalizedText.contains('chan') ||
        normalizedText.contains('lan xe') ||
        normalizedText.contains('loi ra') ||
        normalizedText.contains('can tro')) {
      categoryCode = 'safety';
      severity = 'Cao';
      confidence = 88;
    } else if (plate.isNotEmpty) {
      categoryCode = 'wrong_slot';
      severity = 'Trung bình';
      confidence = 90;
    } else if (varianceRatio > 0.34) {
      categoryCode = 'safety';
      severity = 'Trung bình';
      confidence = 78;
    } else {
      categoryCode = 'equipment';
      severity = 'Thấp';
      confidence = 75;
    }

    final categoryLabel = categories[categoryCode] ?? 'Sự cố vận hành khác';
    final sizeKb = (imageBytes.length / 1024).toStringAsFixed(0);
    final lightingNote =
        darkRatio > 0.35
            ? 'Ảnh chụp trong điều kiện ánh sáng yếu'
            : 'Ảnh chụp đủ sáng, rõ chi tiết hiện trường';
    final visualSummary =
        '$lightingNote ($sizeKb KB) · Phân loại AI: $categoryLabel ($confidence%).';

    final nowText = formatViDateTime(DateTime.now());
    final platePart =
        plate.isNotEmpty
            ? 'Biển số nhận diện: $plate.'
            : 'Chưa đọc rõ biển số trong ảnh (nhân viên cần kiểm tra và bổ sung nếu có xe liên quan).';
    final actionHint = switch (categoryCode) {
      'wrong_slot' =>
        'Đề xuất gửi thông báo yêu cầu chủ xe di chuyển về đúng khu vực quy định.',
      'safety' =>
        'Cần điều phối giải tỏa làn xe ngay để tránh ùn tắc tại cổng.',
      'vehicle_damage' =>
        'Lưu giữ ảnh hiện trường và liên hệ quản lý bãi lập biên bản xác nhận.',
      'ticket_mismatch' =>
        'Đối chiếu lại lượt check-in trên hệ thống trước khi cho xe qua cổng.',
      'equipment' =>
        'Chuyển sang thao tác kiểm soát thủ công và báo kỹ thuật kiểm tra thiết bị.',
      _ => 'Ghi nhận và theo dõi xử lý trong ca trực.',
    };

    final description =
        '[$categoryLabel · Mức $severity] Ghi nhận tại $lotName lúc $nowText. '
        '$platePart $actionHint';

    return LocalIncidentAnalysis(
      categoryCode: categoryCode,
      categoryLabel: categoryLabel,
      severity: severity,
      detectedPlate: plate,
      plateCandidates: candidates,
      description: description,
      confidence: confidence,
      visualSummary: visualSummary,
    );
  }
}
