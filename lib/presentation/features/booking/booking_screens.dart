export 'booking_flow.dart';
export 'payment_screen.dart';
import 'package:flutter/material.dart';
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';
import 'booking_availability_notice.dart';
import 'booking_flow.dart';
import 'booking_widgets.dart';
import '../../../shared/widgets/parking_banner.dart';

class CapacitySelectionScreen extends StatelessWidget {
  const CapacitySelectionScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  Widget build(BuildContext context) => ParkPage(
    bottom: BottomAction(
      child: AsyncParkButton(
        'Tiếp tục',
        enabled: repository.canContinueBooking,
        action: () => bookingStep(context, repository.prepareBooking),
        onSuccess: () => Navigator.pushNamed(context, '/booking/confirm'),
      ),
    ),
    child: Column(
      children: [
        const PageHeading('Chỗ còn lại'),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            children: [
              BookingPreview(repository: repository),
              const SizedBox(height: 20),
              BookingAvailabilityNotice(repository: repository),
              if (repository.availabilityLoading)
                const CircularProgressIndicator(),
              if (!repository.availabilityReady &&
                  !repository.availabilityLoading)
                ParkCard(
                  child: Column(
                    children: [
                      Text(
                        repository.availabilityError ??
                            'Chưa kiểm tra được sức chứa.',
                      ),
                      TextButton(
                        onPressed: repository.loadAvailability,
                        child: const Text('Thử lại'),
                      ),
                    ],
                  ),
                ),
              for (final c in repository.bookingCapacities.where(
                (c) => c['kind'] == repository.bookingVehicleKind,
              ))
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: ParkCard(
                    child: Row(
                      children: [
                        VehicleIcon(c['kind'] as String),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Txt(
                                c['kind'] == 'car' ? 'Ô tô' : 'Xe máy',
                                size: 16,
                                weight: FontWeight.w700,
                              ),
                              Txt(
                                'Còn ${c['remaining']} / ${c['capacity']} chỗ trong thời gian đã chọn',
                                color:
                                    repository.remainingCapacity > 0
                                        ? ParkColors.green
                                        : Theme.of(context).colorScheme.error,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (repository.availabilityReady &&
                  repository.remainingCapacity == 0)
                const BookingNote(
                  'Đã hết chỗ cho loại xe đã chọn. Vui lòng đổi thời gian hoặc loại xe.',
                  warning: true,
                ),
              const SizedBox(height: 16),
              const BookingNote(
                'Sức chứa được máy chủ kiểm tra lại khi xác nhận vé. Không cần chọn từng ô đỗ.',
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
