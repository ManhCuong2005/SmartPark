import 'dart:async';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../../core/format/vi_date_format.dart';
import '../../../domain/parking_rules.dart';
import '../../../domain/plate_scanning.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../../shared/widgets/parking_banner.dart';
import '../../park_controller.dart';

class GateReview extends StatefulWidget {
  const GateReview({
    super.key,
    required this.repository,
    required this.lot,
    this.photo,
    this.autoPreview = false,
  });
  final ParkController repository;
  final ParkingLot lot;
  final PlatePhoto? photo;
  final bool autoPreview;
  List<String> get choices => photo?.choices ?? const [];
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
    widget.repository.addListener(checkActor);
    if (widget.autoPreview && isValidPlate(normalizePlate(plate.text))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && authorized) unawaited(request());
      });
    }
  }

  void checkActor() {
    if (mounted && !authorized) {
      Navigator.of(context).removeRoute(ModalRoute.of(context)!);
    }
  }

  @override
  void dispose() {
    widget.repository.removeListener(checkActor);
    final photo = widget.photo;
    if (photo != null) unawaited(MemoryImage(photo.bytes).evict());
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
    if (RegExp(r'[^a-zA-Z0-9. -]').hasMatch(plate.text) ||
        !isValidPlate(normalized)) {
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
    return formatViIsoDateTime(raw);
  }

  /// Kiểm tra biển số hiện tại có khớp với ảnh quét OCR và vé trên hệ thống không.
  Widget? _plateMatchBanner(BuildContext context, Json? data) {
    final normalized = normalizePlate(plate.text);
    if (normalized.isEmpty) return null;
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scannedChoices = widget.choices.map(normalizePlate).toSet();
    final editedDiffersFromScan =
        scannedChoices.isNotEmpty &&
        isValidPlate(normalized) &&
        !scannedChoices.contains(normalized);

    if (data != null) {
      final isEntry = data['direction'] == 'entry';
      final isCash = data['method'] == 'cash';
      final isMatchedTicket = !isCash;
      final bg =
          isMatchedTicket
              ? (dark ? const Color(0xFF14352B) : ParkColors.paleGreen)
              : (dark ? const Color(0xFF2E2616) : const Color(0xFFFFF6E7));
      final fg =
          isMatchedTicket
              ? (dark ? const Color(0xFF5EEAD4) : ParkColors.green)
              : (dark ? const Color(0xFFFCD34D) : const Color(0xFF9A5B00));
      final message =
          isMatchedTicket
              ? (isEntry
                  ? 'Khớp biển số $normalized với vé đặt trước hợp lệ'
                  : 'Khớp biển số $normalized với lượt đang gửi trong bãi')
              : (isEntry
                  ? 'Biển số $normalized chưa có vé đặt trước · Ghi nhận xe vãng lai'
                  : 'Khớp biển số $normalized với lượt xe vãng lai đang gửi');
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                isMatchedTicket
                    ? Icons.verified_rounded
                    : Icons.info_outline_rounded,
                color: fg,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (editedDiffersFromScan) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: colors.errorContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: colors.onErrorContainer,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Biển số đã sửa ($normalized) khác ảnh quét (${scannedChoices.first}). Hãy đối chiếu kỹ trước khi check-in.',
                  style: TextStyle(
                    color: colors.onErrorContainer,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (isValidPlate(normalized)) {
      final matchedBooking =
          widget.repository.snapshot
              .rows('bookings')
              .where(
                (b) =>
                    b['lot_id'] == widget.lot.id &&
                    normalizePlate((b['plate'] ?? '').toString()) ==
                        normalized &&
                    (b['status'] == 'confirmed' || b['status'] == 'parked'),
              )
              .firstOrNull;
      if (matchedBooking != null) {
        final isParked = matchedBooking['status'] == 'parked';
        final bg = dark ? const Color(0xFF14352B) : ParkColors.paleGreen;
        final fg = dark ? const Color(0xFF5EEAD4) : ParkColors.green;
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.verified_rounded, color: fg, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isParked
                        ? 'Khớp biển số $normalized — Xe đang gửi trong bãi'
                        : 'Khớp biển số $normalized với vé đặt trước tại bãi này',
                    style: TextStyle(
                      color: fg,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }
    return null;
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
            ? (widget.photo == null ? 'Kiểm tra biển số' : 'Xác nhận biển số')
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
                if (widget.photo case final photo?
                    when photo.bytes.isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: ColoredBox(
                      color: ParkColors.navy,
                      child: SizedBox(
                        height: data == null && !selectKind ? 198 : 136,
                        width: double.infinity,
                        child: InteractiveViewer(
                          maxScale: 6,
                          child: Transform.flip(
                            flipX: photo.mirrored,
                            child: Image.memory(
                              photo.bytes,
                              fit: BoxFit.contain,
                              semanticLabel: 'Ảnh biển số vừa chụp',
                              errorBuilder:
                                  (_, __, ___) => const Center(
                                    child: Text(
                                      'Không mở được ảnh. Hãy chụp lại.',
                                      style: TextStyle(color: Colors.white),
                                    ),
                                  ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (data == null && !selectKind) ...[
                    Txt(
                      widget.choices.isEmpty
                          ? 'Chưa đọc rõ biển số. Nhập tay hoặc chụp lại.'
                          : widget.choices.length > 1
                          ? 'Có nhiều kết quả. Chọn biển đúng trong ảnh.'
                          : 'Phóng to ảnh để đối chiếu. Sửa biển số nếu cần.',
                      color:
                          widget.choices.length == 1
                              ? ParkColors.muted
                              : colors.error,
                      size: 14,
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
                if (widget.choices.length > 1 && data == null && !selectKind)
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
                TextField(
                  controller: plate,
                  enabled: !locked,
                  autofocus: widget.photo == null,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    labelText: 'Biển số xe',
                    hintText: '43A12345',
                    suffixIcon:
                        !locked && plate.text.isNotEmpty
                            ? IconButton(
                              tooltip: 'Xóa biển số',
                              icon: const Icon(Icons.close_rounded, size: 20),
                              onPressed:
                                  () => setState(() {
                                    plate.clear();
                                    clear();
                                  }),
                            )
                            : const Icon(Icons.edit_outlined),
                  ),
                  style: const TextStyle(
                    fontSize: 22,
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w700,
                  ),
                  onChanged: (_) => setState(clear),
                  onSubmitted: (_) {
                    if (widget.photo == null && !locked && quote == null) {
                      request();
                    }
                  },
                ),
                if (_plateMatchBanner(context, data) case final banner?) banner,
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
                  child: Text(widget.photo != null ? 'Chụp lại' : 'Hủy'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
