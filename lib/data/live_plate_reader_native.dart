import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import '../domain/models.dart';
import '../domain/plate_scanning.dart';
import 'plate_camera_image.dart';

class LivePlateReader {
  PlateCameraImage? _guide;
  int _rotation = 0;
  PlateCapture? capture(PlateLine bounds) => _guide?.capture(bounds, _rotation);
  final _recognizer = TextRecognizer(script: TextRecognitionScript.latin);
  Future<void> prepare() async {
    if (!Platform.isAndroid && !Platform.isIOS) {
      throw const ParkFailure(
        'Dùng Android/iOS hoặc mở bản Web bằng Chrome để quét camera.',
      );
    }
  }

  Future<List<String>> readStill(
    XFile file,
    Uint8List bytes,
    bool mirrored,
  ) async {
    final text = await _recognizer.processImage(
      InputImage.fromFilePath(file.path),
    );
    return photoCandidates([text.text]);
  }

  Future<void> releasePhoto(XFile file) async {
    try {
      await File(file.path).delete();
    } on FileSystemException catch (e) {
      debugPrint('Không thể xóa ảnh tạm của camera: ${e.osError?.errorCode}');
    }
  }

  Future<List<PlateLine>?> read(
    CameraImage image,
    CameraDescription camera,
    DeviceOrientation orientation,
  ) async {
    final android = Platform.isAndroid;
    final compensation =
        {
          DeviceOrientation.portraitUp: 0,
          DeviceOrientation.landscapeLeft: 90,
          DeviceOrientation.portraitDown: 180,
          DeviceOrientation.landscapeRight: 270,
        }[orientation]!;
    final degrees =
        android
            ? (camera.lensDirection == CameraLensDirection.front
                    ? camera.sensorOrientation + compensation
                    : camera.sensorOrientation - compensation + 360) %
                360
            : camera.sensorOrientation;
    final rotation = InputImageRotationValue.fromRawValue(degrees);
    if (rotation == null) {
      throw const ParkFailure('Camera trả về hướng ảnh không hỗ trợ.');
    }
    final cropped = preparePlateCameraImage(image, degrees, android: android);
    _guide = cropped;
    _rotation = degrees;
    if (!cropped.usable) return null;
    final recognized = await _recognizer.processImage(
      InputImage.fromBytes(
        bytes: cropped.bytes,
        metadata: InputImageMetadata(
          size: Size(cropped.width.toDouble(), cropped.height.toDouble()),
          rotation: rotation,
          format: android ? InputImageFormat.nv21 : InputImageFormat.bgra8888,
          bytesPerRow: cropped.bytesPerRow,
        ),
      ),
    );
    final sideways = degrees == 90 || degrees == 270;
    final width = sideways ? cropped.height : cropped.width;
    final height = sideways ? cropped.width : cropped.height;
    double x(double pixel) =>
        cropped.left + pixel / width * cropped.widthFraction;
    double y(double pixel) =>
        cropped.top + pixel / height * cropped.heightFraction;
    return [
      for (final block in recognized.blocks)
        for (final line in block.lines)
          if ((line.confidence == null || line.confidence! >= .7) &&
              line.boundingBox.height >= 16 &&
              (line.angle == null || line.angle!.abs() <= 25))
            PlateLine(
              line.text,
              x(line.boundingBox.left),
              y(line.boundingBox.top),
              x(line.boundingBox.right),
              y(line.boundingBox.bottom),
            ),
    ];
  }

  Future<({bool skipped, List<PlateLine>? lines})> readCamera(
    CameraController camera,
  ) => throw UnsupportedError('Native scanning uses the live image stream.');
  Future<void> close() => _recognizer.close();
}
