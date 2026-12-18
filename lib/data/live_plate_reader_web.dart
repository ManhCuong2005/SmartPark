import 'dart:convert';
import 'dart:js_interop';
import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;
import '../domain/plate_scanning.dart';
import 'plate_camera_image.dart';

@JS('SmartParkOCR.prepare')
external JSPromise<JSAny?> _prepare();
@JS('SmartParkOCR.read')
external JSPromise<JSString> _read(
  JSUint8Array bytes,
  JSBoolean mirrored,
  web.HTMLCanvasElement canvas,
  JSBoolean still,
  JSBoolean fullFrame,
);
@JS('SmartParkOCR.readPreview')
external JSPromise<JSString> _readPreview(
  JSString label,
  web.HTMLCanvasElement canvas,
  JSBoolean fullFrame,
);
@JS('SmartParkOCR.snapshot')
external JSPromise<JSUint8Array> _snapshot(web.HTMLCanvasElement canvas);
@JS('SmartParkOCR.close')
external JSPromise<JSAny?> _close();

class LivePlateReader {
  final _guide = web.HTMLCanvasElement();
  bool _prepared = false;
  Future<void> prepare() async {
    if (_prepared) return;
    await _prepare().toDart;
    _prepared = true;
  }

  PlateCapture? capture(PlateLine bounds) {
    final rect = plateRect(bounds, _guide.width, _guide.height);
    if (rect.width < 3 || rect.height < 3) return null;
    final rgba =
        _guide.context2D
            .getImageData(rect.left, rect.top, rect.width, rect.height)
            .data
            .toDart;
    return samplePlate(rect.width, rect.height, (x, y) {
      final i = (y * rect.width + x) * 4;
      return (77 * rgba[i] + 150 * rgba[i + 1] + 29 * rgba[i + 2]) >> 8;
    });
  }

  Future<List<PlateLine>> readStill(
    XFile file,
    Uint8List bytes,
    bool mirrored, {
    bool fullFrame = false,
  }) async {
    final raw =
        await _read(
          bytes.toJS,
          mirrored.toJS,
          _guide,
          true.toJS,
          fullFrame.toJS,
        ).toDart;
    return _lines(raw.toDart) ?? const [];
  }

  Future<Uint8List?> snapshot() async {
    if (_guide.width == 0 || _guide.height == 0) return null;
    final bytes = (await _snapshot(_guide).toDart).toDart;
    return bytes.isEmpty ? null : bytes;
  }

  Future<void> releasePhoto(XFile file) async {
    if (file.path.startsWith('blob:')) web.URL.revokeObjectURL(file.path);
  }

  Future<({bool skipped, List<PlateLine>? lines})> readCamera(
    CameraController camera, {
    bool fullFrame = false,
  }) async {
    final raw =
        (await _readPreview(
          camera.description.name.toJS,
          _guide,
          fullFrame.toJS,
        ).toDart).toDart;
    if (raw == 'skip') return (skipped: true, lines: null);
    if (raw.isEmpty) {
      final file = await camera.takePicture();
      try {
        final bytes = await file.readAsBytes();
        final mirrored =
            camera.description.lensDirection != CameraLensDirection.back;
        final jpeg =
            await _read(
              bytes.toJS,
              mirrored.toJS,
              _guide,
              false.toJS,
              fullFrame.toJS,
            ).toDart;
        return (skipped: false, lines: _lines(jpeg.toDart));
      } finally {
        await releasePhoto(file);
      }
    }
    return (skipped: false, lines: _lines(raw));
  }

  List<PlateLine>? _lines(String raw) {
    final result = jsonDecode(raw) as Map;
    if (result['usable'] != true) return null;
    return [
      for (final row in result['lines'] as List)
        PlateLine(
          row['text'] as String,
          (row['left'] as num).toDouble(),
          (row['top'] as num).toDouble(),
          (row['right'] as num).toDouble(),
          (row['bottom'] as num).toDouble(),
          uprightHeight: (row['characterHeight'] as num?)?.toDouble(),
        ),
    ];
  }

  Future<List<PlateLine>?> read(
    CameraImage image,
    CameraDescription camera,
    DeviceOrientation orientation, {
    bool fullFrame = false,
  }) => throw UnsupportedError('Browser scanning uses camera snapshots.');
  Future<void> close() async {
    if (!_prepared) return;
    _prepared = false;
    await _close().toDart;
  }
}
