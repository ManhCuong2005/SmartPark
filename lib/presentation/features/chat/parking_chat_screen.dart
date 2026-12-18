import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/format/vi_date_format.dart';
import '../../park_controller.dart';
import '../booking/payment_screen.dart';

typedef _ChatBooking =
    ({
      String lotId,
      String summary,
      DateTime start,
      DateTime end,
      List<String> kinds,
    });

String _vietnamTime(DateTime time) {
  final vietnam = time.toUtc().add(const Duration(hours: 7));
  return formatViDateTime(vietnam);
}

class ParkingChatScreen extends StatefulWidget {
  const ParkingChatScreen({
    super.key,
    required this.repository,
    required this.send,
  });

  final ParkController repository;
  final Future<Json> Function(List<Json>) send;

  static Future<void> show(BuildContext context, WidgetBuilder builder) =>
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        constraints: const BoxConstraints(maxWidth: 480),
        clipBehavior: Clip.antiAlias,
        builder: (context) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: LayoutBuilder(
              builder:
                  (context, constraints) => SizedBox(
                    height: math.min(
                      MediaQuery.sizeOf(context).height * 0.7,
                      constraints.maxHeight,
                    ),
                    child: MediaQuery.removeViewInsets(
                      context: context,
                      removeBottom: true,
                      child: Builder(builder: builder),
                    ),
                  ),
            ),
          );
        },
      );

  @override
  State<ParkingChatScreen> createState() => _ParkingChatScreenState();
}

