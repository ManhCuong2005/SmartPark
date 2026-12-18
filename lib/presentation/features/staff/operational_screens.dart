import 'package:flutter/material.dart';
<<<<<<< HEAD
=======
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../../app/providers.dart';
>>>>>>> origin/main
import '../../../domain/parking_rules.dart';
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../../shared/widgets/plate_input.dart';

<<<<<<< HEAD
export 'automatic_scanner_screen.dart';
=======
class StaffScannerScreen extends StatefulWidget {
  const StaffScannerScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  State<StaffScannerScreen> createState() => _StaffScannerScreenState();
}

class _StaffScannerScreenState extends State<StaffScannerScreen>
    with WidgetsBindingObserver {
  final scanner = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  bool processing = false;
  bool get supported =>
      kIsWeb ||
      [
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      ].contains(defaultTargetPlatform);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!supported) return;
    if (state == AppLifecycleState.resumed && !processing) {
      scanner.start();
    } else if (state == AppLifecycleState.inactive) {
      scanner.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    scanner.dispose();
    super.dispose();
  }

  Future<void> open(String raw) async {
    if (processing) return;
    HapticFeedback.mediumImpact();
    setState(() => processing = true);
    if (supported) await scanner.stop();
    if (!mounted) return;
    final ok = await runAction(
      context,
      () => widget.repository.openTicket(raw),
    );
    if (ok && mounted) await Navigator.pushNamed(context, '/staff/confirm');
    if (!mounted) return;
    setState(() => processing = false);
    if (supported) await scanner.start();
  }

  Future<void> manual() async {
    final text = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder:
          (c) => AlertDialog(
            title: const Text('Nhập nội dung QR'),
            content: TextField(
              controller: text,
              decoration: const InputDecoration(labelText: 'smartpark:v1:…'),
              maxLines: 3,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('Hủy'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, text.text),
                child: const Text('Kiểm tra vé'),
              ),
            ],
          ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    text.dispose();
    if (result != null) await open(result);
  }

  @override
  Widget build(BuildContext context) => ParkPage(
    color: ParkColors.navy,
    child: Column(
      children: [
        const Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            children: [
              Txt(
                'Quét mã QR',
                size: 26,
                color: Colors.white,
                weight: FontWeight.w700,
              ),
              Txt('Đưa vé điện tử vào khung quét', color: Colors.white),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: SizedBox(
                  height: 330,
                  child:
                      supported
                          ? MobileScanner(
                            controller: scanner,
                            onDetect: (capture) {
                              final value =
                                  capture.barcodes.firstOrNull?.rawValue;
                              if (value != null) open(value);
                            },
                          )
                          : const Center(
                            child: Text(
                              'Camera quét QR hỗ trợ Android/iOS và trình duyệt.',
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                ),
              ),
              const SizedBox(height: 24),
              ParkButton(
                'Nhập nội dung QR thủ công',
                onPressed: processing ? null : manual,
              ),
              if (supported)
                TextButton(
                  onPressed: () => scanner.toggleTorch(),
                  child: const Text('Bật / tắt đèn'),
                ),
              const Text(
                'Offline chỉ xử lý vé đã có trong cache của nhân viên. Thao tác sẽ chờ máy chủ kiểm tra khi kết nối lại.',
                style: TextStyle(color: Colors.white),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
>>>>>>> origin/main

class StaffConfirmationScreen extends StatefulWidget {
  const StaffConfirmationScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  State<StaffConfirmationScreen> createState() =>
      _StaffConfirmationScreenState();
}

class _StaffConfirmationScreenState extends State<StaffConfirmationScreen> {
  late final plate = TextEditingController(
    text: widget.repository.ticket?['plate'] as String? ?? '',
  );
  void returnToScanner() {
    final navigator = Navigator.of(context);
    var scannerInStack = false;
    navigator.popUntil((route) {
      scannerInStack = route.settings.name == '/staff/scan';
      return scannerInStack || route.isFirst;
    });
    if (!scannerInStack) navigator.pushNamed('/staff/scan');
  }

  @override
  void dispose() {
    plate.dispose();
    super.dispose();
  }

<<<<<<< HEAD
=======
  Future<void> recognize() async {
    setState(() => recognizing = true);
    await runAction(context, () async {
      final result = await widget.repository.recognizePlate();
      if (result == null || !mounted) return;
      if (result.isNotEmpty) {
        HapticFeedback.lightImpact();
      }
      setState(() {
        candidates = result;
        if (result.length == 1) plate.text = result.first;
      });
      if (result.isEmpty && mounted) {
        showMessage(
          context,
          'Chưa nhận diện được biển số. Chụp rõ hơn hoặc nhập thủ công.',
        );
      }
    });
    if (mounted) setState(() => recognizing = false);
  }

>>>>>>> origin/main
  @override
  Widget build(BuildContext context) {
    final repo = widget.repository, b = repo.ticket;
    if (b == null) return const ParkPage(child: PageHeading('Chưa chọn vé'));
    final entering = b['status'] == 'confirmed';
    final prepaid = b['prepaid'] == true;
    final scheduledEnd = DateTime.parse(b['ends_at'] as String).toLocal();
    final arrival = DateTime.now();
    final late = entering && !arrival.isBefore(scheduledEnd);
    final pending = repo.operations.any(
      (o) => o.payload['booking_id'] == b['id'],
    );
    final preview =
        b['checked_in_at'] == null ? null : checkoutAmount(b, DateTime.now());
    return ParkPage(
      child: Column(
        children: [
          const PageHeading(
            'Xác nhận vé',
            subtitle: 'Kiểm tra biển số thực tế và vé hợp lệ',
            screen: '27:144',
          ),
          Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              children: [
                ParkCard(
                  child: Column(
                    children: [
                      DetailRow('Biển số trên vé', b['plate'] as String),
                      DetailRow(
                        'Trạng thái',
                        statusLabel(b['status'] as String),
                      ),
                      if (entering)
                        DetailRow(
                          'Hạn nhận xe',
                          '${displayDate(noShowDeadline(scheduledEnd))} ${clock(TimeOfDay.fromDateTime(noShowDeadline(scheduledEnd)))}',
                        ),
                      if (preview != null && b['status'] == 'parked') ...[
                        if (prepaid)
                          DetailRow(
                            'Đã thanh toán trước',
                            money(b['amount'] as int),
                          ),
                        DetailRow(
                          prepaid ? 'Cần thu tại cổng' : 'Số tiền cần thu',
                          money(preview),
                        ),
                        DetailRow(
                          'Đơn giá',
                          '${money(b['hourly_rate'] as int)}/giờ',
                        ),
                        Text(
                          prepaid
                              ? 'Vé đã thanh toán trước. Không thu lại tiền vé khi xe ra.'
                              : 'Thu từ phút đầu, tối thiểu 1 giờ. Chỉ xác nhận xe ra sau khi đã thu tiền.',
                        ),
                        if (prepaid && DateTime.now().isAfter(scheduledEnd))
                          const Text(
                            'Xe đã quá giờ đăng ký. Nhắc khách gia hạn và thanh toán phần thời gian thêm. Quy tắc xử lý chưa gia hạn đang chờ cấu hình.',
                          ),
                      ],
                      if (b['status'] == 'completed' &&
                          b['local_pending'] != true)
                        DetailRow('Đã thu', money(b['amount'] as int)),
                      if (b['status'] == 'completed' &&
                          b['local_pending'] == true)
                        DetailRow(
                          prepaid
                              ? 'Đã thanh toán trước'
                              : 'Khoản thu chờ đồng bộ',
                          money(b['amount'] as int),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                if (late) ...[
                  ParkCard(
                    color: ParkColors.paleBlue,
                    child: Text(
                      'Vé chưa sử dụng đã quá giờ ra dự kiến. Không thể check-in bằng vé này; khách cần đặt vé mới.',
                      style: const TextStyle(color: ParkColors.navy),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                PlateInput(controller: plate, capture: repo.recognizePlate),
                const SizedBox(height: 20),
                if (pending)
                  const Text(
                    'Vé có thao tác chờ. Trạng thái trên thiết bị chưa được máy chủ xác nhận. Xem hàng đợi để biết kết quả hoặc xung đột.',
                  ),
                if (['confirmed', 'parked'].contains(b['status']))
                  AsyncParkButton(
                    entering
                        ? 'Xác nhận xe vào'
                        : prepaid
                        ? 'Xác nhận xe ra'
                        : 'Xác nhận thu tiền mặt và xe ra',
                    enabled: !late,
                    action: () async {
                      final checkoutAt = DateTime.now().toUtc();
                      final due =
                          entering ? null : checkoutAmount(b, checkoutAt);
                      if (!await confirmAction(
                        context,
                        entering
                            ? 'Xác nhận biển số thực tế và cho xe vào bãi?'
                            : prepaid
                            ? 'Xác nhận xe ${b['plate']} ra bãi? Vé đã thanh toán trước, không thu thêm tại cổng.'
                            : 'Xác nhận đã thu ${money(due!)} tiền mặt cho xe ${b['plate']} và cho xe ra?${repo.online ? '' : ' Đang ngoại tuyến: khoản thu sẽ chờ máy chủ xác nhận, chưa vào doanh thu.'}',
                      )) {
                        return;
                      }
                      await repo.staffAction(
                        entering,
                        plate.text,
                        checkoutAt: entering ? null : checkoutAt,
                      );
                      if (context.mounted) {
                        showMessage(
                          context,
                          repo.operations.any(
                                (o) => o.payload['booking_id'] == b['id'],
                              )
                              ? 'Thao tác đang chờ máy chủ xác nhận. Kiểm tra hàng đợi.'
                              : entering
                              ? 'Máy chủ đã xác nhận xe vào.'
                              : prepaid
                              ? 'Đã xác nhận xe ra. Vé đã thanh toán trước, không thu lại tiền.'
                              : 'Đã ghi nhận thu ${money(repo.ticket?['amount'] as int? ?? due!)} và xe ra. Khoản thu đã gửi vào doanh thu của bãi.',
                        );
                        returnToScanner();
                      }
                    },
                  ),
                TextButton(
                  onPressed: () => Navigator.pushNamed(context, '/sync'),
                  child: const Text('Xem hàng đợi đồng bộ'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
<<<<<<< HEAD
=======

class StaffSlotsScreen extends StatelessWidget {
  const StaffSlotsScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  Widget build(BuildContext context) {
    final assigned =
        repository.lots
            .where(
              (l) =>
                  repository.snapshot
                      .rows('memberships')
                      .any(
                        (m) =>
                            m['lot_id'] == l.id &&
                            m['user_id'] == repository.userId &&
                            m['active'] == true,
                      ) ||
                  repository.snapshot
                      .rows('lots')
                      .any(
                        (r) =>
                            r['id'] == l.id &&
                            r['owner_id'] == repository.userId,
                      ),
            )
            .toList();
    return ParkPage(
      bottom: const ParkBottomNav(active: 2, staff: true),
      child: Column(
        children: [
          const PageHeading(
            'Sơ đồ vị trí',
            subtitle: 'Tình trạng bãi và danh sách xe đang gửi',
            screen: '27:191',
          ),
          Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              children: [
                DropdownButton<String>(
                  isExpanded: true,
                  value:
                      assigned.any((l) => l.id == repository.lot.id)
                          ? repository.lot.id
                          : null,
                  hint: const Text('Chọn bãi được phân công'),
                  items:
                      assigned
                          .map(
                            (l) => DropdownMenuItem(
                              value: l.id,
                              child: Text(l.name),
                            ),
                          )
                          .toList(),
                  onChanged:
                      (id) => repository.update(
                        () =>
                            repository.lot = assigned.firstWhere(
                              (l) => l.id == id,
                            ),
                      ),
                ),
                const SizedBox(height: 20),
                if (assigned.any((l) => l.id == repository.lot.id))
                  SlotGrid(
                    selected: '',
                    occupied: repository.occupied,
                    codes:
                        repository.slots
                            .map((s) => s['code'] as String)
                            .toList(),
                    staff: true,
                    onSelect: (_) {
                      showMessage(
                        context,
                        'Thay đổi trạng thái bằng vé QR và check-in/check-out.',
                      );
                    },
                  ),
                const SizedBox(height: 20),
                const SizedBox(height: 16),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Txt(
                    'Xe đang trong bãi',
                    size: 16,
                    weight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                if (repository.parked
                    .where((b) => b['lot_id'] == repository.lot.id)
                    .isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Không có xe trong bãi.'),
                  ),
                for (final b in repository.parked.where(
                  (b) => b['lot_id'] == repository.lot.id,
                ))
                  ParkCard(
                    child: ListTile(
                      title: Text(b['plate'] as String),
                      subtitle: Text(
                        'Vào lúc ${DateTime.parse(b['checked_in_at'] as String).toLocal()}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        if (await runAction(
                              context,
                              () => repository.openTicket(
                                TicketIdentity(
                                  b['id'] as String,
                                  b['qr_token'] as String,
                                ).encoded,
                              ),
                            ) &&
                            context.mounted) {
                          Navigator.pushNamed(context, '/staff/confirm');
                        }
                      },
                    ),
                  ),
                const SizedBox(height: 20),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Txt(
                    'Xe đã đặt trước / Sắp đến',
                    size: 16,
                    weight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                for (final b in repository.bookings.where(
                  (b) =>
                      b['lot_id'] == repository.lot.id &&
                      b['status'] == 'confirmed',
                )) ...[
                  Builder(
                    builder: (context) {
                      final startsAt = DateTime.parse(
                        b['starts_at'] as String,
                      );
                      final isOverdue = DateTime.now().isAfter(
                        startsAt.add(const Duration(hours: 1)),
                      );
                      return ParkCard(
                        child: ListTile(
                          title: Row(
                            children: [
                              Text(b['plate'] as String),
                              const SizedBox(width: 8),
                              if (isOverdue)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.red.shade100,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    'Quá hẹn 1h (No-show)',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: Colors.red.shade800,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          subtitle: Text('Hẹn vào lúc ${startsAt.toLocal()}'),
                          trailing:
                              isOverdue
                                  ? IconButton(
                                    icon: const Icon(
                                      Icons.cancel_outlined,
                                      color: Colors.red,
                                    ),
                                    tooltip: 'Hủy vé No-show',
                                    onPressed: () async {
                                      final confirmed = await confirmAction(
                                        context,
                                        'Hủy vé này do khách quá hẹn 1 tiếng không đến?',
                                      );
                                      if (confirmed && context.mounted) {
                                        await runAction(context, () => repository.cancelBooking(b));
                                      }
                                    },
                                  )
                                  : const Icon(Icons.login),
                          onTap: () async {
                            if (isOverdue) {
                              final confirmed = await confirmAction(
                                context,
                                'Hủy vé này do khách quá hẹn 1 tiếng không đến?',
                              );
                              if (confirmed && context.mounted) {
                                await runAction(context, () => repository.cancelBooking(b));
                              }
                            } else {
                              if (await runAction(
                                    context,
                                    () => repository.openTicket(
                                      TicketIdentity(
                                        b['id'] as String,
                                        b['qr_token'] as String,
                                      ).encoded,
                                    ),
                                  ) &&
                                  context.mounted) {
                                Navigator.pushNamed(context, '/staff/confirm');
                              }
                            }
                          },
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class StaffAccountScreen extends ConsumerWidget {
  const StaffAccountScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ParkPage(
    bottom: const ParkBottomNav(active: 3, staff: true),
    child: Column(
      children: [
        const PageHeading('Tài khoản nhân viên'),
        Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            children: [
              ParkCard(
                child: ListTile(
                  title: Text(repository.name),
                  subtitle: Text(repository.email),
                ),
              ),
              ListTile(
                title: const Text('Đồng bộ dữ liệu'),
                subtitle: Text('${repository.operations.length} thao tác chờ'),
                trailing: const Icon(Icons.sync),
                onTap: () => Navigator.pushNamed(context, '/sync'),
              ),
              SwitchListTile(
                title: const Text('Giao diện tối'),
                value: Theme.of(context).brightness == Brightness.dark,
                onChanged:
                    (dark) =>
                        ref.read(themeModeProvider.notifier).state =
                            dark ? ThemeMode.dark : ThemeMode.light,
              ),
              AsyncParkButton(
                'Đăng xuất',
                action: repository.signOut,
                onSuccess:
                    () => Navigator.pushNamedAndRemoveUntil(
                      context,
                      '/staff/login',
                      (r) => false,
                    ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
>>>>>>> origin/main
