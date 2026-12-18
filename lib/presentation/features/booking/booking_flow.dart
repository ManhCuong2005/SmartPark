import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../../shared/widgets/parking_banner.dart';
import '../tickets/ticket_pass.dart';
import '../tickets/booking_history_data.dart';
import 'booking_availability_notice.dart';
import 'booking_widgets.dart';

class VehicleTypeSelectionScreen extends StatelessWidget {
  const VehicleTypeSelectionScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  Widget build(BuildContext context) {
    final kinds = repository.bookingVehicleKinds;
    final selected = repository.bookingVehicleKind;
    return ParkPage(
      bottom: BottomAction(
        child: ParkButton(
          'Tiếp tục',
          onPressed:
              selected == null
                  ? null
                  : () {
                    repository.selectBookingVehicleKind(selected);
                    Navigator.pushNamed(context, '/booking/time');
                  },
        ),
      ),
      child: Column(
        children: [
          const PageHeading('Chọn loại phương tiện'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ParkingBanner(
                  label: 'Bãi đỗ đã chọn',
                  title: repository.lot.name,
                  tag: 'Còn ${repository.lot.spaces} chỗ',
                ),
                const SizedBox(height: 22),
                if (kinds.isNotEmpty) ...[
                  const Txt(
                    'Bạn đi xe nào?',
                    size: 18,
                    weight: FontWeight.w700,
                  ),
                  const SizedBox(height: 12),
                  for (final kind in kinds)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: BookingOption(
                        leading: VehicleIcon(kind),
                        title: kind == 'car' ? 'Ô tô' : 'Xe máy',
                        subtitle:
                            '${repository.vehicles.where((v) => v.kind == kind).length} xe đã lưu',
                        rate:
                            '${money(kind == "car" ? repository.lot.hourlyRate : repository.lot.motorcycleRate)}/giờ',
                        selected: kind == selected,
                        onTap:
                            kinds.length > 1
                                ? () =>
                                    repository.selectBookingVehicleKind(kind)
                                : null,
                      ),
                    ),
                  const Txt(
                    'Bạn sẽ chọn biển số và thời gian ở bước tiếp theo.',
                    size: 13,
                    color: ParkColors.muted,
                  ),
                ] else ...[
                  const BookingNote(
                    'Thêm phương tiện vào Xe của tôi để bắt đầu đặt vé.',
                    title: 'Chưa có xe đã lưu',
                  ),
                  const SizedBox(height: 16),
                  ParkButton(
                    'Thêm phương tiện',
                    onPressed: () => Navigator.pushNamed(context, '/vehicles'),
                  ),
                ],
                const SizedBox(height: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class TimeSelectionScreen extends StatelessWidget {
  const TimeSelectionScreen({super.key, required this.repository});
  final ParkController repository;
  Future<void> pick(BuildContext context, bool entering) async {
    final time = await showTimePicker(
      context: context,
      initialTime: entering ? repository.start : repository.end,
    );
    if (time == null) return;
    final original = entering ? repository.startsAt : repository.endsAt;
    final chosen = DateTime(
      original.year,
      original.month,
      original.day,
      time.hour,
      time.minute,
    );
    final duration = repository.endsAt.difference(repository.startsAt);
    repository.setReservationPeriod(
      entering ? chosen : repository.startsAt,
      entering ? chosen.add(duration) : chosen,
    );
  }

  Future<void> day(BuildContext context, bool entering) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: entering ? repository.date : repository.endDate,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 90)),
    );
    if (date == null) return;
    final time = entering ? repository.start : repository.end;
    final chosen = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    final duration = repository.endsAt.difference(repository.startsAt);
    repository.setReservationPeriod(
      entering ? chosen : repository.startsAt,
      entering ? chosen.add(duration) : chosen,
    );
  }

  Future<void> setQuickHours(int hours) async {
    HapticFeedback.selectionClick();
    final startDt = DateTime(
      repository.date.year,
      repository.date.month,
      repository.date.day,
      repository.start.hour,
      repository.start.minute,
    );
    final endDt = startDt.add(Duration(hours: hours));
    repository.update(() {
      repository.endDate = DateTime(endDt.year, endDt.month, endDt.day);
      repository.end = TimeOfDay(hour: endDt.hour, minute: endDt.minute);
    });
    await repository.loadAvailability();
  }

  @override
<<<<<<< HEAD
  Widget build(BuildContext context) {
    if (repository.bookingVehicleKind == null) {
      return VehicleTypeSelectionScreen(repository: repository);
    }
    final vehicles = repository.bookingVehicles;
    final vehicle = repository.vehicle;
    return ParkPage(
      bottom: _BookingAction(repository: repository),
      child: Column(
        children: [
          const PageHeading('Chọn thời gian'),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ParkCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ParkingBanner(
                        label: 'Bãi đỗ đã chọn',
                        title: repository.lot.name,
                        joined: true,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            VehicleIcon(vehicle.kind),
                            const SizedBox(width: 12),
                            Expanded(
                              child:
                                  vehicles.length > 1
                                      ? DropdownButtonHideUnderline(
                                        child: DropdownButton<String>(
                                          isExpanded: true,
                                          value: vehicle.id,
                                          itemHeight: null,
                                          icon: Icon(
                                            Icons.expand_more_rounded,
                                            color:
                                                Theme.of(
                                                  context,
                                                ).colorScheme.primary,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                          items: [
                                            for (final v in vehicles)
                                              DropdownMenuItem(
                                                value: v.id,
                                                child: Txt(
                                                  '${v.label} · ${v.plate}',
                                                  weight: FontWeight.w600,
                                                ),
                                              ),
                                          ],
                                          onChanged: repository.selectVehicle,
                                        ),
                                      )
                                      : Txt(
                                        '${vehicle.label} · ${vehicle.plate}',
                                        weight: FontWeight.w600,
                                      ),
                            ),
                            IconButton(
                              tooltip: 'Quản lý phương tiện',
                              onPressed:
                                  () =>
                                      Navigator.pushNamed(context, '/vehicles'),
                              icon: const Icon(Icons.edit_outlined, size: 20),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                BookingAvailabilityNotice(repository: repository),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = [
                      for (final entering in [true, false])
                        _TimeColumn(
                          entering: entering,
                          date: displayDate(
=======
  Widget build(BuildContext context) => ParkPage(
    bottom: BottomAction(
      child: ParkButton(
        'Tiếp tục',
        onPressed:
            repository.durationMinutes <= 0
                ? null
                : () async {
                    await repository.loadAvailability();
                    if (context.mounted) {
                      Navigator.pushNamed(context, '/booking/slots');
                    }
                  },
      ),
    ),
    child: Column(
      children: [
        const PageHeading(
          'Chọn thời gian',
          subtitle: 'Chọn ngày và khoảng thời gian muốn đỗ',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Column(
            children: [
              const ParkCard(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                child: Row(
                  children: [
                    Expanded(
                      child: Txt(
                        '01 Thời gian',
                        size: 11,
                        color: ParkColors.blue,
                        weight: FontWeight.w600,
                      ),
                    ),
                    Expanded(
                      child: Txt(
                        '02 Chọn chỗ',
                        size: 11,
                        color: ParkColors.muted,
                      ),
                    ),
                    Expanded(
                      child: Txt(
                        '03 Xác nhận',
                        size: 11,
                        color: ParkColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              ParkCard(
                child: Column(
                  children: [
                    for (final entering in [true, false])
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(entering ? 'Ngày vào' : 'Ngày ra'),
                        subtitle: Text(
                          displayDate(
>>>>>>> origin/main
                            entering ? repository.date : repository.endDate,
                          ),
                          time: clock(
                            entering ? repository.start : repository.end,
                          ),
                          onDate: () => day(context, entering),
                          onTime: () => pick(context, entering),
                        ),
                    ];
                    if (constraints.maxWidth <
                        MediaQuery.textScalerOf(context).scale(274)) {
                      return Column(spacing: 10, children: columns);
                    }
                    return Row(
                      spacing: 10,
                      children: [
                        for (final column in columns) Expanded(child: column),
                      ],
                    );
                  },
                ),
<<<<<<< HEAD
                const SizedBox(height: 18),
                const Txt(
                  'Thời lượng đỗ nhanh',
                  size: 16,
                  weight: FontWeight.w700,
=======
              ),
              const SizedBox(height: 12),
              // Chọn thời lượng đỗ nhanh
              Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      const Text(
                        'Thời lượng nhanh: ',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: ParkColors.muted,
                        ),
                      ),
                      for (final h in [1, 2, 4, 8])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ActionChip(
                            label: Text('+${h}h'),
                            onPressed: () => setQuickHours(h),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              ParkCard(
                onTap: () => Navigator.pushNamed(context, '/vehicles'),
                child: Column(
                  children: [
                    const Txt('Phương tiện', weight: FontWeight.w600),
                    DropdownButton<String>(
                      isExpanded: true,
                      value:
                          repository.vehicles.any(
                                (v) => v.id == repository.vehicle.id,
                              )
                              ? repository.vehicle.id
                              : null,
                      hint: const Text('Thêm phương tiện'),
                      items:
                          repository.vehicles
                              .map(
                                (v) => DropdownMenuItem(
                                  value: v.id,
                                  child: Text('${v.label} · ${v.plate}'),
                                ),
                              )
                              .toList(),
                      onChanged:
                          (id) => repository.update(
                            () => repository.selectedVehicleId = id,
                          ),
                    ),
                    TextButton(
                      onPressed:
                          () => Navigator.pushNamed(context, '/vehicles'),
                      child: const Text('Quản lý phương tiện'),
                    ),
                  ],
>>>>>>> origin/main
                ),
                const SizedBox(height: 10),
                HourChoices(
                  minutes: repository.durationMinutes,
                  onSelect: repository.setDuration,
                ),
                const SizedBox(height: 16),
                const BookingNote(
                  'Phí tối thiểu 1 giờ. Có thể trả sau nếu số dư trên 100.000đ. Nếu xe chưa vào bãi, vé hết hiệu lực vào giờ ra dự kiến.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TimeColumn extends StatelessWidget {
  const _TimeColumn({
    required this.entering,
    required this.date,
    required this.time,
    required this.onDate,
    required this.onTime,
  });
  final bool entering;
  final String date, time;
  final VoidCallback onDate, onTime;

  @override
  Widget build(BuildContext context) {
    final color =
        entering
            ? Theme.of(context).colorScheme.primary
            : Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF62DBB6)
            : ParkColors.green;
    Widget field(
      String label,
      String value,
      IconData icon,
      VoidCallback tap, {
      bool large = false,
    }) => Semantics(
      button: true,
      child: InkWell(
        onTap: tap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 17, color: color),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Txt(
                      label,
                      size: 13,
                      weight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                  Icon(Icons.expand_more_rounded, size: 18, color: color),
                ],
              ),
              const SizedBox(height: 5),
              Txt(value, size: large ? 25 : 15, weight: FontWeight.w700),
            ],
          ),
        ),
      ),
    );
    return ParkCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field(
            entering ? 'Ngày vào' : 'Ngày ra',
            date,
            Icons.calendar_today_outlined,
            onDate,
          ),
          Ink(
            color: color.withValues(alpha: .07),
            child: field(
              entering ? 'Giờ vào' : 'Giờ ra',
              time,
              Icons.schedule_rounded,
              onTime,
              large: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _BookingAction extends StatelessWidget {
  const _BookingAction({required this.repository, this.confirm = false});
  final ParkController repository;
  final bool confirm;
  @override
  Widget build(BuildContext context) => BottomAction(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Txt(
              'Tạm tính · ${historyDuration(Duration(minutes: repository.durationMinutes))}',
              color: ParkColors.muted,
              weight: FontWeight.w600,
            ),
            Txt(
              money(repository.total),
              color: ParkColors.blue,
              size: 20,
              weight: FontWeight.w700,
            ),
          ],
        ),
        const SizedBox(height: 10),
        AsyncParkButton(
          confirm ? 'Thanh toán' : 'Tiếp tục',
          action:
              () =>
                  confirm
                      ? bookingStep(context, repository.prepareBooking)
                      : repository.prepareBooking(),
          onSuccess:
              () => Navigator.pushNamed(
                context,
                confirm ? '/booking/payment' : '/booking/confirm',
              ),
        ),
      ],
    ),
  );
}

class BookingConfirmationScreen extends StatelessWidget {
  const BookingConfirmationScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  Widget build(BuildContext context) => ParkPage(
    bottom: _BookingAction(repository: repository, confirm: true),
    child: Column(
      children: [
        const PageHeading('Xác nhận đặt chỗ'),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
<<<<<<< HEAD
              BookingAvailabilityNotice(repository: repository),
              BookingPreview(repository: repository),
              const SizedBox(height: 16),
              const BookingNote(
                'Hủy hợp lệ trước giờ vào được hoàn tiền vào số dư gửi xe. Vé chưa vào bãi sẽ hết hiệu lực vào giờ ra dự kiến.',
                title: 'Hủy vé và hoàn tiền',
=======
              const ParkCard(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                child: Row(
                  children: [
                    Expanded(
                      child: Txt(
                        '01 Thời gian',
                        size: 11,
                        color: ParkColors.muted,
                      ),
                    ),
                    Expanded(
                      child: Txt(
                        '02 Chọn chỗ',
                        size: 11,
                        color: ParkColors.muted,
                      ),
                    ),
                    Expanded(
                      child: Txt(
                        '03 Xác nhận',
                        size: 11,
                        color: ParkColors.blue,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              ParkCard(
                child: Column(
                  children: [
                    DetailRow('Bãi đỗ', repository.lot.name),
                    DetailRow('Vị trí đỗ', repository.slot),
                    DetailRow(
                      'Giờ vào',
                      '${displayDate(repository.date)} ${clock(repository.start)}',
                    ),
                    DetailRow(
                      'Giờ ra',
                      '${displayDate(repository.endDate)} ${clock(repository.end)}',
                    ),
                    DetailRow('Phương tiện', repository.vehicle.plate),
                    DetailRow('Tạm tính', money(repository.total), last: true),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              const ParkCard(
                color: ParkColors.paleBlue,
                child: Txt(
                  'Có thể hủy vé đã xác nhận trước giờ vào bãi.',
                  color: ParkColors.blue,
                ),
>>>>>>> origin/main
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class BookingPreview extends StatelessWidget {
  const BookingPreview({super.key, required this.repository});
  final ParkController repository;
  @override
  Widget build(BuildContext context) {
    final car = repository.vehicle.kind == 'car';
    return TicketPass(
      lotName: repository.lot.name,
      plate: repository.vehicle.plate,
      status: null,
      startsAt: repository.startsAt,
      endsAt: repository.endsAt,
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              VehicleIcon(repository.vehicle.kind),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Txt(
                      car ? 'Ô tô' : 'Xe máy',
                      size: 16,
                      weight: FontWeight.w700,
                    ),
                    Txt(
                      '${money(car ? repository.lot.hourlyRate : repository.lot.motorcycleRate)}/giờ',
                      color: ParkColors.muted,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => Navigator.maybePop(context),
            icon: const Icon(Icons.edit_calendar_outlined, size: 18),
            label: const Text('Đổi thời gian hoặc xe'),
          ),
        ],
      ),
    );
  }
}
