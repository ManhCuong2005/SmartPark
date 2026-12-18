import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../../domain/plate_scanning.dart';

class PlatePreview extends StatefulWidget {
  const PlatePreview({super.key, required this.shot});
  final PlateCapture shot;

  @override
  State<PlatePreview> createState() => _PlatePreviewState();
}

class _PlatePreviewState extends State<PlatePreview> {
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    final shot = widget.shot;
    final rgba = Uint8List(shot.gray.length * 4);
    for (var i = 0; i < shot.gray.length; i++) {
      final p = i * 4;
      rgba[p] = rgba[p + 1] = rgba[p + 2] = shot.gray[i];
      rgba[p + 3] = 255;
    }
    ui.decodeImageFromPixels(
      rgba,
      shot.width,
      shot.height,
      ui.PixelFormat.rgba8888,
      (image) {
        if (!mounted) {
          image.dispose();
          return;
        }
        setState(() => _image = image);
      },
    );
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Ảnh biển số vừa quét',
    image: true,
    child: RawImage(image: _image, width: 116, height: 60, fit: BoxFit.contain),
  );
}
