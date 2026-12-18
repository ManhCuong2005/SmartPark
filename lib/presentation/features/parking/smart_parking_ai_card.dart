import 'package:flutter/material.dart';

import '../../../domain/local_ai_service.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../park_controller.dart';

/// Thẻ Trợ lý AI tìm bãi thông minh nhúng trực tiếp trên trang Khách hàng.
/// Chạy 100% cục bộ trên máy (không cần API key), tự gợi ý bãi tốt nhất và ước tính phí.
class SmartParkingAiCard extends StatefulWidget {
  const SmartParkingAiCard({
    super.key,
    required this.repository,
    this.onOpenChat,
    this.compact = false,
  });

  final ParkController repository;
  final VoidCallback? onOpenChat;
  final bool compact;

  @override
  State<SmartParkingAiCard> createState() => _SmartParkingAiCardState();
}

class _SmartParkingAiCardState extends State<SmartParkingAiCard> {
  final _queryController = TextEditingController();
  String _kind = 'car';
  int _hours = 2;
  String _priority = 'best'; // best | cheap | spaces
  String _customQuery = '';
  bool _expanded = true;
  bool _showPromptInput = false;

  @override
  void initState() {
    super.initState();
    _expanded = !widget.compact;
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  List<LocalLotInfo> _buildLotInfos() {
    final repo = widget.repository;
    final capRows = repo.snapshot.rows('capacities');
    int remainingFor(String lotId, String kind, int fallback) {
      for (final row in capRows) {
        if (row['lot_id'] == lotId && row['vehicle_kind'] == kind) {
          final rem = (row['remaining'] as num?)?.toInt();
          if (rem != null) return rem;
        }
      }
      return fallback;
    }

    return repo.lots
        .map(
          (l) => LocalLotInfo(
            id: l.id,
            name: l.name,
            area: l.area,
            hourlyRate: l.hourlyRate,
            motorcycleRate:
                l.motorcycleRate > 0 ? l.motorcycleRate : l.hourlyRate,
            carAvailable: remainingFor(l.id, 'car', l.spaces),
            motoAvailable: remainingFor(l.id, 'motorcycle', l.spaces),
            totalSpaces: l.spaces,
            enabled: true,
            latitude: l.latitude,
            longitude: l.longitude,
          ),
        )
        .toList();
  }

  String _effectivePrompt() {
    if (_customQuery.trim().isNotEmpty) return _customQuery.trim();
    final kindText = _kind == 'motorcycle' ? 'xe máy' : 'ô tô';
    final prefText = switch (_priority) {
      'cheap' => 'rẻ nhất giá tốt',
      'spaces' => 'còn nhiều chỗ trống',
      _ => 'phù hợp nhất còn chỗ',
    };
    return 'Tìm bãi $kindText $prefText gửi $_hours tiếng';
  }

  void _openLotDetail(String lotId) {
    final matched =
        widget.repository.lots.where((l) => l.id == lotId).firstOrNull;
    if (matched == null) return;
    widget.repository.update(() => widget.repository.lot = matched);
    Navigator.pushNamed(context, '/parking/detail');
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final lots = _buildLotInfos();
    final aiResponse = LocalParkingAssistant.answer(
      messages: [
        {'role': 'user', 'text': _effectivePrompt()},
      ],
      lots: lots,
    );
    final suggestions =
        (aiResponse['suggestions'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .take(_showPromptInput ? 2 : 1)
            .toList();

    return ParkCard(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      borderColor: colors.primary.withValues(alpha: dark ? .45 : .28),
      color: dark ? const Color(0xFF162438) : const Color(0xFFF6F9FF),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  color: colors.onPrimary,
                  size: 17,
                ),
              ),
              const SizedBox(width: 9),
              const Expanded(
                child: Txt(
                  'Trợ lý AI tìm bãi thông minh',
                  size: 14,
                  weight: FontWeight.w700,
                ),
              ),
              if (widget.compact)
                IconButton(
                  tooltip: _expanded ? 'Thu gọn AI' : 'Mở rộng AI',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _expanded = !_expanded),
                  icon: Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                  ),
                )
              else ...[
                TextButton(
                  onPressed:
                      () => setState(() => _showPromptInput = !_showPromptInput),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size(0, 30),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(
                    _showPromptInput ? 'Thu gọn' : 'Hỏi nhanh',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                if (widget.onOpenChat != null)
                  TextButton(
                    onPressed: widget.onOpenChat,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 30),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('Chat AI', style: TextStyle(fontSize: 12)),
                  ),
              ],
            ],
          ),
          if (_expanded) ...[
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: const Text('Ô tô', style: TextStyle(fontSize: 12)),
                    selected: _kind == 'car',
                    onSelected: (_) => setState(() {
                      _kind = 'car';
                      _customQuery = '';
                      _queryController.clear();
                    }),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: const Text('Xe máy', style: TextStyle(fontSize: 12)),
                    selected: _kind == 'motorcycle',
                    onSelected: (_) => setState(() {
                      _kind = 'motorcycle';
                      _customQuery = '';
                      _queryController.clear();
                    }),
                  ),
                  const SizedBox(width: 6),
                  for (final h in const [1, 2, 3, 8]) ...[
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(
                        h == 8 ? 'Cả ngày' : '${h}h',
                        style: const TextStyle(fontSize: 12),
                      ),
                      selected: _hours == h,
                      onSelected: (_) => setState(() {
                        _hours = h;
                        _customQuery = '';
                        _queryController.clear();
                      }),
                    ),
                    const SizedBox(width: 6),
                  ],
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: const Text('Giá rẻ', style: TextStyle(fontSize: 12)),
                    selected: _priority == 'cheap',
                    onSelected: (v) => setState(() {
                      _priority = v ? 'cheap' : 'best';
                      _customQuery = '';
                      _queryController.clear();
                    }),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    label: const Text(
                      'Nhiều chỗ',
                      style: TextStyle(fontSize: 12),
                    ),
                    selected: _priority == 'spaces',
                    onSelected: (v) => setState(() {
                      _priority = v ? 'spaces' : 'best';
                      _customQuery = '';
                      _queryController.clear();
                    }),
                  ),
                ],
              ),
            ),
            if (_showPromptInput) ...[
              const SizedBox(height: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _queryController,
                builder:
                    (context, value, _) => TextField(
                      controller: _queryController,
                      textInputAction: TextInputAction.search,
                      onChanged: (v) => setState(() => _customQuery = v),
                      onSubmitted: (v) => setState(() => _customQuery = v),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'VD: Tìm bãi ô tô rẻ nhất 3 tiếng...',
                        prefixIcon: const Icon(
                          Icons.auto_awesome_outlined,
                          size: 18,
                        ),
                        suffixIcon:
                            value.text.isEmpty
                                ? null
                                : IconButton(
                                  tooltip: 'Xóa câu hỏi AI',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                  ),
                                  onPressed: () {
                                    _queryController.clear();
                                    setState(() => _customQuery = '');
                                  },
                                ),
                      ),
                    ),
              ),
            ],
            const SizedBox(height: 8),
            if (suggestions.isEmpty)
              const Txt(
                'Chưa có bãi đỗ khả dụng để gợi ý.',
                size: 12,
                color: ParkColors.muted,
              )
            else
              for (var i = 0; i < suggestions.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                _AiLotSuggestionTile(
                  item: suggestions[i],
                  best: i == 0,
                  onBook:
                      () => _openLotDetail(
                        (suggestions[i]['lot_id'] ?? '').toString(),
                      ),
                ),
              ],
          ],
        ],
      ),
    );
  }
}

