import 'dart:io';
import 'dart:ui' as ui;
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

  Future<List<PlateLine>> readStill(
    XFile file,
    Uint8List bytes,
    bool mirrored, {
    bool fullFrame = false,
  }) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final image = (await codec.getNextFrame()).image;
      final width = image.width, height = image.height;
      image.dispose();
      final text = await _recognizer.processImage(
        InputImage.fromFilePath(file.path),
      );
      return _lines(text, width, height);
    } finally {
      codec.dispose();
    }
  }

  Future<void> releasePhoto(XFile file) async {
    try {
      await File(file.path).delete();
    } on FileSystemException catch (e) {
      debugPrint('Không thể xóa ảnh tạm của camera: ${e.osError?.errorCode}');
    }
  }

  Future<Uint8List?> snapshot() async => null;

  Future<List<PlateLine>?> read(
    CameraImage image,
    CameraDescription camera,
    DeviceOrientation orientation, {
    bool fullFrame = false,
  }) async {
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
    final cropped = preparePlateCameraImage(
      image,
      degrees,
      android: android,
      fullFrame: fullFrame,
    );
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
    return _lines(recognized, width, height, crop: cropped);
  }

  List<PlateLine> _lines(
    RecognizedText recognized,
    int width,
    int height, {
    PlateCameraImage? crop,
  }) {
    double x(double pixel) =>
        (crop?.left ?? 0) + pixel / width * (crop?.widthFraction ?? 1);
    double y(double pixel) =>
        (crop?.top ?? 0) + pixel / height * (crop?.heightFraction ?? 1);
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
    CameraController camera, {
    bool fullFrame = false,
  }) => throw UnsupportedError('Native scanning uses the live image stream.');
  Future<void> close() => _recognizer.close();
}
