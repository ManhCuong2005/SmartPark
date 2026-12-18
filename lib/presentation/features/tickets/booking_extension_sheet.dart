import 'package:flutter/material.dart';
import '../../../domain/parking_rules.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../park_controller.dart';
import '../booking/payment_screen.dart';
import '../booking/booking_widgets.dart';
import '../../../shared/widgets/parking_banner.dart';

class BookingExtensionSheet extends StatefulWidget {
  const BookingExtensionSheet({
    super.key,
    required this.repository,
    required this.booking,
  });
  final ParkController repository;
  final Json booking;
  @override
  State<BookingExtensionSheet> createState() => _BookingExtensionSheetState();
}

class _BookingExtensionSheetState extends State<BookingExtensionSheet> {
  int hours = 1;
  bool submitting = false;
  late final DateTime base;
  @override
  void initState() {
    super.initState();
    final planned =
        DateTime.parse(widget.booking['ends_at'] as String).toLocal();
    final now = DateTime.now();
    base = planned.isAfter(now) ? planned : now;
  }

  @override
  Widget build(BuildContext context) {
    final until = base.add(Duration(hours: hours));
    final expected = checkoutAmount(widget.booking, until);
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Txt(
                'Gia hạn thời gian gửi xe',
                size: 21,
                weight: FontWeight.w700,
              ),
              const SizedBox(height: 12),
              ParkingBanner(
                label: 'Giờ ra mới',
                title:
                    '${clock(TimeOfDay.fromDateTime(until))} · ${displayDate(until)}',
                tag: widget.booking['plate'] as String,
                icon: Icons.more_time_rounded,
              ),
              const SizedBox(height: 16),
              HourChoices(
                minutes: hours * 60,
                options: const [1, 2, 4],
                onSelect: submitting ? null : (h) => setState(() => hours = h),
              ),
              DetailRow(
                'Phí còn lại dự kiến đến giờ mới',
                money(expected),
                last: true,
              ),
              const BookingNote(
                'Bạn có thể trả ngay hoặc khi xe ra nếu số dư trên 100.000đ. Hệ thống sẽ kiểm tra chỗ trống trước khi xác nhận.',
              ),
              const SizedBox(height: 16),
              AsyncParkButton(
                'Tiếp tục thanh toán gia hạn',
                enabled: !submitting,
                action: () async {
                  setState(() => submitting = true);
                  try {
                    final completed = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder:
                            (_) => PaymentScreen(
                              repository: widget.repository,
                              booking: widget.booking,
                              newEnd: until,
                            ),
                      ),
                    );
                    if (completed == true && context.mounted) {
                      Navigator.pop(context, true);
                    }
                  } finally {
                    if (mounted) setState(() => submitting = false);
                  }
                },
              ),
              Center(
                child: TextButton(
                  onPressed: submitting ? null : () => Navigator.pop(context),
                  child: const Text('Hủy'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
