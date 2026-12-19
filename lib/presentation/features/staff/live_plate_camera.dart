import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../data/live_plate_reader.dart';
import '../../../domain/plate_scanning.dart';

class LivePlateCamera extends StatefulWidget {
  const LivePlateCamera({
    super.key,
    this.onFrame,
    this.shouldRead,
    this.onShutter,
    required this.settingsKey,
    this.onCameraChanged,
  }) : assert((onFrame == null) != (onShutter == null));
  final Future<void> Function(
    List<String>?, {
    PlateCapture? Function()? capture,
  })?
  onFrame;
  final bool Function()? shouldRead;
  final ValueChanged<PlateShutter?>? onShutter;
  bool get manual => onShutter != null;
  final String settingsKey;
  final VoidCallback? onCameraChanged;
  @override
  State<LivePlateCamera> createState() => _LivePlateCameraState();
}

class _LivePlateCameraState extends State<LivePlateCamera>
    with WidgetsBindingObserver {
  CameraController? _camera;
  LivePlateReader? _reader;
  Future<void>? _frame, _opening, _releasing;
  Timer? _webTimer;
  final _nativeInterval = Stopwatch();
  String? _error;
  bool _active = true, _closing = false;
  bool _ready = false;
  bool _chooseCamera = false;
  List<CameraDescription> _cameras = [];
  String? _selectedCamera;
  int _generation = 0;
  final _targets = ValueNotifier<List<PlateTarget>>(const []);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open());
  }

  Future<void> _open() =>
      _opening ??= _initialize().whenComplete(() => _opening = null);
  Future<void> _initialize() async {
    await _releasing;
    if (!mounted || !_active || _closing) return;
    final generation = ++_generation;
    try {
      // Some devices never answer discovery. Keep manual entry and retry usable.
      final discovery = availableCameras();
      final cameras =
          widget.manual
              ? await discovery.timeout(const Duration(seconds: 12))
              : await discovery;
      if (!mounted || !_active || generation != _generation) return;
      if (cameras.isEmpty) throw StateError('Không tìm thấy camera.');
      final preferences = await SharedPreferences.getInstance();
      _selectedCamera ??= preferences.getString(widget.settingsKey);
      if (!mounted || !_active || generation != _generation) return;
      _cameras = cameras;
      if ((!widget.manual && _selectedCamera == null && cameras.length > 1) ||
          (_selectedCamera != null &&
              !cameras.any((c) => c.name == _selectedCamera))) {
        setState(() => _chooseCamera = true);
        return;
      }
      final description =
          cameras.where((c) => c.name == _selectedCamera).firstOrNull ??
          cameras
              .where((c) => c.lensDirection == CameraLensDirection.back)
              .firstOrNull ??
          cameras.first;
      _selectedCamera = description.name;
      final camera = CameraController(
        description,
        widget.manual ? ResolutionPreset.veryHigh : ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup:
            defaultTargetPlatform == TargetPlatform.iOS
                ? ImageFormatGroup.bgra8888
                : ImageFormatGroup.nv21,
      );
      _camera = camera;
      await camera.initialize();
      if (!mounted || !_active || generation != _generation) return;
      if (!kIsWeb) {
        try {
          await camera.setFocusMode(FocusMode.auto);
          await camera.setExposureMode(ExposureMode.auto);
        } on CameraException {
          // Fixed-focus cameras can still deliver readable frames.
          if (!widget.manual) rethrow;
        }
      }
      final reader = LivePlateReader();
      _reader = reader;
      await reader.prepare();
      if (!mounted || !_active || generation != _generation) return;
      setState(() {
        _error = null;
        _ready = true;
      });
      if (widget.manual) {
        widget.onShutter!(_takePhoto);
        return;
      }
      if (kIsWeb) {
        // The timer already limits sampling. A second wall-clock check can
        // discard alternate ticks when the browser fires slightly early.
        _webTimer = Timer.periodic(const Duration(milliseconds: 80), (_) {
          if (_canRead) {
            _frame = _readPhoto(
              camera,
              reader,
            ).whenComplete(() => _frame = null);
          }
        });
      } else {
        await camera.startImageStream((image) {
          if (_canRead) {
            _frame = _readImage(
              image,
              camera,
              reader,
            ).whenComplete(() => _frame = null);
          }
        });
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        widget.onShutter?.call(null);
        setState(
          () =>
              _error =
                  'Chưa mở được camera/OCR. Kiểm tra quyền camera và kết nối.\n$error',
        );
      }
    } finally {
      if (!mounted || !_active || generation != _generation) await _release();
    }
  }

  Future<PlatePhoto> _takePhoto() async {
    final camera = _camera;
    final reader = _reader;
    if (!_ready ||
        !_active ||
        _frame != null ||
        camera == null ||
        reader == null) {
      throw StateError('Camera chưa sẵn sàng.');
    }
    // Keep the camera and OCR reader alive until the temporary photo is released.
    final done = Completer<void>();
    _frame = done.future;
    try {
      final file = await camera.takePicture();
      try {
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) throw StateError('Ảnh trống.');
        final mirrored =
            kIsWeb &&
            camera.description.lensDirection != CameraLensDirection.back;
        try {
          final choices = await reader.readStill(file, bytes, mirrored);
          return PlatePhoto(bytes, choices, mirrored: mirrored);
        } catch (e) {
          // A valid photo can still be checked manually if OCR fails.
          debugPrint('Lỗi OCR ảnh tĩnh: ${e.runtimeType}');
          return PlatePhoto(
            bytes,
            const [],
            mirrored: mirrored,
            ocrFailed: true,
          );
        }
      } finally {
        await reader.releasePhoto(file);
      }
    } finally {
      _frame = null;
      done.complete();
    }
  }

  bool get _canRead {
    if (!_active ||
        _closing ||
        _error != null ||
        _frame != null ||
        !(widget.shouldRead?.call() ?? true) ||
        (_nativeInterval.isRunning &&
            _nativeInterval.elapsedMilliseconds < 80)) {
      return false;
    }
    if (!kIsWeb) {
      _nativeInterval
        ..reset()
        ..start();
    }
    return true;
  }

  Future<void> _readImage(
    CameraImage image,
    CameraController camera,
    LivePlateReader reader,
  ) async {
    try {
      final lines = await reader.read(
        image,
        camera.description,
        camera.value.deviceOrientation,
      );
      if (mounted && _active && camera == _camera) {
        await _deliver(lines, reader);
      }
    } catch (error) {
      if (camera == _camera) _frameError(error);
    }
  }

  Future<void> _readPhoto(
    CameraController camera,
    LivePlateReader reader,
  ) async {
    try {
      final result = await reader.readCamera(camera);
      if (!result.skipped && mounted && _active && camera == _camera) {
        await _deliver(result.lines, reader);
      }
    } catch (error) {
      if (camera == _camera) _frameError(error);
    }
  }

  Future<void> _deliver(List<PlateLine>? lines, LivePlateReader reader) async {
    final targets = lines == null ? <PlateTarget>[] : scanTargets(lines);
    if (!_sameTargets(targets)) _targets.value = targets;
    await widget.onFrame!(
      lines == null ? null : targets.map((t) => t.plate).toList(),
      capture:
          targets.length == 1
              ? () => reader.capture(targets.single.bounds)
              : null,
    );
  }

  bool _sameTargets(List<PlateTarget> next) {
    final previous = _targets.value;
    if (next.length != previous.length) return false;
    for (var i = 0; i < next.length; i++) {
      final a = previous[i].bounds, b = next[i].bounds;
      if (next[i].plate != previous[i].plate ||
          (a.left - b.left).abs() > .002 ||
          (a.top - b.top).abs() > .002 ||
          (a.right - b.right).abs() > .002 ||
          (a.bottom - b.bottom).abs() > .002) {
        return false;
      }
    }
    return true;
  }

  void _frameError(Object error) {
    if (mounted && _active) {
      widget.onShutter?.call(null);
      setState(() => _error = 'Camera/OCR gặp lỗi.\n$error');
    }
  }

  Future<void> _selectCamera(String name) async {
    if (_opening != null || _releasing != null) return;
    _selectedCamera = name;
    _generation++;
    try {
      await _release();
      if (!mounted || !_active) return;
      widget.onCameraChanged?.call();
      final preferences = await SharedPreferences.getInstance();
      if (!await preferences.setString(widget.settingsKey, name)) {
        throw StateError('Không lưu được camera.');
      }
      setState(() {
        _chooseCamera = false;
        _error = null;
      });
      await _open();
    } catch (error) {
      _frameError(error);
    }
  }

  Future<void> _release() =>
      _releasing ??= _disposeCamera().whenComplete(() => _releasing = null);
  Future<void> _disposeCamera() async {
    if (_ready && mounted && !_closing) widget.onShutter?.call(null);
    _ready = false;
    if (mounted && !_closing) _targets.value = const [];
    _webTimer?.cancel();
    _webTimer = null;
    final camera = _camera;
    _camera = null;
    try {
      if (camera?.value.isStreamingImages == true) {
        await camera!.stopImageStream();
      }
      await _frame;
    } finally {
      await camera?.dispose();
      await _reader?.close();
      _reader = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    if (!_active) {
      _generation++;
      unawaited(_release());
    } else {
      unawaited(_opening?.then((_) => _open()) ?? _open());
    }
  }

  @override
  void dispose() {
    _closing = true;
    _targets.dispose();
    _active = false;
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    // Let pending initialization finish before freeing its native resources.
    unawaited((_opening ?? Future<void>.value()).whenComplete(_release));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_chooseCamera) {
      return Center(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(24),
          children: [
            const Text(
              'Chọn đúng camera cho làn này',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: 20),
            ),
            const SizedBox(height: 16),
            for (var i = 0; i < _cameras.length; i++)
              TextButton(
                onPressed: () => _selectCamera(_cameras[i].name),
                child: Text(
                  'Camera ${i + 1} · ${_cameras[i].name}',
                  style: const TextStyle(color: Colors.white),
                ),
              ),
          ],
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.manual
                    ? 'Chưa mở được camera hoặc OCR. Hãy kiểm tra quyền camera hoặc nhập biển số.'
                    : _error!,
                style: const TextStyle(color: Colors.white),
                textAlign: TextAlign.center,
              ),
              TextButton(
                onPressed: () async {
                  setState(() => _error = null);
                  await _release();
                  await _open();
                },
                child: const Text(
                  'Mở lại camera',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized || !_ready) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text(
              'Đang khởi động camera và OCR…',
              style: TextStyle(color: Colors.white),
            ),
          ],
        ),
      );
    }
    final flipPreview =
        kIsWeb && camera.description.lensDirection != CameraLensDirection.back;
    // AspectRatio keeps the guide coordinates identical to OCR coordinates.
    return Column(
      children: [
        if (_cameras.length > 1)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: DropdownButton<String>(
              value: _selectedCamera,
              isExpanded: true,
              underline: const SizedBox.shrink(),
              iconEnabledColor: Colors.white70,
              dropdownColor: const Color(0xFF132944),
              style: const TextStyle(color: Colors.white),
              items: [
                for (var i = 0; i < _cameras.length; i++)
                  DropdownMenuItem(
                    value: _cameras[i].name,
                    child: Text(
                      'Camera ${i + 1} · ${_cameras[i].name}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (name) async {
                if (name != null && name != _selectedCamera) {
                  await _selectCamera(name);
                }
              },
            ),
          ),
        Expanded(
          child: Center(
            child: Transform.flip(
              // camera_web mirrors both preview and JPEG for non-rear cameras.
              flipX: flipPreview,
              child: CameraPreview(
                camera,
                child: Transform.flip(
                  flipX: flipPreview,
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(painter: _ScanGuide(_targets)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ScanGuide extends CustomPainter {
  _ScanGuide(this.listenable) : super(repaint: listenable);
  final ValueNotifier<List<PlateTarget>> listenable;
  @override
  void paint(Canvas canvas, Size size) {
    final region = Rect.fromLTRB(
      size.width * .1,
      size.height * .25,
      size.width * .9,
      size.height * .75,
    );
    final shade =
        Path()
          ..addRect(Offset.zero & size)
          ..addRect(region)
          ..fillType = PathFillType.evenOdd;
    canvas.drawPath(shade, Paint()..color = Colors.black45);
    canvas.drawRRect(
      RRect.fromRectAndRadius(region, const Radius.circular(12)),
      Paint()
        ..color = Colors.tealAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    final targets = listenable.value;
    for (final target in targets) {
      final bounds = target.bounds;
      canvas.drawRect(
        Rect.fromLTRB(
          bounds.left * size.width,
          bounds.top * size.height,
          bounds.right * size.width,
          bounds.bottom * size.height,
        ),
        Paint()
          ..color =
              targets.length == 1 ? Colors.greenAccent : Colors.orangeAccent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ScanGuide oldDelegate) =>
      oldDelegate.listenable != listenable;
}
