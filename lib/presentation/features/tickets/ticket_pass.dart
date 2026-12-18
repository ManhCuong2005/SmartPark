import 'package:flutter/material.dart';
import '../../../shared/widgets/parking_banner.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../park_controller.dart';
import 'booking_history_data.dart';

class TicketPass extends StatelessWidget {
  const TicketPass({
    super.key,
    required this.lotName,
    required this.plate,
    required this.status,
    required this.startsAt,
    required this.endsAt,
    this.checkedInAt,
    this.checkedOutAt,
    this.onTap,
    this.footer,
  });
  final String lotName, plate;
  final String? status;
  final DateTime startsAt, endsAt;
  final DateTime? checkedInAt, checkedOutAt;
  final VoidCallback? onTap;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final parked = status == 'parked';
    final label = switch (status) {
      'parked' => 'Đang gửi xe',
      'confirmed' => 'Đã đặt chỗ',
      null => 'Thông tin đặt chỗ',
      final value => statusLabel(value),
    };
    return ParkCard(
      padding: EdgeInsets.zero,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ParkingBanner(
            label: label,
            title: lotName,
            tag: plate,
            joined: true,
            icon:
                parked
                    ? Icons.local_parking_rounded
                    : Icons.confirmation_number_outlined,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 15, 18, 16),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _time(
                        checkedInAt == null ? 'Dự kiến vào' : 'Đã vào',
                        checkedInAt ?? startsAt,
                      ),
                    ),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 20,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    Expanded(
                      child: _time(
                        checkedOutAt == null ? 'Dự kiến ra' : 'Đã ra',
                        checkedOutAt ?? endsAt,
                        right: true,
                      ),
                    ),
                  ],
                ),
                if (footer != null) ...[const Divider(height: 26), footer!],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _time(String label, DateTime time, {bool right = false}) => Column(
    crossAxisAlignment:
        right ? CrossAxisAlignment.end : CrossAxisAlignment.start,
    children: [
      Txt(label, color: ParkColors.muted, size: 13),
      const SizedBox(height: 2),
      Txt(historyTime(time), size: 21, weight: FontWeight.w700),
      Txt(historyDate(time), size: 12, color: ParkColors.muted),
    ],
  );
}
