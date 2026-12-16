import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';

const _validCategories = {
  'wrong_slot',
  'ticket_mismatch',
  'vehicle_damage',
  'equipment',
  'safety',
  'other',
};

const _priorityLabels = {
  'low': 'Ưu tiên thấp',
  'medium': 'Ưu tiên trung bình',
  'high': 'Ưu tiên cao',
  'urgent': 'Khẩn cấp',
};

class StaffIncidentScreen extends StatefulWidget {
  const StaffIncidentScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  State<StaffIncidentScreen> createState() => _StaffIncidentScreenState();
}

class _StaffIncidentScreenState extends State<StaffIncidentScreen> {
  final description = TextEditingController();
  final _picker = ImagePicker();
  String? lotId;
  String category = 'wrong_slot';
  bool busy = false;
  bool analyzing = false;
  String? aiPriority;
  String? aiDetectedPlate;
  String? aiSuggestedAction;
  String? aiVisionSummary;
  Uint8List? previewBytes;

  @override
  void dispose() {
    description.dispose();
    super.dispose();
  }

  Future<void> _analyzeWithAi(ImageSource source) async {
    if (analyzing || !widget.repository.online) return;
    setState(() => analyzing = true);
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 1280,
        imageQuality: 80,
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      final name = picked.name.toLowerCase();
      final mimeType =
          name.endsWith('.png')
              ? 'image/png'
              : name.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg';
      final lotName = widget.repository.lotById(lotId)?.name;
      final result = await widget.repository.analyzeIncidentImage(
        imageBase64: base64Encode(bytes),
        mimeType: mimeType,
        note: description.text,
        lotName: lotName,
      );
      if (!mounted) return;
      final nextCat = result['category'] as String?;
      final nextDesc = (result['description'] as String? ?? '').trim();
      setState(() {
        previewBytes = bytes;
        if (nextCat != null && _validCategories.contains(nextCat)) {
          category = nextCat;
        }
        if (nextDesc.isNotEmpty) {
          description.text = nextDesc;
        }
        aiPriority = result['priority'] as String?;
        aiDetectedPlate = (result['detected_plate'] as String? ?? '').trim();
        aiSuggestedAction = (result['suggested_action'] as String? ?? '').trim();
        final vd = result['vision_detections'];
        if (vd is Map) {
          final counts = vd['counts'] as Map?;
          final ms = vd['inference_ms'];
          final cars = counts?['cars'] ?? 0;
          final motos = counts?['motorcycles'] ?? 0;
          final plates = counts?['license_plates'] ?? 0;
          aiVisionSummary =
              'YOLOv8 ONNX (${ms}ms): $cars ô tô · $motos xe máy · $plates vùng biển số';
        } else {
          aiVisionSummary = null;
        }
      });
      showMessage(
        context,
        'AI đã phân loại và điền mô tả sự cố. Kiểm tra lại trước khi gửi.',
      );
    } catch (e) {
      if (mounted) {
        showMessage(context, 'Không phân tích được ảnh: $e');
      }
    } finally {
      if (mounted) setState(() => analyzing = false);
    }
  }

  Color _priorityColor(String? priority) => switch (priority) {
    'urgent' => Colors.red.shade700,
    'high' => Colors.deepOrange.shade700,
    'medium' => ParkColors.blue,
    _ => ParkColors.green,
  };

  @override
  Widget build(BuildContext context) {
    final repo = widget.repository;
    final lots = repo.assignedLots;
    lotId ??= lots.firstOrNull?.id;
    final supportsCamera =
        !kIsWeb &&
        [
          TargetPlatform.android,
          TargetPlatform.iOS,
        ].contains(defaultTargetPlatform);

    return ParkPage(
      bottom: const ParkBottomNav(active: 0, staff: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const PageHeading('Báo cáo sự cố'),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 22),
            child: Text(
              'Ghi nhận tình huống để chủ bãi theo dõi và cập nhật cách xử lý. Có thể chụp ảnh để AI Vision (Ollama cục bộ / Gemini) tự phân loại và điền mô tả nhanh.',
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(22),
            child: ParkCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.auto_awesome,
                        size: 18,
                        color: ParkColors.blue,
                      ),
                      const SizedBox(width: 6),
                      const Expanded(
                        child: Txt(
                          'Phân tích ảnh bằng AI Vision',
                          size: 14,
                          weight: FontWeight.w700,
                          color: ParkColors.blue,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (supportsCamera)
                        FilledButton.tonalIcon(
                          onPressed:
                              analyzing || busy || !repo.online
                                  ? null
                                  : () => _analyzeWithAi(ImageSource.camera),
                          icon: const Icon(Icons.camera_alt_outlined, size: 18),
                          label: Text(
                            analyzing ? 'Đang phân tích…' : 'Chụp ảnh · AI',
                          ),
                        ),
                      OutlinedButton.icon(
                        onPressed:
                            analyzing || busy || !repo.online
                                ? null
                                : () => _analyzeWithAi(ImageSource.gallery),
                        icon: const Icon(Icons.photo_library_outlined, size: 18),
                        label: Text(
                          analyzing && !supportsCamera
                              ? 'Đang phân tích…'
                              : 'Chọn ảnh · AI',
                        ),
                      ),
                    ],
                  ),
                  if (previewBytes != null) ...[
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(
                        previewBytes!,
                        height: 150,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ],
                  if (aiPriority != null ||
                      (aiSuggestedAction != null &&
                          aiSuggestedAction!.isNotEmpty)) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: ParkColors.paleBlue,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (aiPriority != null)
                            Txt(
                              'Mức độ AI đánh giá: ${_priorityLabels[aiPriority] ?? aiPriority}',
                              size: 12,
                              weight: FontWeight.w700,
                              color: _priorityColor(aiPriority),
                            ),
                          if (aiDetectedPlate != null &&
                              aiDetectedPlate!.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Txt(
                              'Biển số phát hiện: $aiDetectedPlate',
                              size: 12,
                              weight: FontWeight.w600,
                              color: ParkColors.navy,
                            ),
                          ],
                          if (aiVisionSummary != null) ...[
                            const SizedBox(height: 4),
                            Txt(
                              aiVisionSummary!,
                              size: 11.5,
                              weight: FontWeight.w600,
                              color: ParkColors.blue,
                            ),
                          ],
                          if (aiSuggestedAction != null &&
                              aiSuggestedAction!.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Txt(
                              'Gợi ý xử lý: $aiSuggestedAction',
                              size: 12,
                              color: ParkColors.navy,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  const Divider(height: 28),
                  const Text('Bãi đỗ'),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: ValueKey('lot-$lotId'),
                    // ignore: deprecated_member_use
                    value: lotId,
                    items:
                        lots
                            .map(
                              (l) => DropdownMenuItem(
                                value: l.id,
                                child: Text(l.name),
                              ),
                            )
                            .toList(),
                    onChanged:
                        busy || analyzing
                            ? null
                            : (v) => setState(() => lotId = v),
                  ),
                  const SizedBox(height: 18),
                  const Text('Loại sự cố'),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: ValueKey('cat-$category'),
                    // ignore: deprecated_member_use
                    value: category,
                    items: const [
                      DropdownMenuItem(
                        value: 'wrong_slot',
                        child: Text('Xe đỗ sai ô'),
                      ),
                      DropdownMenuItem(
                        value: 'ticket_mismatch',
                        child: Text('Vé không khớp'),
                      ),
                      DropdownMenuItem(
                        value: 'vehicle_damage',
                        child: Text('Hư hỏng phương tiện'),
                      ),
                      DropdownMenuItem(
                        value: 'equipment',
                        child: Text('Thiết bị bãi đỗ'),
                      ),
                      DropdownMenuItem(
                        value: 'safety',
                        child: Text('An toàn / an ninh'),
                      ),
                      DropdownMenuItem(value: 'other', child: Text('Khác')),
                    ],
                    onChanged:
                        busy || analyzing
                            ? null
                            : (v) => setState(() => category = v ?? category),
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: description,
                    minLines: 4,
                    maxLines: 7,
                    maxLength: 2000,
                    decoration: const InputDecoration(
                      labelText: 'Mô tả sự cố',
                      hintText: 'Nêu vị trí, tình huống và việc đã xử lý…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed:
                          busy || analyzing || !repo.online || lotId == null
                              ? null
                              : () async {
                                if (description.text.trim().length < 3) {
                                  showMessage(
                                    context,
                                    'Vui lòng nhập mô tả sự cố tối thiểu 3 ký tự.',
                                  );
                                  return;
                                }
                                setState(() => busy = true);
                                try {
                                  await repo.reportIncident(
                                    lotId!,
                                    null,
                                    category,
                                    description.text,
                                  );
                                  if (!context.mounted) return;
                                  description.clear();
                                  setState(() {
                                    previewBytes = null;
                                    aiPriority = null;
                                    aiDetectedPlate = null;
                                    aiSuggestedAction = null;
                                    aiVisionSummary = null;
                                  });
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Đã gửi báo cáo sự cố.'),
                                    ),
                                  );
                                } catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('Không gửi được: $e'),
                                      ),
                                    );
                                  }
                                } finally {
                                  if (mounted) setState(() => busy = false);
                                }
                              },
                      icon: const Icon(Icons.report_outlined),
                      label: Text(busy ? 'Đang gửi…' : 'Gửi báo cáo'),
                    ),
                  ),
                  if (!repo.online)
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: Text(
                        'Đang ngoại tuyến. Hãy kết nối lại để phân tích ảnh AI hoặc gửi báo cáo.',
                        style: TextStyle(color: Colors.deepOrange),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