class _ParkingChatScreenState extends State<ParkingChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _messages = <Json>[];
  late final String? _actor;
  _ChatBooking? _booking;
  String? _vehicleId, _error;
  bool _busy = false;

  bool get _sameAccount =>
      mounted && _actor != null && _actor == widget.repository.userId;

  @override
  void initState() {
    super.initState();
    _actor = widget.repository.userId;
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _showLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  Future<void> _send(String message, {Json? retry}) async {
    final text = message.trim();
    if (_busy || !_sameAccount || text.isEmpty || text.length > 1000) return;
    final entry = retry ?? <String, dynamic>{'role': 'user', 'text': text};
    setState(() {
      if (retry == null) {
        _messages.add(entry);
        _input.clear();
      } else {
        entry.remove('error');
      }
      _booking = null;
      _vehicleId = null;
      _error = null;
      _busy = true;
    });
    _showLatest();

    try {
      final history =
          _messages.reversed
              .where(
                (entry) => entry['role'] != 'receipt' && entry['error'] == null,
              )
              .take(11)
              .toList()
              .reversed
              .toList();
      final answer = await widget.send(history);
      if (!_sameAccount) return;
      final reply =
          answer['reply'] as String? ?? await _describeAvailability(answer);
      if (!_sameAccount) return;
      final suggestions =
          answer['suggestions'] is List
              ? (answer['suggestions'] as List)
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList()
              : const <Json>[];
      setState(
        () => _messages.add({
          'role': 'model',
          'text': reply,
          if (suggestions.isNotEmpty) 'suggestions': suggestions,
        }),
      );
    } catch (error) {
      if (!_sameAccount) return;
      setState(() {
        entry['error'] =
            error is ParkFailure
                ? error.message
                : 'Chưa nhận được phản hồi. Vui lòng thử lại.';
      });
    } finally {
      if (_sameAccount) {
        setState(() => _busy = false);
        _showLatest();
      }
    }
  }

  Future<String> _describeAvailability(Json answer) async {
    final lot = answer['lot'] as Map;
    final lotId = lot['id'] as String;
    final name = lot['name'] as String;
    final area = lot['area'] as String;
    final start = DateTime.parse(answer['start'] as String);
    final end = DateTime.parse(answer['end'] as String);
    final kind = answer['kind'] as String?;
    final data = await widget.repository.backend.availability(
      lotId,
      start,
      end,
    );
    if (!_sameAccount) return '';
    final counts = {
      for (final row in data.capacities)
        if (kind == null || row['kind'] == kind)
          row['kind'] as String: row['remaining'] as int,
    };
    const labels = {'car': 'ô tô', 'motorcycle': 'xe máy'};
    if (counts.isEmpty || !counts.keys.every(labels.containsKey)) {
      throw const ParkFailure('Chưa tải được số chỗ trống. Vui lòng thử lại.');
    }
    final location = area.isEmpty ? name : '$name · $area';
    final period =
        '${_vietnamTime(start)} → ${_vietnamTime(end)} (giờ Việt Nam)';
    final slots = counts.entries
        .map((entry) => '${entry.value} chỗ ${labels[entry.key]}')
        .join(', ');
    final when =
        answer['current'] == true
            ? 'Hiện còn $slots.'
            : '$period\nCòn $slots trong khung giờ này.';
    final available = counts.keys.where((key) => counts[key]! > 0).toList();
    if (answer['intent'] == 'booking' && available.isNotEmpty) {
      _booking = (
        lotId: lotId,
        summary: '$location\n$period',
        start: start,
        end: end,
        kinds: available,
      );
      return '$location\n$when\nChọn xe để xem phí và thanh toán.';
    }
    return '$location\n$when';
  }

  Future<void> _book(_ChatBooking booking, String vehicleId) async {
    if (_busy || !_sameAccount) return;
    final repository = widget.repository;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repository.refresh();
      if (!_sameAccount) return;
      if (repository.error != null) {
        throw const ParkFailure(
          'Chưa tải được thông tin đặt chỗ. Vui lòng thử lại.',
        );
      }
      final lot =
          repository.lots.where((lot) => lot.id == booking.lotId).firstOrNull;
      final vehicle =
          repository.vehicles
              .where((vehicle) => vehicle.id == vehicleId)
              .firstOrNull;
      if (lot == null ||
          vehicle == null ||
          !booking.kinds.contains(vehicle.kind)) {
        throw const ParkFailure(
          'Bãi hoặc phương tiện vừa thay đổi. Hãy kiểm tra lại.',
        );
      }
      repository.setReservationPeriod(
        booking.start.toLocal(),
        booking.end.toLocal(),
      );
      repository.selectBookingVehicleKind(vehicle.kind);
      repository.selectVehicle(vehicle.id);
      repository.lot = lot;
      if (repository.startsAt.toUtc() != booking.start ||
          repository.endsAt.toUtc() != booking.end) {
        throw const ParkFailure('Hãy chọn lại giờ vào và giờ ra.');
      }
      await repository.prepareBooking();
      if (!mounted || !_sameAccount) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      setState(() => _busy = false);
      final completed = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        isDismissible: false,
        enableDrag: false,
        clipBehavior: Clip.antiAlias,
        builder:
            (_) => FractionallySizedBox(
              heightFactor: 0.94,
              child: PaymentScreen(
                repository: repository,
                chatSummary: booking.summary,
              ),
            ),
      );
      if (!_sameAccount || completed != true) return;
      setState(() {
        _booking = null;
        _messages.add({
          'role': 'receipt',
          'text': 'Đã đặt chỗ thành công. Bạn có thể xem vé gửi xe ngay.',
          'ticket': repository.selectedBookingId,
        });
      });
    } catch (error) {
      if (_sameAccount) {
        setState(
          () =>
              _error =
                  error is ParkFailure
                      ? error.message
                      : 'Chưa thể mở phần thanh toán. Vui lòng thử lại.',
        );
      }
    } finally {
      if (_sameAccount) {
        setState(() => _busy = false);
        _showLatest();
      }
    }
  }

  Widget _bookingCard(_ChatBooking booking) {
    final vehicles =
        widget.repository.vehicles
            .where((vehicle) => booking.kinds.contains(vehicle.kind))
            .toList();
    final selected =
        vehicles.length == 1
            ? vehicles.single.id
            : vehicles
                .where((vehicle) => vehicle.id == _vehicleId)
                .firstOrNull
                ?.id;
    return Card(
      margin: const EdgeInsets.only(top: 8, bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (vehicles.isEmpty) ...[
              const Text('Thêm phương tiện phù hợp để tiếp tục đặt chỗ.'),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed:
                    _busy
                        ? null
                        : () => Navigator.pushNamed(context, '/vehicles'),
                child: const Text('Thêm phương tiện'),
              ),
            ] else ...[
              DropdownButtonFormField<String>(
                // ignore: deprecated_member_use
                value: selected,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Phương tiện'),
                items: [
                  for (final vehicle in vehicles)
                    DropdownMenuItem(
                      value: vehicle.id,
                      child: Text(
                        '${vehicle.label} · ${vehicle.plate}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged:
                    _busy
                        ? null
                        : (value) => setState(() => _vehicleId = value),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed:
                    _busy || selected == null
                        ? null
                        : () => _book(booking, selected),
                child: const Text('Xem phí và thanh toán'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _bubble(Json message) {
    final theme = Theme.of(context);
    final user = message['role'] == 'user';
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 430),
        margin: EdgeInsets.only(
          left: user ? 32 : 0,
          right: user ? 0 : 32,
          bottom: 10,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color:
              user
                  ? theme.colorScheme.primaryContainer
                  : theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message['text'] as String,
              style: TextStyle(
                color:
                    user
                        ? theme.colorScheme.onPrimaryContainer
                        : theme.colorScheme.onSurface,
              ),
            ),
            if (message['error'] case final String error) ...[
              const SizedBox(height: 6),
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
              if (identical(message, _messages.last))
                TextButton(
                  onPressed:
                      _busy
                          ? null
                          : () =>
                              _send(message['text'] as String, retry: message),
                  child: const Text('Gửi lại'),
                ),
            ],
            if (message['ticket'] case final String ticketId)
              TextButton(
                onPressed: () {
                  if (!_sameAccount) return;
                  widget.repository.selectedBookingId = ticketId;
                  Navigator.pushNamed(context, '/tickets/detail');
                },
                child: const Text('Xem vé'),
              ),
            if (message['suggestions'] case final List suggestions
                when suggestions.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final raw in suggestions.whereType<Map>()) ...[
                _suggestionCard(Map<String, dynamic>.from(raw)),
                const SizedBox(height: 8),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _suggestionCard(Json item) {
    final theme = Theme.of(context);
    final lotId = (item['lot_id'] ?? '').toString();
    final name = (item['name'] ?? '').toString();
    final area = (item['area'] ?? '').toString();
    final reason = (item['reason'] ?? '').toString();
    final hours = (item['hours'] as num?)?.toInt() ?? 2;
    final fee = (item['estimated_fee'] as num?)?.toInt() ?? 0;
    final kind = (item['kind'] ?? 'car').toString();
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
              Text(
                money(fee),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '$area · Ước tính $hours giờ (${kind == 'motorcycle' ? 'Xe máy' : 'Ô tô'})',
            style: TextStyle(
              fontSize: 12,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (reason.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              reason,
              style: TextStyle(
                fontSize: 12,
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(
              onPressed: () {
                if (!_sameAccount || lotId.isEmpty) return;
                final matchedLot =
                    widget.repository.lots
                        .where((l) => l.id == lotId)
                        .firstOrNull;
                if (matchedLot != null) {
                  widget.repository.update(
                    () => widget.repository.lot = matchedLot,
                  );
                }
                Navigator.pop(context);
                Navigator.pushNamed(context, '/parking/detail');
              },
              child: const Text('Xem & đặt bãi này'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final booking = _booking;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Trợ lý SmartPark'),
            Text(
              'AI tìm bãi & ước tính phí trực tiếp trên máy',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w400),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Đóng chat',
            onPressed: () => Navigator.maybePop(context),
            icon: const Icon(Icons.close),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    controller: _scroll,
                    reverse: true,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    children: [
                      if (_busy)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: LinearProgressIndicator(
                            semanticsLabel: 'Đang xử lý',
                          ),
                        ),
                      if (_error case final String error)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              error,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        ),
                      if (booking != null) _bookingCard(booking),
                      for (final message in _messages.reversed)
                        _bubble(message),
                      if (_messages.isEmpty)
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final suggestion in [
                              'Tìm bãi ô tô rẻ nhất 2 tiếng',
                              'Bãi xe máy còn chỗ gửi 3 giờ',
                              'Ước tính tiền gửi xe cả ngày',
                            ])
                              ActionChip(
                                label: Text(suggestion),
                                onPressed:
                                    _busy ? null : () => _send(suggestion),
                              ),
                          ],
                        ),
                      _bubble(const {
                        'text':
                            'Xin chào! Mình là Trợ lý AI chạy trực tiếp trên máy (không cần API key). Hãy cho mình biết loại xe, thời gian gửi hoặc khu vực để gợi ý bãi tốt nhất và ước tính tiền ngay.',
                      }),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 12, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _input,
                          builder:
                              (context, value, _) => TextField(
                                controller: _input,
                                enabled: !_busy,
                                maxLength: 1000,
                                textInputAction: TextInputAction.send,
                                onSubmitted: _send,
                                decoration: InputDecoration(
                                  labelText: 'Nhập tin nhắn',
                                  counterText: '',
                                  border: const OutlineInputBorder(),
                                  suffixIcon:
                                      value.text.isEmpty
                                          ? null
                                          : IconButton(
                                            tooltip: 'Xóa tin nhắn',
                                            icon: const Icon(
                                              Icons.close_rounded,
                                              size: 18,
                                            ),
                                            onPressed: _input.clear,
                                          ),
                                ),
                              ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        tooltip: 'Gửi tin nhắn',
                        onPressed: _busy ? null : () => _send(_input.text),
                        icon: const Icon(Icons.send_rounded),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