class _AiLotSuggestionTile extends StatelessWidget {
  const _AiLotSuggestionTile({
    required this.item,
    required this.best,
    required this.onBook,
  });

  final Json item;
  final bool best;
  final VoidCallback onBook;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final name = (item['name'] ?? '').toString();
    final area = (item['area'] ?? '').toString();
    final reason = (item['reason'] ?? '').toString();
    final hours = (item['hours'] as num?)?.toInt() ?? 2;
    final fee = (item['estimated_fee'] as num?)?.toInt() ?? 0;
    final kind = (item['kind'] ?? 'car').toString();

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(
          color:
              best
                  ? colors.primary.withValues(alpha: dark ? .55 : .35)
                  : Theme.of(context).dividerColor,
        ),
      ),
      clipBehavior: Clip.hardEdge,
      child: InkWell(
        onTap: onBook,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Txt(name, size: 13.5, weight: FontWeight.w700),
                    const SizedBox(height: 2),
                    Txt(
                      '$area · ${kind == 'motorcycle' ? 'Xe máy' : 'Ô tô'} · $hours giờ',
                      size: 11.5,
                      color: ParkColors.muted,
                    ),
                    if (reason.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Txt(
                        reason,
                        size: 11,
                        color:
                            dark ? const Color(0xFF62DBB6) : ParkColors.green,
                        weight: FontWeight.w600,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Txt(
                    money(fee),
                    size: 14,
                    weight: FontWeight.w800,
                    color: colors.primary,
                  ),
                  const SizedBox(height: 3),
                  FilledButton.tonal(
                    onPressed: onBook,
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 2,
                      ),
                    ),
                    child: const Text(
                      'Đặt bãi này',
                      style: TextStyle(fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
