import 'dart:math' as math;
import 'dart:typed_data';
import 'parking_rules.dart';

enum ScanDirection {
  entry('Cam vào'),
  exit('Cam ra');

  const ScanDirection(this.label);
  final String label;
}

/// Coordinates are fractions of the upright camera image.
class PlateLine {
  const PlateLine(
    this.text,
    this.left,
    this.top,
    this.right,
    this.bottom, {
    this.uprightHeight,
  });
  final String text;
  final double left, top, right, bottom;
  // Tilt enlarges the box on screen without bringing the vehicle closer.
  final double? uprightHeight;
  double get characterHeight => uprightHeight ?? bottom - top;
  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;
}

class PlatePhoto {
  const PlatePhoto(this.bytes, this.choices, {this.mirrored = false});
  final Uint8List bytes;
  final List<String> choices;
  final bool mirrored;
}

typedef PlateShutter = Future<PlatePhoto> Function();

class PlateTarget {
  const PlateTarget(this.plate, this.bounds, this.characterHeight);
  final String plate;
  final PlateLine bounds;
  final double characterHeight;
}

/// Small, upright grayscale preview. Only kept in memory for the current scan.
class PlateCapture {
  PlateCapture(this.width, this.height, this.gray);
  final int width, height;
  final Uint8List gray;

  // Compare edge strength on the plate itself, not the surrounding vehicle.
  late final double sharpness = _sharpness();
  double _sharpness() {
    if (width < 3 || height < 3) return 0;
    var sum = 0.0;
    for (var y = 1; y < height - 1; y++) {
      for (var x = 1; x < width - 1; x++) {
        final i = y * width + x;
        final edge =
            4 * gray[i] -
            gray[i - 1] -
            gray[i + 1] -
            gray[i - width] -
            gray[i + width];
        sum += edge * edge;
      }
    }
    return sum / ((width - 2) * (height - 2));
  }
}

List<PlateTarget> scanTargets(List<PlateLine> lines, {bool fullFrame = false}) {
  final minLeft = fullFrame ? .01 : .1;
  final maxRight = fullFrame ? .99 : .9;
  final minTop = fullFrame ? .01 : .25;
  final maxBottom = fullFrame ? .99 : .75;
  final minCharH = fullFrame ? .015 : .018;
  final minPlateCharH = fullFrame ? .022 : .035;
  final minPlateW = fullFrame ? .07 : .12;
  final visible =
      lines
          .where(
            (l) =>
                l.left >= minLeft &&
                l.right <= maxRight &&
                l.top >= minTop &&
                l.bottom <= maxBottom &&
                l.characterHeight >= minCharH,
          )
          .toList()
        ..sort((a, b) => a.top.compareTo(b.top));
  final candidates = <String, PlateTarget>{};
  void add(String text, PlateLine bounds, double characterHeight) {
    // shortcut: apparent character size estimates proximity; calibrate for the installed camera and plate types.
    if (characterHeight < minPlateCharH ||
        bounds.right - bounds.left < minPlateW) {
      return;
    }
    for (final plate in plateCandidates(text, repairOcr: fullFrame)) {
      final previous = candidates[plate];
      if (previous == null || previous.characterHeight < characterHeight) {
        candidates[plate] = PlateTarget(plate, bounds, characterHeight);
      }
    }
  }

  String repairRow1Series(String row1) {
    final norm = normalizePlate(row1);
    if (RegExp(r'^\d{2}[A-Z]{1,2}\d?$').hasMatch(norm)) return norm;
    if (!fullFrame || norm.length < 3 || norm.length > 4) return norm;
    if (!RegExp(r'^\d{2}').hasMatch(norm)) return norm;
    const toSeriesLetter = {
      '8': 'B',
      '5': 'S',
      '6': 'G',
      '2': 'Z',
      '4': 'A',
      '0': 'D',
    };
    final mapped = toSeriesLetter[norm[2]];
    if (mapped == null) return norm;
    final candidate = '${norm.substring(0, 2)}$mapped${norm.substring(3)}';
    return RegExp(r'^\d{2}[A-Z]{1,2}\d?$').hasMatch(candidate)
        ? candidate
        : norm;
  }

  for (final line in visible) {
    add(line.text, line, line.characterHeight);
    // Join only adjacent aligned rows, never the text of the whole scene.
    for (final next in visible) {
      final height = line.bottom - line.top;
      final gap = next.top - line.bottom;
      final minGap = fullFrame ? -height * .85 : -height * .3;
      final maxCenterShift = fullFrame ? .42 : .25;
      if (next.top <= line.top ||
          next.bottom <= line.bottom ||
          gap < minGap ||
          gap > height * 1.8 ||
          (line.centerX - next.centerX).abs() >
              (line.right - line.left + next.right - next.left) *
                  maxCenterShift) {
        continue;
      }
      final row1 = repairRow1Series(line.text);
      final row2 = normalizePlate(next.text);
      if (!RegExp(r'^\d{2}[A-Z]{1,2}\d?$').hasMatch(row1) ||
          !RegExp(r'^\d{4,5}$').hasMatch(row2)) {
        continue;
      }
      add(
        '$row1\n$row2',
        PlateLine(
          '',
          math.min(line.left, next.left),
          line.top,
          math.max(line.right, next.right),
          next.bottom,
        ),
        math.min(line.characterHeight, next.characterHeight),
      );
    }
  }
  final targets =
      candidates.values.toList()
        ..sort((a, b) => b.characterHeight.compareTo(a.characterHeight));
  if (targets.length > 1 &&
      targets.first.characterHeight >= targets[1].characterHeight * 1.5) {
    return [targets.first];
  }
  return targets;
}

