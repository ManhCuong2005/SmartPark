import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../../data/live_plate_reader.dart';
import '../../../domain/local_ai_service.dart';
import '../../../domain/parking_rules.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../park_controller.dart';

/// Màn hình báo cáo sự cố có AI chạy trực tiếp trên máy cho App Nhân viên:
/// Chụp/chọn ảnh sự cố -> AI tự đọc biển số (ML Kit/Tesseract), tự phân loại & viết mô tả.
class StaffIncidentScreen extends StatefulWidget {
  const StaffIncidentScreen({
    super.key,
    required this.repository,
    this.initialLotId,
  });

  final ParkController repository;
  final String? initialLotId;

  @override
  State<StaffIncidentScreen> createState() => _StaffIncidentScreenState();
}

class _StaffIncidentScreenState extends State<StaffIncidentScreen> {
  final _picker = ImagePicker();
  final _reader = LivePlateReader();
  final _plateController = TextEditingController();
  final _descController = TextEditingController();

  String? _lotId;
  String _category = 'wrong_slot';
  String _severity = 'Trung bình';
  Uint8List? _photoBytes;
  LocalIncidentAnalysis? _analysis;
  bool _analyzing = false;
  bool _submitting = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    final lots = widget.repository.staffLots;
    if (widget.initialLotId != null &&
        lots.any((l) => l.id == widget.initialLotId)) {
      _lotId = widget.initialLotId;
    } else if (lots.isNotEmpty) {
      _lotId = lots.first.id;
    }
  }

  @override
  void dispose() {
    _plateController.dispose();
    _descController.dispose();
    unawaited(_reader.close());
    super.dispose();
  }

  ParkingLot? get _selectedLot =>
      widget.repository.staffLots.where((l) => l.id == _lotId).firstOrNull;

  Future<void> _captureAndAnalyze(ImageSource source) async {
    if (_analyzing) return;
    setState(() {
      _analyzing = true;
      _statusMessage = null;
    });
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();

      // Run on-device OCR (ML Kit on Android/iOS, Tesseract.js on Web)
      var ocrLines = <String>[];
      try {
        await _reader.prepare();
        final lines = await _reader.readStill(file, bytes, false);
        ocrLines = lines.map((l) => l.text).toList();
      } catch (_) {
        // Fallback smoothly if camera OCR runtime isn't ready yet.
      }

      final result = LocalIncidentAiAnalyzer.analyze(
        imageBytes: bytes,
        ocrLines: ocrLines,
        lotName: _selectedLot?.name ?? 'Bãi SmartPark',
        hintNote: _descController.text,
      );

      if (!mounted) return;
      setState(() {
        _photoBytes = bytes;
        _analysis = result;
        _category = result.categoryCode;
        _severity = result.severity;
        if (result.detectedPlate.isNotEmpty) {
          _plateController.text = result.detectedPlate;
        }
        _descController.text = result.description;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusMessage =
            'Chưa đọc được ảnh sự cố. Hãy thử chụp lại hoặc nhập thông tin thủ công.';
      });
    } finally {
      if (mounted) setState(() => _analyzing = false);
    }
  }

  void _regenerateDescription() {
    final bytes = _photoBytes ?? Uint8List(0);
    final plate = normalizePlate(_plateController.text);
    final catLabel =
        LocalIncidentAiAnalyzer.categories[_category] ?? 'Sự cố vận hành';
    final result = LocalIncidentAiAnalyzer.analyze(
      imageBytes: bytes,
      ocrLines: [if (plate.isNotEmpty) plate, catLabel],
      lotName: _selectedLot?.name ?? 'Bãi SmartPark',
      hintNote: catLabel,
    );
    setState(() {
      _analysis = result;
      _descController.text =
          '[$catLabel · Mức $_severity] Ghi nhận tại ${_selectedLot?.name ?? 'bãi đỗ'}. '
          '${plate.isNotEmpty ? 'Biển số: $plate. ' : ''}'
          '${result.description.split('. ').skip(1).join('. ')}';
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final lot = _selectedLot;
    if (lot == null) {
      setState(() => _statusMessage = 'Chưa có bãi trực được phân công.');
      return;
    }
    final plate = normalizePlate(_plateController.text);
    if (!isValidPlate(plate)) {
      setState(
        () =>
            _statusMessage =
                'Vui lòng nhập hoặc xác nhận biển số hợp lệ (VD: 43A12345) để gửi báo cáo lên hệ thống.',
      );
      return;
    }
    final description = _descController.text.trim();
    if (description.isEmpty) {
      setState(() => _statusMessage = 'Vui lòng nhập mô tả sự cố.');
      return;
    }

    setState(() {
      _submitting = true;
      _statusMessage = null;
    });
    try {
      final catLabel =
          LocalIncidentAiAnalyzer.categories[_category] ?? 'Sự cố';
      final fullDescription =
          description.startsWith('[')
              ? description
              : '[$catLabel · Mức $_severity] $description';
      final trimmed =
          fullDescription.length > 980
              ? fullDescription.substring(0, 980)
              : fullDescription;

      await widget.repository.backend.execute(
        const Uuid().v4(),
        'report.create',
        {
          'id': const Uuid().v4(),
          'lot_id': lot.id,
          'plate': plate,
          'description': trimmed,
          'note': 'Nhân viên báo cáo qua AI cục bộ',
        },
      );
      if (!mounted) return;
      unawaited(widget.repository.refresh());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã gửi báo cáo sự cố ($catLabel · $plate) tới quản trị bãi.',
          ),
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage =
            e is ParkFailure
                ? e.message
                : 'Chưa gửi được báo cáo. Vui lòng kiểm tra kết nối và thử lại.';
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lots = widget.repository.staffLots;
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return ParkPage(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeading('Báo cáo sự cố AI'),
          const SizedBox(height: 6),
          const Txt(
            'Chụp ảnh hiện trường để AI chạy trực tiếp trên máy tự phân loại, đọc biển số và viết mô tả.',
            color: ParkColors.muted,
            size: 13,
          ),
          const SizedBox(height: 14),
          if (lots.isEmpty)
            const ParkCard(
              child: Txt(
                'Tài khoản chưa được phân công bãi trực nào.',
                color: ParkColors.muted,
              ),
            )
          else ...[
            DropdownButtonFormField<String>(
              // ignore: deprecated_member_use
              value: _lotId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Bãi xảy ra sự cố'),
              items: [
                for (final lot in lots)
                  DropdownMenuItem(value: lot.id, child: Text(lot.name)),
              ],
              onChanged: (v) => setState(() => _lotId = v),
            ),
            const SizedBox(height: 14),
            ParkCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        color: colors.primary,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Txt(
                          'Ảnh hiện trường & Phân tích AI cục bộ',
                          weight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_photoBytes != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(
                        _photoBytes!,
                        height: 180,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed:
                              _analyzing
                                  ? null
                                  : () =>
                                      _captureAndAnalyze(ImageSource.camera),
                          icon: const Icon(Icons.photo_camera_rounded),
                          label: Text(
                            _analyzing ? 'Đang phân tích…' : 'Chụp ảnh AI',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed:
                              _analyzing
                                  ? null
                                  : () =>
                                      _captureAndAnalyze(ImageSource.gallery),
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('Chọn ảnh'),
                        ),
                      ),
                    ],
                  ),
                  if (_analysis != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color:
                            dark
                                ? colors.primary.withValues(alpha: .16)
                                : ParkColors.paleBlue,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Txt(
                            'AI đề xuất: ${_analysis!.categoryLabel} · Mức ${_analysis!.severity}',
                            weight: FontWeight.w700,
                            size: 13,
                            color: colors.primary,
                          ),
                          const SizedBox(height: 3),
                          Txt(
                            _analysis!.visualSummary,
                            size: 12,
                            color: ParkColors.muted,
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            const Txt('Phân loại sự cố', weight: FontWeight.w700, size: 14),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final entry in LocalIncidentAiAnalyzer.categories.entries)
                  ChoiceChip(
                    label: Text(entry.value),
                    selected: _category == entry.key,
                    onSelected: (_) {
                      setState(() => _category = entry.key);
                      if (_descController.text.isNotEmpty) {
                        _regenerateDescription();
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 14),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _plateController,
              builder:
                  (context, value, _) => TextField(
                    controller: _plateController,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: 'Biển số xe liên quan (AI đọc từ ảnh)',
                      hintText: '43A12345 hoặc 59X212345',
                      suffixIcon:
                          value.text.isEmpty
                              ? null
                              : IconButton(
                                tooltip: 'Xóa biển số',
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: _plateController.clear,
                              ),
                    ),
                  ),
            ),
            if (_analysis != null && _analysis!.plateCandidates.length > 1) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final p in _analysis!.plateCandidates)
                    ActionChip(
                      label: Text(p),
                      onPressed: () => setState(() => _plateController.text = p),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            TextField(
              controller: _descController,
              maxLines: 4,
              maxLength: 900,
              decoration: InputDecoration(
                labelText: 'Mô tả sự cố (AI tự viết — có thể chỉnh sửa)',
                alignLabelWithHint: true,
                suffixIcon: IconButton(
                  tooltip: 'AI viết lại mô tả',
                  icon: const Icon(Icons.auto_fix_high_rounded),
                  onPressed: _regenerateDescription,
                ),
              ),
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 8),
              Txt(
                _statusMessage!,
                color: colors.error,
                weight: FontWeight.w600,
                size: 13,
              ),
            ],
            const SizedBox(height: 16),
            ParkButton(
              _submitting ? 'Đang gửi báo cáo…' : 'Gửi báo cáo sự cố',
              onPressed: _submitting ? null : _submit,
            ),
          ],
        ],
      ),
    );
  }
}
