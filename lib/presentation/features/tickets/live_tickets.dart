export 'booking_history_screen.dart';
import 'package:flutter/material.dart';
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
