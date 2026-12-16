import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';

class _AiChatItem {
  const _AiChatItem({
    required this.isUser,
    required this.text,
    this.isError = false,
    this.recommendedLots = const [],
  });
  final bool isUser;
  final bool isError;
  final String text;
  final List<Json> recommendedLots;
}

class CustomerAiAssistantScreen extends StatefulWidget {
  const CustomerAiAssistantScreen({super.key, required this.repository});
  final ParkController repository;

  @override
  State<CustomerAiAssistantScreen> createState() =>
      _CustomerAiAssistantScreenState();
}

class _CustomerAiAssistantScreenState extends State<CustomerAiAssistantScreen> {
  static const _quickPrompts = [
    'Tìm bãi ô tô giá rẻ còn chỗ ngay bây giờ',
    'Gửi xe máy 3 tiếng bãi nào tiết kiệm nhất?',
    'Bãi nào đang còn nhiều chỗ trống nhất?',
  ];

  final _input = TextEditingController();
  final _messages = <_AiChatItem>[
    const _AiChatItem(
      isUser: false,
      text:
          'Xin chào! Mình là Trợ lý AI SmartPark. Bạn có thể hỏi bằng tiếng Việt tự nhiên để tìm bãi đỗ còn chỗ, so sánh giá hoặc ước tính chi phí đỗ xe.',
    ),
  ];
  bool _busy = false;
  String? _interactionId;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<(double?, double?)> _tryLastKnownPosition() async {
    try {
      final perm = await Geolocator.checkPermission().timeout(
        const Duration(milliseconds: 800),
      );
      if (perm == LocationPermission.whileInUse ||
          perm == LocationPermission.always) {
        final pos = await Geolocator.getLastKnownPosition().timeout(
          const Duration(milliseconds: 800),
        );
        if (pos != null) return (pos.latitude, pos.longitude);
      }
    } catch (_) {}
    return (null, null);
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty || _busy) return;
    _input.clear();
    setState(() {
      _messages.add(_AiChatItem(isUser: true, text: text));
      _busy = true;
    });
    try {
      final (lat, lng) = await _tryLastKnownPosition();
      final res = await widget.repository.askCustomerAssistant(
        message: text,
        previousInteractionId: _interactionId,
        latitude: lat,
        longitude: lng,
      );
      if (!mounted) return;
      final lotsRaw = res['recommended_lots'];
      final recommended =
          lotsRaw is List
              ? lotsRaw
                  .whereType<Map>()
                  .map((m) => Map<String, dynamic>.from(m))
                  .toList()
              : const <Json>[];
      setState(() {
        if (res['interaction_id'] is String) {
          _interactionId = res['interaction_id'] as String;
        }
        _messages.add(
          _AiChatItem(
            isUser: false,
            text:
                (res['reply'] as String? ?? '').trim().isNotEmpty
                    ? (res['reply'] as String).trim()
                    : 'Chưa có gợi ý phù hợp từ hệ thống.',
            recommendedLots: recommended,
          ),
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages.add(
          _AiChatItem(
            isUser: false,
            isError: true,
            text: e.toString(),
          ),
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openLot(String lotId) {
    final found = widget.repository.lotById(lotId);
    if (found == null) {
      showMessage(context, 'Bãi này chưa có trong danh sách hiện tại.');
      return;
    }
    widget.repository.update(() => widget.repository.lot = found);
    Navigator.pushNamed(context, '/parking/detail');
  }

  @override
  Widget build(BuildContext context) {
    final online = widget.repository.online;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ParkPage(
      bottom: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _input,
                enabled: online && !_busy,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  hintText:
                      online
                          ? 'VD: Tìm bãi ô tô gần đây đỗ 2 giờ…'
                          : 'Cần kết nối mạng để hỏi Trợ lý AI',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: online && !_busy ? () => _send() : null,
              child: const Icon(Icons.send, size: 18),
            ),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const PageHeading(
            'Trợ lý AI tìm bãi',
            subtitle: 'Gợi ý bãi đỗ và ước tính chi phí từ dữ liệu trực tuyến',
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final q in _quickPrompts)
                      ActionChip(
                        label: Text(q, style: const TextStyle(fontSize: 12)),
                        onPressed: online && !_busy ? () => _send(q) : null,
                      ),
                    if (_messages.length > 1)
                      ActionChip(
                        avatar: const Icon(Icons.refresh, size: 16),
                        label: const Text('Hội thoại mới', style: TextStyle(fontSize: 12)),
                        onPressed:
                            _busy
                                ? null
                                : () => setState(() {
                                  _interactionId = null;
                                  _messages.removeRange(1, _messages.length);
                                }),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                for (final item in _messages) ...[
                  Align(
                    alignment:
                        item.isUser
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(13),
                      constraints: const BoxConstraints(maxWidth: 360),
                      decoration: BoxDecoration(
                        color:
                            item.isUser
                                ? ParkColors.blue
                                : item.isError
                                ? Colors.red.shade50
                                : isDark
                                ? Theme.of(context).colorScheme.surface
                                : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border:
                            item.isUser
                                ? null
                                : Border.all(
                                  color:
                                      item.isError
                                          ? Colors.red.shade200
                                          : ParkColors.line,
                                ),
                      ),
                      child: Txt(
                        item.text,
                        size: 13.5,
                        color:
                            item.isUser
                                ? Colors.white
                                : item.isError
                                ? Colors.red.shade800
                                : ParkColors.ink,
                      ),
                    ),
                  ),
                  for (final rec in item.recommendedLots)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: ParkCard(
                        padding: const EdgeInsets.all(12),
                        onTap: () => _openLot(rec['id'] as String? ?? ''),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Txt(
                                    rec['name'] as String? ?? '',
                                    size: 14,
                                    weight: FontWeight.w700,
                                  ),
                                  const SizedBox(height: 4),
                                  Txt(
                                    '${rec['area'] ?? ''} · ${rec['free_slots'] ?? 0} chỗ trống',
                                    size: 12,
                                    color: ParkColors.muted,
                                  ),
                                  const SizedBox(height: 4),
                                  Txt(
                                    'Ô tô ${money((rec['car_rate'] as num?)?.toInt() ?? 0)}/h · Xe máy ${money((rec['motorcycle_rate'] as num?)?.toInt() ?? 0)}/h',
                                    size: 12,
                                    color: ParkColors.blue,
                                    weight: FontWeight.w600,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(
                              Icons.arrow_forward_ios,
                              size: 16,
                              color: ParkColors.blue,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 10),
                        Txt(
                          'Trợ lý AI đang kiểm tra bãi đỗ…',
                          size: 13,
                          color: ParkColors.muted,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
