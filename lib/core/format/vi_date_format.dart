import 'package:flutter/material.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// Chuyển thời gian sang giờ Việt Nam (UTC+7) nếu đang ở UTC.
DateTime toVietnamTime(DateTime dt) =>
    dt.isUtc ? dt.add(const Duration(hours: 7)) : dt;

/// Định dạng ngày chuẩn Việt Nam: `dd/MM/yyyy` (VD: `19/12/2026`).
String formatViDate(DateTime dt) {
  final v = toVietnamTime(dt);
  return '${_two(v.day)}/${_two(v.month)}/${v.year}';
}

/// Định dạng giờ chuẩn Việt Nam: `HH:mm` (VD: `08:05`).
String formatViTime(DateTime dt) {
  final v = toVietnamTime(dt);
  return '${_two(v.hour)}:${_two(v.minute)}';
}

/// Định dạng giờ từ `TimeOfDay`: `HH:mm`.
String formatViClock(TimeOfDay t) => '${_two(t.hour)}:${_two(t.minute)}';

/// Định dạng ngày giờ tiếng Việt dễ nhìn: `HH:mm · dd/MM/yyyy`.
String formatViDateTime(DateTime dt) {
  final v = toVietnamTime(dt);
  return '${_two(v.hour)}:${_two(v.minute)} · ${_two(v.day)}/${_two(v.month)}/${v.year}';
}

/// Parse chuỗi ISO/DateTime an toàn và định dạng `HH:mm · dd/MM/yyyy`.
String formatViIsoDateTime(dynamic raw, {String fallback = '—'}) {
  if (raw == null) return fallback;
  if (raw is DateTime) return formatViDateTime(raw);
  final text = raw.toString().trim();
  if (text.isEmpty) return fallback;
  final parsed = DateTime.tryParse(text);
  if (parsed == null) return text;
  return formatViDateTime(parsed.toLocal());
}

/// Định dạng khoảng thời lượng bằng tiếng Việt dễ đọc.
String formatViDuration(Duration duration) {
  final minutes = duration.inMinutes < 1 ? 1 : duration.inMinutes;
  final hours = minutes ~/ 60;
  final rem = minutes % 60;
  if (hours == 0) return '$rem phút';
  if (rem == 0) return '$hours giờ';
  return '$hours giờ $rem phút';
}
