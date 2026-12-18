export 'booking_history_screen.dart';
import 'package:flutter/material.dart';
<<<<<<< HEAD
=======
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../../domain/vietqr_service.dart';
>>>>>>> origin/main
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';
import 'booking_extension_sheet.dart';
import 'ticket_pass.dart';
import '../../../domain/parking_rules.dart';

class TicketScreen extends StatelessWidget {
  const TicketScreen({super.key, required this.repository});
  final ParkController repository;

  Widget _amount(String label, String value) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 4,
        children: [
          Txt(label, size: 14),
          Txt(value, size: 17, weight: FontWeight.w700),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final b = repository.ticket;
    if (b == null) {
      return ParkPage(
        bottom: const ParkBottomNav(active: 2),
        child: Column(
          children: [
            const PageHeading('Vé điện tử'),
            TextButton(
              onPressed:
                  () => Navigator.pushReplacementNamed(context, '/tickets'),
              child: const Text('Xem tất cả vé của tôi'),
            ),
          ],
        ),
      );
    }
    final lot = repository.lots.where((l) => l.id == b['lot_id']).firstOrNull;
    final status = b['status'] as String;
    final active = status == 'confirmed' || status == 'parked';
    final prepaid = b['prepaid'] == true;
    final paid = prepaid || status == 'completed';
    final colors = Theme.of(context).colorScheme;
    DateTime? time(String key) =>
        DateTime.tryParse(b[key] as String? ?? '')?.toLocal();
    return ParkPage(
      bottom: const ParkBottomNav(active: 2),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Quay lại',
                onPressed: () {
                  final nav = Navigator.of(context);
                  if (nav.canPop()) {
                    nav.pop();
                  } else {
                    nav.pushReplacementNamed('/tickets');
                  }
                },
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Txt(
                    'Vé điện tử SmartPark',
                    size: 20,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 2, 18, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
<<<<<<< HEAD
                TicketPass(
                  lotName: lot?.name ?? 'Bãi đỗ',
                  plate: b['plate'] as String,
                  status: status,
                  startsAt: time('starts_at')!,
                  endsAt: time('ends_at')!,
                  checkedInAt: time('checked_in_at'),
                  checkedOutAt: time('checked_out_at'),
                  footer:
                      lot == null || lot.area.isEmpty
                          ? null
                          : Row(
                            children: [
                              Icon(
                                Icons.place_outlined,
                                size: 19,
                                color: colors.primary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Txt(
                                  lot.area,
                                  size: 13,
                                  color: ParkColors.muted,
                                ),
                              ),
                            ],
=======
                if (b['status'] == 'confirmed') ...[
                  Builder(
                    builder: (context) {
                      final startsAt = DateTime.parse(b['starts_at'] as String);
                      final deadline = startsAt.add(const Duration(hours: 1));
                      final now = DateTime.now();
                      final diff = deadline.difference(now);
                      final isImminent = diff.inMinutes <= 15 && !diff.isNegative;
                      final isOverdue = diff.isNegative;

                      return Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: isOverdue
                              ? Colors.red.shade50
                              : (isImminent ? Colors.orange.shade50 : ParkColors.paleBlue),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isOverdue
                                ? Colors.red.shade300
                                : (isImminent ? Colors.orange.shade300 : ParkColors.blue.withAlpha(80)),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.timer_outlined,
                              size: 20,
                              color: isOverdue
                                  ? Colors.red.shade700
                                  : (isImminent ? Colors.orange.shade800 : ParkColors.blue),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                isOverdue
                                    ? 'Vé đã quá hạn check-in 1 tiếng và có thể bị hủy tự động.'
                                    : (isImminent
                                        ? 'Sắp hết hạn giữ chỗ! Còn ${diff.inMinutes} phút để check-in.'
                                        : 'Vui lòng check-in trước ${deadline.toLocal().hour}:${deadline.toLocal().minute.toString().padLeft(2, '0')} (tối đa 1h sau giờ hẹn).'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: isOverdue
                                      ? Colors.red.shade800
                                      : (isImminent ? Colors.orange.shade900 : ParkColors.navy),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
                ParkCard(
                  child: Column(
                    children: [
                      Txt(lot?.name ?? '', size: 19, weight: FontWeight.w700),
                      Text('${slot?['code'] ?? ''} · ${b['plate']}'),
                      const SizedBox(height: 20),
                      if (active)
                        Semantics(
                          label: 'Mã QR vé điện tử',
                          child: QrImageView(
                            data:
                                TicketIdentity(
                                  b['id'] as String,
                                  b['qr_token'] as String,
                                ).encoded,
                            size: 210,
                            backgroundColor: Colors.white,
>>>>>>> origin/main
                          ),
                ),
                if (active)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 16, 4, 2),
                    child: Row(
                      children: [
                        Icon(
                          Icons.document_scanner_outlined,
                          size: 21,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Txt(
                            'Camera tự quét biển số khi xe vào và ra.',
                            size: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                ParkCard(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Txt(
                        'Thanh toán',
                        size: 17,
                        weight: FontWeight.w700,
                      ),
                      const SizedBox(height: 6),
                      Txt(
                        switch (status) {
                          'completed' => 'Đã thanh toán',
                          'cancelled' =>
                            prepaid
                                ? 'Đã hoàn tiền vào số dư gửi xe'
                                : 'Đã hủy · Không thu phí',
                          'expired' => 'Vé hết hạn trước khi xe vào bãi',
                          _ =>
                            prepaid
                                ? 'Đã trả trước · Phí phát sinh thu khi ra'
                                : 'Trừ số dư khi xe ra',
                        },
                        size: 13,
                        color: ParkColors.muted,
                      ),
                      if (paid)
                        _amount(
                          status == 'completed'
                              ? 'Tổng đã trả'
                              : 'Đã trả trước',
                          money(b['amount'] as int),
                        ),
                      if (status == 'parked' && b['checked_in_at'] != null)
                        _amount(
                          'Tạm tính khi ra',
                          money(checkoutAmount(b, DateTime.now())),
                        ),
                      if (!paid &&
                          status == 'confirmed' &&
                          b['hourly_rate'] != null)
                        _amount(
                          'Đơn giá',
                          '${money(b['hourly_rate'] as int)}/giờ',
                        ),
                      const SizedBox(height: 10),
                      const Divider(height: 1),
                      ExpansionTile(
                        title: const Txt('Mã vé', weight: FontWeight.w600),
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(bottom: 10),
                        shape: const Border(),
                        children: [
                          SelectableText(
                            b['id'] as String,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
<<<<<<< HEAD
                if (b['status'] == 'parked' && b['local_pending'] != true)
                  Padding(
                    padding: const EdgeInsets.only(top: 18),
                    child: ParkButton(
                      'Gia hạn thời gian',
                      onPressed: () async {
                        final extended = await showModalBottomSheet<bool>(
                          context: context,
                          isScrollControlled: true,
                          builder:
                              (_) => BookingExtensionSheet(
                                repository: repository,
                                booking: b,
                              ),
                        );
                        if (extended == true && context.mounted) {
                          showMessage(
                            context,
                            'Gia hạn thành công. Giờ ra dự kiến đã được cập nhật.',
                          );
                        }
=======
                if (b['status'] == 'parked' || (b['status'] == 'completed' && b['amount'] != null && (b['amount'] as int) > 0))
                  Padding(
                    padding: const EdgeInsets.only(top: 18),
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.qr_code_2),
                      label: const Text('Thanh toán qua VietQR'),
                      onPressed: () {
                        final amount = b['amount'] as int? ?? 15000;
                        final plate = b['plate'] as String? ?? '';
                        final desc = 'SPK $plate'.trim();
                        final bankBin = '970422'; // MBBank
                        final accountNo = '0000123456789';
                        final emvCoPayload = VietQrHelper.generateEmvCoPayload(
                          bankBin: bankBin,
                          accountNo: accountNo,
                          amount: amount,
                          description: desc,
                        );
                        showDialog(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Quét mã VietQR chuyển khoản'),
                            content: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 220,
                                  height: 220,
                                  child: QrImageView(
                                    data: emvCoPayload,
                                    size: 220,
                                    backgroundColor: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Số tiền: ${money(amount)}',
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                ),
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Colors.grey.shade100,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Column(
                                    children: [
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text('STK: $accountNo', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                          InkWell(
                                            onTap: () {
                                              Clipboard.setData(ClipboardData(text: accountNo));
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(content: Text('Đã sao chép số tài khoản'), duration: Duration(seconds: 1)),
                                              );
                                            },
                                            child: const Padding(
                                              padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                              child: Text('Sao chép', style: TextStyle(fontSize: 11, color: ParkColors.blue, fontWeight: FontWeight.bold)),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const Divider(height: 12),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text('ND: $desc', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                          InkWell(
                                            onTap: () {
                                              Clipboard.setData(ClipboardData(text: desc));
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(content: Text('Đã sao chép nội dung chuyển khoản'), duration: Duration(seconds: 1)),
                                              );
                                            },
                                            child: const Padding(
                                              padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                              child: Text('Sao chép', style: TextStyle(fontSize: 11, color: ParkColors.blue, fontWeight: FontWeight.bold)),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx),
                                child: const Text('Đóng'),
                              ),
                            ],
                          ),
                        );
>>>>>>> origin/main
                      },
                    ),
                  ),
                if (b['status'] == 'confirmed')
                  Padding(
                    padding: const EdgeInsets.only(top: 18),
                    child: AsyncParkButton(
                      'Hủy đặt chỗ',
                      secondary: true,
                      action: () async {
                        if (await confirmAction(
                          context,
                          b['prepaid'] == true
                              ? 'Hủy đặt chỗ này? Tiền vé sẽ được hoàn vào số dư gửi xe, không chuyển về tài khoản ngân hàng.'
                              : 'Hủy đặt chỗ này?',
                        )) {
                          await repository.cancelBooking(b);
                        }
                      },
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
