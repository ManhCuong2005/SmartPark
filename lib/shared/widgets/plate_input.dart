import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'park_widgets.dart';

/// OCR suggests text only. The operator always confirms the editable plate.
class PlateInput extends StatefulWidget {
  const PlateInput({
    super.key,
    required this.controller,
    required this.capture,
  });
  final TextEditingController controller;
  final Future<List<String>?> Function() capture;
  @override
  State<PlateInput> createState() => _PlateInputState();
}

class _PlateInputState extends State<PlateInput> {
  bool busy = false;
  List<String> candidates = [];
  @override
  Widget build(BuildContext context) => Column(
    children: [
      ParkButton(
        busy ? 'Đang nhận diện…' : 'Chụp biển số · AI OCR',
        secondary: true,
        onPressed:
            busy
                ? null
                : () async {
                  setState(() => busy = true);
                  await runAction(context, () async {
                    final result = await widget.capture();
                    if (!mounted || result == null) return;
                    if (result.isNotEmpty) await HapticFeedback.mediumImpact();
                    if (!mounted) return;
                    setState(() {
                      candidates = result;
                      if (result.length == 1) {
                        widget.controller.text = result.first;
                      }
                    });
                    if (result.isEmpty && context.mounted) {
                      showMessage(
                        context,
                        'Chưa đọc được biển số. Hãy chụp lại hoặc nhập tay.',
                      );
                    }
                  });
                  if (mounted) setState(() => busy = false);
                },
      ),
      Wrap(
        spacing: 8,
        children: [
          for (final plate in candidates)
            ActionChip(
              label: Text(plate),
              onPressed: () => widget.controller.text = plate,
            ),
        ],
      ),
      const SizedBox(height: 14),
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: widget.controller,
        builder:
            (context, value, _) => TextField(
              controller: widget.controller,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: 'Biển số thực tế',
                prefixIcon: const Icon(Icons.pin_outlined),
                suffixIcon:
                    value.text.isEmpty
                        ? null
                        : IconButton(
                          tooltip: 'Xóa biển số',
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: widget.controller.clear,
                        ),
              ),
            ),
      ),
      const SizedBox(height: 12),
      const Txt(
        'Bạn có thể nhập tay hoặc sửa kết quả quét. Hãy đối chiếu biển số trước khi xác nhận.',
        size: 13,
        color: ParkColors.muted,
        height: 1.4,
      ),
    ],
  );
}
