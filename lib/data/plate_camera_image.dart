import 'dart:math' as math;
import 'dart:typed_data';
import 'package:camera/camera.dart';
import '../domain/models.dart';
import '../domain/plate_scanning.dart';

/// Pixel coordinates in the upright guide. Keep only a small margin around
/// the text, including both rows of a motorcycle plate.
math.Rectangle<int> plateRect(
  PlateLine bounds,
  int width,
  int height, {
  double left = .1,
  double top = .25,
  double widthFraction = .8,
  double heightFraction = .5,
}) {
  final dx = (bounds.right - bounds.left) * .07;
  final dy = (bounds.bottom - bounds.top) * .18;
  int x(double value) =>
      ((value - left) * width / widthFraction).round().clamp(0, width);
  int y(double value) =>
      ((value - top) * height / heightFraction).round().clamp(0, height);
  final x0 = x(bounds.left - dx), y0 = y(bounds.top - dy);
  return math.Rectangle(
    x0,
    y0,
    x(bounds.right + dx) - x0,
    y(bounds.bottom + dy) - y0,
  );
}

PlateCapture? samplePlate(int width, int height, int Function(int, int) gray) {
  if (width < 3 || height < 3) return null;
  final scale = math.max(1.0, math.max(width / 320, height / 200));
  final w = (width / scale).round(), h = (height / scale).round();
  final pixels = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * height ~/ h;
    for (var x = 0; x < w; x++) {
      pixels[y * w + x] = gray(x * width ~/ w, row);
    }
  }
  return PlateCapture(w, h, pixels);
}

class PlateCameraImage {
  const PlateCameraImage(
    this.bytes,
    this.width,
    this.height,
    this.bytesPerRow,
    this.left,
    this.top,
    this.widthFraction,
    this.heightFraction,
    this.usable,
  );
  final Uint8List bytes;
  final int width, height, bytesPerRow;
  final double left, top, widthFraction, heightFraction;
  final bool usable;

  PlateCapture? capture(PlateLine bounds, int rotation) {
    final sideways = rotation == 90 || rotation == 270;
    final rect = plateRect(
      bounds,
      sideways ? height : width,
      sideways ? width : height,
      left: left,
      top: top,
      widthFraction: widthFraction,
      heightFraction: heightFraction,
    );
    return samplePlate(rect.width, rect.height, (dx, dy) {
      final x = rect.left + dx, y = rect.top + dy;
      final index = switch (rotation) {
        90 => (height - 1 - x) * width + y,
        180 => (height - 1 - y) * width + width - 1 - x,
        270 => x * width + width - 1 - y,
        _ => y * width + x,
      };
      if (bytesPerRow == width) return bytes[index];
      final i = index * 4;
      return (29 * bytes[i] + 150 * bytes[i + 1] + 77 * bytes[i + 2]) >> 8;
    });
  }
}

/// Crop the guide before OCR; normalize YUV row/pixel strides to packed NV21.
PlateCameraImage preparePlateCameraImage(
  CameraImage image,
  int rotation, {
  required bool android,
  bool fullFrame = false,
}) {
  final sideways = rotation == 90 || rotation == 270;
  final wFrac = fullFrame ? .96 : (sideways ? .5 : .8);
  final hFrac = fullFrame ? .92 : (sideways ? .8 : .5);
  final width = ((image.width * wFrac).floor() ~/ 2) * 2;
  final height = ((image.height * hFrac).floor() ~/ 2) * 2;
  final left = ((image.width - width) ~/ 4) * 2;
  final top = ((image.height - height) ~/ 4) * 2;
  if (width < 2 ||
      height < 2 ||
      (android && ![1, 3].contains(image.planes.length)) ||
      (!android && image.planes.length != 1)) {
    throw const ParkFailure('Định dạng khung hình camera không được hỗ trợ.');
  }
  final plane = image.planes.first;
  final output = Uint8List(
    android ? width * height * 3 ~/ 2 : width * height * 4,
  );
  var offset = 0;
  for (var y = top; y < top + height; y++) {
    if (!android) {
      output.setRange(
        offset,
        offset + width * 4,
        plane.bytes,
        y * plane.bytesPerRow + left * 4,
      );
      offset += width * 4;
    } else if ((plane.bytesPerPixel ?? 1) == 1) {
      output.setRange(
        offset,
        offset + width,
        plane.bytes,
        y * plane.bytesPerRow + left,
      );
      offset += width;
    } else {
      for (var x = left; x < left + width; x++) {
        output[offset++] =
            plane.bytes[y * plane.bytesPerRow + x * (plane.bytesPerPixel ?? 1)];
      }
    }
  }
  if (android) {
    for (var y = top ~/ 2; y < (top + height) ~/ 2; y++) {
      if (image.planes.length == 1) {
        final source = (image.height + y) * plane.bytesPerRow + left;
        output.setRange(offset, offset + width, plane.bytes, source);
        offset += width;
        continue;
      }
      final u = image.planes[1], v = image.planes[2];
      for (var x = left ~/ 2; x < (left + width) ~/ 2; x++) {
        output[offset++] =
            v.bytes[y * v.bytesPerRow + x * (v.bytesPerPixel ?? 1)];
        output[offset++] =
            u.bytes[y * u.bytesPerRow + x * (u.bytesPerPixel ?? 1)];
      }
    }
  }
  var sum = 0.0, squares = 0.0, samples = 0;
  for (var y = 0; y < height; y += 4) {
    for (var x = 0; x < width; x += 4) {
      final index = (y * width + x) * (android ? 1 : 4);
      final value =
          android
              ? output[index].toDouble()
              : .114 * output[index] +
                  .587 * output[index + 1] +
                  .299 * output[index + 2];
      sum += value;
      squares += value * value;
      samples++;
    }
  }
  final mean = sum / samples;
  // shortcut: exposure/contrast thresholds need calibration on the installed camera.
  final usable = mean >= 18 && squares / samples - mean * mean >= 8;
  final x = switch (rotation) {
    90 => (image.height - top - height) / image.height,
    180 => (image.width - left - width) / image.width,
    270 => top / image.height,
    _ => left / image.width,
  };
  final y = switch (rotation) {
    90 => left / image.width,
    180 => (image.height - top - height) / image.height,
    270 => (image.width - left - width) / image.width,
    _ => top / image.height,
  };
  return PlateCameraImage(
    output,
    width,
    height,
    width * (android ? 1 : 4),
    x,
    y,
    sideways ? height / image.height : width / image.width,
    sideways ? width / image.width : height / image.height,
    usable,
  );
}
