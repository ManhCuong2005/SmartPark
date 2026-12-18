import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../app/providers.dart';
import '../../../core/format/vi_date_format.dart';
import '../../../domain/parking_rules.dart';
import '../../../domain/vietqr_service.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../park_controller.dart';
import '../../../shared/widgets/parking_banner.dart';
import 'booking_widgets.dart';

typedef _BookingTerms =
    ({
      String lot,
      String vehicle,
      String plate,
      DateTime start,
      DateTime end,
      int amount,
    });

class PaymentScreen extends ConsumerStatefulWidget {
  const PaymentScreen({
    super.key,
    required this.repository,
    this.booking,
    this.newEnd,
    this.chatSummary,
  }) : assert((booking == null) == (newEnd == null));
  final ParkController repository;
  final Json? booking;
  final DateTime? newEnd;
  final String? chatSummary;

  @override
  ConsumerState<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends ConsumerState<PaymentScreen> {
  String _method = 'qr';
  int? _balance, _orderCode;
  Uri? _checkoutUrl;
  String? _message;
  bool _busy = false, _finished = false, _fundedFailure = false;
  late final String? _actor;
  late final AppLifecycleListener _lifecycle;
  bool get _inChat => widget.chatSummary != null;
  bool get _extension => widget.booking != null;
  late final _BookingTerms _confirmedTerms;
  _BookingTerms get _terms => (
    lot: widget.repository.lot.id,
    vehicle: widget.repository.vehicle.id,
    plate: widget.repository.vehicle.plate,
    start: widget.repository.startsAt,
    end: widget.repository.endsAt,
    amount: widget.repository.total,
  );
  int get _amount =>
      _extension
          ? extensionFee(widget.booking!, widget.newEnd!)
          : _inChat
          ? _confirmedTerms.amount
          : widget.repository.total;
  bool get _sameAccount => widget.repository.userId == _actor && _actor != null;

  @override
  void initState() {
    super.initState();
    _actor = widget.repository.userId;
    if (_inChat) _confirmedTerms = _terms;
    if (VietQrHelper.validateAmount(_amount) != null) {
      _method = 'wallet';
    }
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_orderCode != null && !_finished) _run(_check);
      },
    );
    _loadBalance();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _loadBalance() async {
    try {
      final balance = await ref.read(payosTopupRepositoryProvider).balance();
      if (mounted && _sameAccount) setState(() => _balance = balance);
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'Chưa tải được số dư. Bạn có thể thử lại.');
      }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || _finished) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (!_sameAccount) {
        throw const ParkFailure('Tài khoản đã thay đổi. Vui lòng mở lại vé.');
      }
      await action();
    } catch (error) {
      if (error is ParkFailure && error.code == 'PRICE_CHANGED') {
        widget.repository.clearPayment(extension: _extension);
        await widget.repository.refresh();
      }
      if (mounted) {
        setState(
          () =>
              _message =
                  error is ParkFailure
                      ? error.message
                      : 'Chưa xác minh được thanh toán. Nếu đã chuyển tiền, hãy kiểm tra giao dịch; đừng chuyển lại.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openQr() async {
    final url = _checkoutUrl!;
    if (url.origin != 'https://pay.payos.vn' ||
        !await launchUrl(url, mode: LaunchMode.externalApplication)) {
      throw const ParkFailure(
        'Chưa mở được QR. Hãy bấm Mở lại QR để tiếp tục giao dịch hiện tại.',
      );
    }
  }

  Future<void> _pay() async {
    if (_method == 'qr') {
      final qrError = VietQrHelper.validateAmount(_amount);
      if (qrError != null) {
        throw ParkFailure(qrError, code: 'QR_AMOUNT_UNSUPPORTED');
      }
    }
    if (_inChat && _confirmedTerms != _terms) {
      throw const ParkFailure(
        'Thông tin hoặc phí đã thay đổi. Hãy quay lại chat và kiểm tra lại.',
        code: 'PRICE_CHANGED',
      );
    }
    if (_method == 'later') {
      if (_extension) {
        await widget.repository.extendBooking(widget.booking!, widget.newEnd!);
      } else {
        await widget.repository.reservePayLater();
      }
      if (mounted) _finish();
      return;
    }
    if (_method == 'wallet') {
      await widget.repository.payBooking(
        booking: widget.booking,
        newEnd: widget.newEnd,
      );
      if (mounted) _finish();
      return;
    }
    final request = await widget.repository.paymentRequest(
      booking: widget.booking,
      newEnd: widget.newEnd,
    );
    final order = await ref
        .read(payosTopupRepositoryProvider)
        .createBookingPayment(request);
    if (!mounted || !_sameAccount) return;
    setState(() {
      _orderCode = (order['orderCode'] as num).toInt();
      _checkoutUrl = Uri.parse(order['checkoutUrl'] as String);
    });
    await _openQr();
  }

  Future<void> _check() async {
    final result = await ref
        .read(payosTopupRepositoryProvider)
        .checkBookingPayment(_orderCode!);
    if (!mounted || !_sameAccount) return;
    if (result['status'] == 'PAID' && result['booking'] is Map) {
      await widget.repository.acceptPaidBooking(
        Map<String, dynamic>.from(result['booking'] as Map),
        _actor!,
        extension: _extension,
      );
      if (mounted) _finish();
      return;
    }
    if (result['status'] == 'PAID' && result['bookingError'] != null) {
      widget.repository.clearPayment(extension: _extension);
      setState(() {
        _fundedFailure = true;
        _message =
            'Tiền đã được giữ trong số dư gửi xe. ${backendMessage(result['bookingError'] as String)} '
            'Hãy chọn lại thông tin và thanh toán bằng số dư; không cần chuyển tiền lần nữa.';
      });
      await _loadBalance();
    } else if (['CANCELLED', 'EXPIRED'].contains(result['status'])) {
      widget.repository.clearPayment(extension: _extension);
      setState(() {
        _orderCode = null;
        _checkoutUrl = null;
        _message =
            'QR đã hủy hoặc hết hạn. Bạn có thể chọn phương thức và thử lại.';
      });
    } else {
      setState(
        () =>
            _message =
                result['status'] == 'PAID'
                    ? 'Đã nhận tiền, đang chờ máy chủ xác nhận vé. Hãy kiểm tra lại sau.'
                    : 'Chưa nhận được xác nhận chuyển khoản. Hãy kiểm tra lại sau khi thanh toán.',
      );
    }
  }

  void _finish() {
    _finished = true;
    if (_extension || _inChat) {
      Navigator.pop(context, true);
    } else {
      Navigator.pushNamedAndRemoveUntil(
        context,
        '/tickets/detail',
        (route) => false,
      );
    }
  }

  void _changeBooking() {
    if (_extension || _inChat) {
      Navigator.pop(context);
    } else {
      Navigator.popUntil(
        context,
        (route) => route.settings.name == '/booking/time' || route.isFirst,
      );
    }
  }

  Widget _option(String method, IconData icon, String title, String subtitle) {
    final selected = _method == method;
    final colors = Theme.of(context).colorScheme;
    final color = switch (method) {
      'wallet' =>
        Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF62DBB6)
            : ParkColors.green,
      'later' => colors.tertiary,
      _ => colors.primary,
    };
    return BookingOption(
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: color.withValues(alpha: .11),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Icon(icon, color: color, size: 25),
      ),
      title: title,
      subtitle: subtitle,
      selected: selected,
      onTap: _busy ? null : () => setState(() => _method = method),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = _orderCode != null;
    final qrError = VietQrHelper.validateAmount(_amount);
    final qrDisabled = qrError != null;
    final effectiveMethod =
        qrDisabled && _method == 'qr' ? 'wallet' : _method;
    final insufficient =
        (effectiveMethod == 'wallet' || effectiveMethod == 'later') &&
        (_balance == null ||
            (effectiveMethod == 'later'
                ? _balance! <= 100000
                : _balance! < _amount));
    final blockPay = !pending && (insufficient || (effectiveMethod == 'qr' && qrDisabled));
    return PopScope(
      canPop: !_busy,
      child: ParkPage(
        bottom: BottomAction(
          child: ParkButton(
            _busy
                ? 'Đang xử lý…'
                : _fundedFailure
                ? 'Chọn lại thông tin'
                : pending
                ? 'Kiểm tra thanh toán'
                : _method == 'later'
                ? (_extension
                    ? 'Xác nhận gia hạn · Trả khi xe ra'
                    : 'Xác nhận đặt chỗ · Trả khi xe ra')
                : 'Thanh toán ${money(_amount)}',
            onPressed:
                _busy || blockPay
                    ? null
                    : () {
                      if (_fundedFailure) {
                        _changeBooking();
                      } else {
                        _run(pending ? _check : _pay);
                      }
                    },
          ),
        ),
        child: Column(
          children: [
            PageHeading(_extension ? 'Thanh toán gia hạn' : 'Thanh toán vé'),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ParkingBanner(
                    label:
                        _extension
                            ? 'Phần chưa thanh toán đến giờ ra mới'
                            : _method == 'later'
                            ? 'Phí dự kiến'
                            : 'Tổng thanh toán',
                    title: money(_amount),
                    icon: Icons.receipt_long_outlined,
                    tag:
                        _extension
                            ? widget.booking!['plate'] as String
                            : _inChat
                            ? _confirmedTerms.plate
                            : widget.repository.vehicle.plate,
                  ),
                  if (_inChat || _extension) ...[
                    const SizedBox(height: 12),
                    BookingNote(
                      _inChat
                          ? widget.chatSummary!
                          : 'Giờ ra mới: ${formatViDateTime(widget.newEnd!)}',
                    ),
                  ],
                  const SizedBox(height: 18),
                  if (!pending) ...[
                    const Txt(
                      'Phương thức thanh toán',
                      size: 17,
                      weight: FontWeight.w700,
                    ),
                    const SizedBox(height: 12),
                    Opacity(
                      opacity: qrDisabled ? 0.55 : 1,
                      child: IgnorePointer(
                        ignoring: qrDisabled,
                        child: _option(
                          'qr',
                          Icons.qr_code_rounded,
                          'Chuyển khoản QR',
                          qrDisabled
                              ? qrError
                              : 'Thanh toán an toàn qua payOS',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _option(
                      'wallet',
                      Icons.account_balance_wallet_outlined,
                      'Số dư gửi xe',
                      _balance == null
                          ? 'Chưa tải được số dư'
                          : 'Khả dụng: ${money(_balance!)}',
                    ),
                    const SizedBox(height: 12),
                    _option(
                      'later',
                      Icons.schedule,
                      'Thanh toán sau khi xe ra',
                      'Cần số dư lớn hơn 100.000đ. Hiện có: ${_balance == null ? 'đang tải' : money(_balance!)}. Chưa trừ tiền ngay.',
                    ),
                    if (_method == 'wallet' || _method == 'later')
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed:
                              _busy
                                  ? null
                                  : () async {
                                    await Navigator.pushNamed(
                                      context,
                                      '/wallet',
                                    );
                                    if (mounted) await _loadBalance();
                                  },
                          child: Text(
                            insufficient
                                ? 'Nạp thêm vào số dư'
                                : 'Quản lý số dư',
                          ),
                        ),
                      ),
                  ] else ...[
                    if (!_fundedFailure)
                      ParkCard(
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.qr_code_rounded,
                            size: 36,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          title: const Text('Đang chờ xác nhận thanh toán'),
                          subtitle: const Text(
                            'Sau khi chuyển khoản, quay lại đây để xem kết quả.',
                          ),
                        ),
                      ),
                    if (!_fundedFailure)
                      TextButton.icon(
                        onPressed: _busy ? null : () => _run(_openQr),
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Mở lại QR'),
                      ),
                  ],
                  if (_message != null) ...[
                    const SizedBox(height: 16),
                    Semantics(
                      liveRegion: true,
                      child: BookingNote(_message!, warning: true),
                    ),
                    if (!pending && !_extension)
                      TextButton(
                        onPressed: _busy ? null : _changeBooking,
                        child: const Text('Đổi thời gian'),
                      ),
                  ],
                  const SizedBox(height: 20),
                  BookingNote(
                    _method == 'later'
                        ? 'Máy chủ kiểm tra số dư lớn hơn 100.000đ trước khi xác nhận. Phần chưa thanh toán được trừ khi xe ra; hãy giữ đủ số dư, kể cả khi quá giờ.'
                        : _extension
                        ? 'Thanh toán toàn bộ phần còn thiếu đến giờ ra mới. Phần đã trả không bị thu lại; thời gian được cập nhật sau khi thanh toán thành công.'
                        : 'Thanh toán trước cho thời gian đã đặt. Phần gia hạn hoặc quá giờ chưa thanh toán sẽ được trừ từ số dư khi xe ra.',
                  ),
                  const SizedBox(height: 12),
                  const Txt(
                    'Nếu lịch thay đổi hoặc hết chỗ trong lúc chuyển khoản, tiền sẽ được giữ trong số dư gửi xe để bạn đặt lại.',
                    size: 13,
                    color: ParkColors.muted,
                    height: 1.45,
                  ),
                  if (_balance == null)
                    TextButton(
                      onPressed: _busy ? null : _loadBalance,
                      child: const Text('Tải lại số dư'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