List<String> scanCandidates(List<PlateLine> lines) =>
    scanTargets(lines).map((target) => target.plate).toList();

class PlateConsensus {
  PlateConsensus({this.requiredMatches = 3});
  final int requiredMatches;
  final _samples = <({String? plate, PlateCapture? capture})>[];
  DateTime? _lastSample;
  final _blocked = <String, ({DateTime at, DateTime seen})>{};

  bool isBlocked(String plate) => _blocked.containsKey(plate);

  int matches(String plate) => _samples.where((s) => s.plate == plate).length;

  PlateCapture? bestCapture(String plate) {
    PlateCapture? best;
    for (final sample in _samples) {
      final capture = sample.capture;
      if (sample.plate == plate &&
          capture != null &&
          (best == null || capture.sharpness >= best.sharpness)) {
        best = capture;
      }
    }
    return best;
  }

  void reset() {
    _samples.clear();
    _lastSample = null;
  }

  void block(String plate, DateTime now) {
    _blocked[plate] = (at: now, seen: now);
    reset();
  }

  /// Call only for usable frames. Blurry frames must not re-arm a passage.
  String? observe(
    List<String> candidates,
    DateTime now, {
    PlateCapture? Function()? capture,
  }) {
    // Browser OCR can take several seconds per frame on a cold/slow device.
    if (_lastSample != null && now.difference(_lastSample!).inSeconds >= 8) {
      reset();
    }
    _lastSample = now;
    for (final plate in candidates) {
      final blocked = _blocked[plate];
      if (blocked != null) _blocked[plate] = (at: blocked.at, seen: now);
    }
    _blocked.removeWhere(
      (plate, blocked) =>
          now.difference(blocked.seen) >= const Duration(seconds: 2) &&
          now.difference(blocked.at) >= const Duration(seconds: 30),
    );
    final plate = candidates.length == 1 ? candidates.single : null;
    final eligible = plate != null && !_blocked.containsKey(plate);
    _samples.add((plate: plate, capture: eligible ? capture?.call() : null));
    if (_samples.length > 5) _samples.removeAt(0);
    if (!eligible) return null;
    return matches(plate) >= requiredMatches ? plate : null;
  }
}
