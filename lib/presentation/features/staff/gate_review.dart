import 'dart:async';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../../domain/parking_rules.dart';
import '../../../domain/plate_scanning.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../../shared/widgets/parking_banner.dart';
import '../../park_controller.dart';

import 'plate_preview.dart';

class GateReview extends StatefulWidget {
  const GateReview({
    super.key,
    required this.repository,
    required this.lot,
    required this.choices,
    required this.fromCamera,
    required this.consistent,
    this.shot,
  });
  final ParkController repository;
  final ParkingLot lot;
  final bool fromCamera, consistent;
  final List<String> choices;
  final PlateCapture? shot;
  @override
  State<GateReview> createState() => _GateReviewState();
}

class _GateReviewState extends State<GateReview> {
  late final String? actor;
  late final plate = TextEditingController(
    text: widget.choices.length == 1 ? widget.choices.single : '',
  );
  String? error, kind, operation;
  Json? quote, receipt;
  bool busy = false, selectKind = false;
  bool get locked => busy || operation != null || receipt != null;
  bool get authorized =>
      actor != null &&
      actor == widget.repository.userId &&
      widget.repository.staffLots.any((l) => l.id == widget.lot.id);

  @override
  void initState() {
    super.initState();
    actor = widget.repository.userId;
    if (widget.consistent) unawaited(request());
    widget.repository.addListener(checkActor);
  }

  void checkActor() {
    if (mounted && !authorized) {
      Navigator.of(context).removeRoute(ModalRoute.of(context)!);
    }
  }

  @override
  void dispose() {
    widget.repository.removeListener(checkActor);
    plate.dispose();
    super.dispose();
  }

  void clear() {
    quote = null;
    kind = null;
    selectKind = false;
    error = null;
  }

