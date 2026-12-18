import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../data/live_plate_reader.dart';
import '../../../domain/parking_rules.dart';
import '../../../domain/plate_scanning.dart';

class LivePlateCamera extends StatefulWidget {
  const LivePlateCamera({
    super.key,
    this.onFrame,
    this.onAutoCapture,
    this.shouldRead,
    this.onShutter,
    required this.settingsKey,
    this.onCameraChanged,
    this.fullFrame = false,
    this.requiredMatches = 3,
  }) : assert(
         onFrame != null || onShutter != null || onAutoCapture != null,
       );
  final Future<void> Function(
    List<String>?, {
    PlateCapture? Function()? capture,
  })?
  onFrame;
  final Future<void> Function(PlatePhoto photo)? onAutoCapture;
  final bool Function()? shouldRead;
  final ValueChanged<PlateShutter?>? onShutter;
  bool get manual => onFrame == null && onAutoCapture == null;
  final String settingsKey;
  final VoidCallback? onCameraChanged;
  final bool fullFrame;
  final int requiredMatches;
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
  late final _autoConsensus = PlateConsensus(
    requiredMatches: widget.requiredMatches,
  );
  bool _capturingAuto = false;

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
      final cameras = await discovery.timeout(const Duration(seconds: 12));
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
      if (widget.onShutter != null) {
        widget.onShutter!(_takePhoto);
      }
      if (widget.manual) {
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
        List<PlateLine>? lines;
        try {
          lines = await reader.readStill(
            file,
            bytes,
            mirrored,
            fullFrame: widget.fullFrame,
          );
        } catch (e) {
          // A valid photo can still be checked manually if OCR fails.
          debugPrint('Lỗi OCR ảnh tĩnh: ${e.runtimeType}');
        }
        final targets =
            lines == null
                ? const <PlateTarget>[]
                : scanTargets(lines, fullFrame: widget.fullFrame);
        final choices =
            targets.isNotEmpty
                ? targets.map((t) => t.plate).toList()
                : lines == null
                ? <String>[]
                : plateCandidates(lines.map((l) => l.text).join('\n'));
        return PlatePhoto(bytes, choices, mirrored: mirrored);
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
        fullFrame: widget.fullFrame,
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
      final result = await reader.readCamera(
        camera,
        fullFrame: widget.fullFrame,
      );
      if (!result.skipped && mounted && _active && camera == _camera) {
        await _deliver(result.lines, reader);
      }
    } catch (error) {
      if (camera == _camera) _frameError(error);
    }
  }

  Future<void> _deliver(List<PlateLine>? lines, LivePlateReader reader) async {
    final targets =
        lines == null
            ? <PlateTarget>[]
            : scanTargets(lines, fullFrame: widget.fullFrame);
    if (!_sameTargets(targets)) _targets.value = targets;
    if (widget.onFrame != null) {
      await widget.onFrame!(
        lines == null ? null : targets.map((t) => t.plate).toList(),
        capture:
            targets.length == 1
                ? () => reader.capture(targets.single.bounds)
                : null,
      );
    }
    if (widget.onAutoCapture != null && !_capturingAuto) {
      if (lines == null) {
        _autoConsensus.reset();
        return;
      }
      final plates = targets.map((t) => t.plate).toList();
      final now = DateTime.now();
      final confirmed =
          widget.requiredMatches <= 1
              ? (plates.length == 1
                  ? _autoConsensus.observe(plates, now)
                  : null)
              : _autoConsensus.observe(plates, now);
      if (confirmed != null && mounted && _active) {
        _autoConsensus.block(confirmed, now);
        _capturingAuto = true;
        try {
          Uint8List? bytes = await reader.snapshot();
          var mirrored = false;
          if ((bytes == null || bytes.isEmpty) && _camera != null) {
            try {
              final file = await _camera!.takePicture();
              try {
                bytes = await file.readAsBytes();
                mirrored =
                    kIsWeb &&
                    _camera!.description.lensDirection !=
                        CameraLensDirection.back;
              } finally {
                await reader.releasePhoto(file);
              }
            } catch (_) {
              // Keep confirmed plate even if camera hardware refuses concurrent still snap.
            }
          }
          if (mounted && _active) {
            await widget.onAutoCapture!(
              PlatePhoto(
                bytes ?? Uint8List(0),
                [confirmed],
                mirrored: mirrored,
              ),
            );
          }
        } finally {
          _capturingAuto = false;
        }
      }
    }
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
                      child: CustomPaint(
                        painter: _ScanGuide(
                          _targets,
                          fullFrame: widget.fullFrame,
                        ),
                      ),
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
  _ScanGuide(this.listenable, {this.fullFrame = false})
    : super(repaint: listenable);
  final ValueNotifier<List<PlateTarget>> listenable;
  final bool fullFrame;

  @override
  void paint(Canvas canvas, Size size) {
    final targets = listenable.value;
    if (!fullFrame) {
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
    } else {
      // Full-frame AI scanner: unobstructed view with subtle outer corner brackets.
      final padX = size.width * .04;
      final padY = size.height * .05;
      const len = 24.0;
      final cornerPaint =
          Paint()
            ..color =
                targets.isNotEmpty
                    ? Colors.greenAccent
                    : Colors.tealAccent.withValues(alpha: .75)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round;
      final left = padX, right = size.width - padX;
      final top = padY, bottom = size.height - padY;
      canvas.drawLine(Offset(left, top), Offset(left + len, top), cornerPaint);
      canvas.drawLine(Offset(left, top), Offset(left, top + len), cornerPaint);
      canvas.drawLine(
        Offset(right, top),
        Offset(right - len, top),
        cornerPaint,
      );
      canvas.drawLine(
        Offset(right, top),
        Offset(right, top + len),
        cornerPaint,
      );
      canvas.drawLine(
        Offset(left, bottom),
        Offset(left + len, bottom),
        cornerPaint,
      );
      canvas.drawLine(
        Offset(left, bottom),
        Offset(left, bottom - len),
        cornerPaint,
      );
      canvas.drawLine(
        Offset(right, bottom),
        Offset(right - len, bottom),
        cornerPaint,
      );
      canvas.drawLine(
        Offset(right, bottom),
        Offset(right, bottom - len),
        cornerPaint,
      );
    }

    for (final target in targets) {
      final bounds = target.bounds;
      final rect = Rect.fromLTRB(
        (bounds.left * size.width - 6).clamp(0.0, size.width),
        (bounds.top * size.height - 6).clamp(0.0, size.height),
        (bounds.right * size.width + 6).clamp(0.0, size.width),
        (bounds.bottom * size.height + 6).clamp(0.0, size.height),
      );
      final boxColor =
          targets.length == 1 ? Colors.greenAccent : Colors.orangeAccent;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(8)),
        Paint()
          ..color = boxColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5,
      );
      if (fullFrame) {
        final label = TextPainter(
          text: TextSpan(
            text: ' ${target.plate} ',
            style: const TextStyle(
              color: Color(0xFF0A1628),
              fontSize: 13,
              fontWeight: FontWeight.w800,
              letterSpacing: .6,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final tagTop = (rect.top - label.height - 8).clamp(
          4.0,
          size.height - label.height - 4,
        );
        final tagLeft = rect.left.clamp(4.0, size.width - label.width - 12);
        final tagRect = RRect.fromRectAndRadius(
          Rect.fromLTWH(tagLeft, tagTop, label.width + 8, label.height + 4),
          const Radius.circular(6),
        );
        canvas.drawRRect(tagRect, Paint()..color = boxColor);
        label.paint(canvas, Offset(tagLeft + 4, tagTop + 2));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ScanGuide oldDelegate) =>
      oldDelegate.listenable != listenable ||
      oldDelegate.fullFrame != fullFrame;
}