  Future<void> request({bool commit = false}) async {
    if (busy || !authorized || receipt != null) return;
    final normalized = normalizePlate(plate.text);
    if (!isValidPlate(normalized)) {
      setState(
        () => error = 'Biển số chưa hợp lệ. Ví dụ 43A12345 hoặc 43B112345.',
      );
      return;
    }
    if (commit && quote == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (commit) operation ??= const Uuid().v4();
    setState(() {
      busy = true;
      error = null;
      plate.text = normalized;
    });
    Future<Json> send(String direction) async {
      final response = await widget.repository.backend.execute(
        operation ?? const Uuid().v4(),
        commit ? 'gate.commit' : 'gate.preview',
        {
          'lot_id': widget.lot.id,
          'plate': normalized,
          'direction': direction,
          if (kind != null) 'vehicle_kind': kind,
          if (commit) 'quote': quote,
          if (commit && direction == 'exit' && quote!['method'] == 'cash')
            'cash_received': true,
        },
      );
      if (response['plate'] != normalized ||
          response['lot_id'] != widget.lot.id ||
          response['direction'] != direction ||
          !['wallet', 'cash', 'prepaid'].contains(response['method']) ||
          response['fee'] is! int ||
          response['rate'] is! int ||
          (commit && response['recorded_at'] == null)) {
        throw const ParkFailure(
          'Dữ liệu trả về không khớp. Hãy kiểm tra lại.',
          retryable: true,
        );
      }
      return response;
    }

    Future<Json> preview() async {
      // Only a new guest entry prompts for the vehicle type.
      if (kind != null) return send('entry');
      try {
        return await send('exit');
      } on ParkFailure catch (e) {
        if (e.code != 'ENTRY_REQUIRED' || !mounted || !authorized) rethrow;
        return send('entry');
      }
    }

    try {
      final response =
          commit ? await send(quote!['direction'] as String) : await preview();
      if (!mounted || !authorized) return;
      if (commit) {
        receipt = response;
        operation = null;
      } else {
        quote = response;
        selectKind = false;
      }
    } catch (e) {
      if (!mounted) return;
      if (e is ParkFailure && !e.retryable) {
        operation = null;
        if (e.code == 'GATE_KIND_REQUIRED') {
          selectKind = true;
        } else {
          error = e.message;
          quote = null;
        }
      } else {
        error =
            commit
                ? 'Chưa nhận được xác nhận. Thử lại cùng lượt này, không thu tiền lần nữa.'
                : 'Không thể tra cứu. Hãy kiểm tra kết nối và thử lại.';
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String time(dynamic raw) {
    final t = DateTime.parse(raw as String).toLocal();
    return '${clock(TimeOfDay.fromDateTime(t))} · ${displayDate(t)}';
  }

  @override
  Widget build(BuildContext context) {
    final data = receipt ?? quote;
    final entering = data?['direction'] == 'entry' || selectKind;
    final done = receipt != null;
    final cash = data?['method'] == 'cash';
    final prepaid = data?['method'] == 'prepaid';
    final fee = data?['fee'] as int? ?? 0;
    final title =
        done
            ? (entering ? 'Đã ghi nhận xe vào' : 'Đã ghi nhận xe ra')
            : entering
            ? 'Kiểm tra xe vào'
            : data == null
            ? 'Đối chiếu biển số'
            : 'Kiểm tra xe ra';
    final colors = Theme.of(context).colorScheme;
    final label =
        busy
            ? 'Đang xử lý…'
            : done
            ? 'Quét xe tiếp theo'
            : operation != null
            ? 'Thử lại cùng lượt'
            : data == null
            ? 'Kiểm tra biển số'
            : entering
            ? 'Xác nhận xe vào'
            : cash
            ? 'Đã thu ${money(fee)} · Cho xe ra'
            : fee > 0
            ? 'Trừ ví ${money(fee)} · Cho xe ra'
            : 'Xác nhận xe ra';
    return PopScope(
      canPop: !busy && operation == null,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.viewInsetsOf(context).bottom + 16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    done
                        ? Icons.check_circle_rounded
                        : Icons.document_scanner_outlined,
                    color: done ? ParkColors.teal : colors.primary,
                    size: 26,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Txt(title, weight: FontWeight.w700, size: 19),
                  ),
                  if (!done)
                    IconButton(
                      tooltip: 'Đóng',
                      onPressed: locked ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Txt(widget.lot.name, color: ParkColors.muted),
              const SizedBox(height: 16),
              if (!done) ...[
                if (widget.fromCamera &&
                    !widget.consistent &&
                    data == null &&
                    !selectKind)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Txt(
                      widget.choices.isEmpty
                          ? 'Chưa đọc rõ biển số. Nhập tay hoặc chụp lại.'
                          : widget.choices.length > 1
                          ? 'Có nhiều kết quả. Chọn biển đúng để kiểm tra.'
                          : 'Ảnh chưa đủ rõ. Hãy đối chiếu biển số.',
                      color: colors.error,
                      weight: FontWeight.w600,
                    ),
                  ),
                if (widget.choices.length > 1)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final value in widget.choices)
                        ActionChip(
                          label: Text(value),
                          onPressed:
                              locked
                                  ? null
                                  : () => setState(() {
                                    clear();
                                    plate.text = value;
                                  }),
                        ),
                    ],
                  ),
                if (widget.shot != null) ...[
                  Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: PlatePreview(shot: widget.shot!),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: plate,
                  enabled: !locked,
                  autofocus: !widget.fromCamera,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'Biển số xe',
                    hintText: '43A12345',
                    suffixIcon: Icon(Icons.edit_outlined),
                  ),
                  style: const TextStyle(
                    fontSize: 22,
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w700,
                  ),
                  onChanged: (_) => setState(clear),
                  onSubmitted: (_) {
                    if (!locked && quote == null) request();
                  },
                ),
              ] else
                Txt(
                  data!['plate'] as String,
                  size: 26,
                  weight: FontWeight.w700,
                  color: ParkColors.blue,
                ),
              if (selectKind) ...[
                const SizedBox(height: 18),
                const Txt(
                  'Xe vãng lai · Chọn loại xe',
                  weight: FontWeight.w700,
                  size: 16,
                ),
                const SizedBox(height: 12),
                for (final car in [true, false])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: ParkCard(
                      padding: const EdgeInsets.all(12),
                      onTap:
                          busy
                              ? null
                              : () {
                                kind = car ? 'car' : 'motorcycle';
                                request();
                              },
                      child: Row(
                        children: [
                          VehicleIcon(car ? 'car' : 'motorcycle'),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Txt(
                                  car ? 'Ô tô' : 'Xe máy',
                                  weight: FontWeight.w700,
                                  size: 16,
                                ),
                                Txt(
                                  '${money(car ? widget.lot.hourlyRate : widget.lot.motorcycleRate)}/giờ',
                                  color: ParkColors.muted,
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded),
                        ],
                      ),
                    ),
                  ),
              ],
              if (data != null) ...[
                const SizedBox(height: 16),
                ParkCard(
                  color: colors.primary.withValues(alpha: .06),
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Txt(
                        '${cash ? 'Xe vãng lai' : 'Vé đặt trước'} · ${data['vehicle_kind'] == 'car' ? 'Ô tô' : 'Xe máy'}',
                        weight: FontWeight.w700,
                        size: 17,
                      ),
                      const SizedBox(height: 6),
                      Txt(
                        cash
                            ? 'Tiền mặt tại cổng'
                            : prepaid
                            ? 'Đã trả trước · Chỉ trừ ví phần phát sinh'
                            : 'Trả sau bằng số dư gửi xe',
                        size: 13,
                        color: ParkColors.muted,
                      ),
                      if (data['checked_in_at'] != null)
                        DetailRow(
                          'Giờ vào',
                          time(data['checked_in_at']),
                          last: true,
                        ),
                      if (entering && data['ends_at'] != null)
                        DetailRow(
                          'Dự kiến ra',
                          time(data['ends_at']),
                          last: true,
                        ),
                      if (done)
                        DetailRow(
                          entering ? 'Giờ vào' : 'Giờ ra',
                          time(data['recorded_at']),
                          last: true,
                        ),
                      const Divider(height: 20),
                      Txt(
                        entering
                            ? 'Đơn giá'
                            : cash
                            ? (done ? 'Đã thu tiền mặt' : 'Cần thu tiền mặt')
                            : done
                            ? 'Đã trừ ví'
                            : 'Cần trừ ví',
                        size: 13,
                        color: ParkColors.muted,
                      ),
                      Txt(
                        entering
                            ? '${money(data['rate'] as int)}/giờ'
                            : money(fee),
                        size: 23,
                        weight: FontWeight.w700,
                        color: done ? ParkColors.green : ParkColors.blue,
                      ),
                    ],
                  ),
                ),
                if (cash && entering && !locked)
                  TextButton(
                    onPressed:
                        () => setState(() {
                          quote = null;
                          selectKind = true;
                          kind = null;
                        }),
                    child: const Text('Đổi loại xe'),
                  ),
              ],
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Semantics(
                    liveRegion: true,
                    child: Txt(
                      error!,
                      color: colors.error,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              const SizedBox(height: 18),
              if (!selectKind)
                ParkButton(
                  label,
                  onPressed:
                      busy
                          ? null
                          : done
                          ? () => Navigator.pop(context, true)
                          : () => request(commit: quote != null),
                ),
              if (!done && !locked)
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(widget.fromCamera ? 'Chụp lại' : 'Hủy'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
