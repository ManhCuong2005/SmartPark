import 'package:flutter/material.dart';
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../../shared/widgets/parking_banner.dart';

class VehiclesScreen extends StatelessWidget {
  const VehiclesScreen({super.key, required this.repository});
  final ParkController repository;
  Future<void> edit(BuildContext context, {Vehicle? old}) async {
    final label = TextEditingController(text: old?.label ?? ''),
        plate = TextEditingController(text: old?.plate ?? '');
    String kind = old?.kind ?? 'car';
    bool isDefault = old?.isDefault ?? repository.vehicles.isEmpty;
    bool saving = false;
    final form = GlobalKey<FormState>();
    await showDialog<void>(
      context: context,
      builder:
          (dialog) => StatefulBuilder(
            builder:
                (dialog, set) => PopScope(
                  canPop: !saving,
                  child: AlertDialog(
                    insetPadding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 20,
                    ),
                    backgroundColor: Theme.of(dialog).colorScheme.surface,
                    title: Text(
                      old == null ? 'Thêm phương tiện' : 'Sửa phương tiện',
                    ),
                    content: SingleChildScrollView(
                      child: Form(
                        key: form,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextFormField(
                              controller: label,
                              enabled: !saving,
                              decoration: const InputDecoration(
                                labelText: 'Tên phương tiện',
                                prefixIcon: Icon(
                                  Icons.drive_file_rename_outline_rounded,
                                ),
                              ),
                              validator:
                                  (v) =>
                                      v == null || v.trim().isEmpty
                                          ? 'Nhập tên phương tiện'
                                          : null,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: plate,
                              enabled: !saving,
                              decoration: const InputDecoration(
                                labelText: 'Biển số',
                                prefixIcon: Icon(Icons.pin_outlined),
                              ),
                            ),
                            const SizedBox(height: 16),
                            DropdownButtonFormField<String>(
                              // ignore: deprecated_member_use
                              value: kind,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: 'Loại xe',
                                prefixIcon: Icon(
                                  kind == 'car'
                                      ? Icons.directions_car_outlined
                                      : Icons.two_wheeler_rounded,
                                  color: Theme.of(dialog).colorScheme.primary,
                                ),
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'car',
                                  child: Text('Ô tô'),
                                ),
                                DropdownMenuItem(
                                  value: 'motorcycle',
                                  child: Text('Xe máy'),
                                ),
                              ],
                              onChanged:
                                  saving ? null : (v) => set(() => kind = v!),
                            ),
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Phương tiện mặc định'),
                              value: isDefault,
                              onChanged:
                                  saving
                                      ? null
                                      : (v) => set(() => isDefault = v!),
                            ),
                          ],
                        ),
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: saving ? null : () => Navigator.pop(dialog),
                        child: const Text('Hủy'),
                      ),
                      FilledButton(
                        onPressed:
                            saving
                                ? null
                                : () async {
                                  if (saving) return;
                                  if (!form.currentState!.validate()) return;
                                  set(() => saving = true);
                                  final ok = await runAction(
                                    context,
                                    () => repository.saveVehicle(
                                      old: old,
                                      label: label.text,
                                      plate: plate.text,
                                      kind: kind,
                                      isDefault: isDefault,
                                    ),
                                    successMessage:
                                        () =>
                                            repository.operations.any(
                                                  (op) =>
                                                      op.kind == 'vehicle.save',
                                                )
                                                ? 'Đã lưu trên thiết bị. Sẽ tự đồng bộ khi có mạng.'
                                                : 'Đã lưu phương tiện.',
                                  );
                                  if (!dialog.mounted) return;
                                  set(() => saving = false);
                                  if (ok) Navigator.pop(dialog);
                                },
                        child:
                            saving
                                ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                                : const Text('Lưu'),
                      ),
                    ],
                  ),
                ),
          ),
    );
    // Wait for the dialog's exit animation before releasing its controllers.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    label.dispose();
    plate.dispose();
  }

  @override
  Widget build(BuildContext context) => ParkPage(
    bottom: const ParkBottomNav(active: 3),
    child: Column(
      children: [
        const PageHeading('Phương tiện của tôi'),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ParkingBanner(
                icon: Icons.garage_outlined,
                label: 'Xe của tôi',
                title:
                    repository.vehicles.isEmpty
                        ? 'Chưa có xe'
                        : '${repository.vehicles.length} xe đã lưu',
              ),
              const SizedBox(height: 14),
              ParkButton('Thêm phương tiện', onPressed: () => edit(context)),
              const SizedBox(height: 16),
              if (repository.vehicles.isEmpty)
                const Txt(
                  'Chưa có phương tiện. Thêm xe trước khi đặt chỗ.',
                  color: ParkColors.muted,
                ),
              for (final v in repository.vehicles)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ParkCard(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 3),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            VehicleIcon(v.kind),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Txt(
                                    v.plate,
                                    size: 17,
                                    weight: FontWeight.w700,
                                  ),
                                  const SizedBox(height: 3),
                                  Txt(
                                    v.label,
                                    color: ParkColors.muted,
                                    size: 13,
                                  ),
                                ],
                              ),
                            ),
                            if (v.isDefault)
                              const Tooltip(
                                message: 'Phương tiện mặc định',
                                child: Icon(
                                  Icons.star_rounded,
                                  color: Color(0xFFE99A16),
                                  semanticLabel: 'Phương tiện mặc định',
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Divider(height: 1),
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton(
                              onPressed: () => edit(context, old: v),
                              child: const Text('Sửa'),
                            ),
                            if (v.isDefault)
                              const Txt(
                                'Mặc định',
                                size: 13,
                                color: ParkColors.green,
                                weight: FontWeight.w600,
                              )
                            else
                              TextButton(
                                onPressed:
                                    () => runAction(
                                      context,
                                      () => repository.saveVehicle(
                                        old: v,
                                        label: v.label,
                                        plate: v.plate,
                                        kind: v.kind,
                                        isDefault: true,
                                      ),
                                    ),
                                child: const Text('Đặt mặc định'),
                              ),
                            TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor:
                                    Theme.of(context).colorScheme.error,
                              ),
                              onPressed: () async {
                                if (await confirmAction(
                                      context,
                                      'Xóa phương tiện này?',
                                    ) &&
                                    context.mounted) {
                                  await runAction(
                                    context,
                                    () => repository.saveVehicle(
                                      old: v,
                                      label: v.label,
                                      plate: v.plate,
                                      kind: v.kind,
                                      deleted: true,
                                    ),
                                  );
                                }
                              },
                              child: const Text('Xóa'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              TextButton(
                onPressed: () => Navigator.pushNamed(context, '/sync'),
                child: Text('Thao tác chờ: ${repository.operations.length}'),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  Widget build(BuildContext context) {
    final notifications = repository.notifications;
    final unread = notifications.where((n) => n['read'] != true).length;
    return ParkPage(
      bottom: const ParkBottomNav(active: 3),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      itemCount: notifications.length,
      itemBuilder: (context, index) {
        final n = notifications[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: ParkCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: ListTile(
              onTap: () {
                final booking = n['booking_id'];
                if (booking is String &&
                    repository.bookings.any((b) => b['id'] == booking)) {
                  repository.update(
                    () => repository.selectedBookingId = booking,
                  );
                  Navigator.pushNamed(context, '/tickets/detail');
                }
              },
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: Theme.of(
                  context,
                ).colorScheme.primary.withValues(alpha: .09),
                child: Icon(
                  color:
                      n['read'] == true
                          ? Theme.of(context).colorScheme.outline
                          : Theme.of(context).colorScheme.primary,
                  n['read'] == true
                      ? Icons.notifications_none
                      : Icons.notifications_active,
                ),
              ),
              title: Txt(n['title'] as String, weight: FontWeight.w700),
              subtitle: Builder(
                builder: (_) {
                  final time =
                      DateTime.parse(n['created_at'] as String).toLocal();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 4),
                      Txt('${n['body']}', size: 13, height: 1.45),
                      const SizedBox(height: 6),
                      Txt(
                        '${clock(TimeOfDay.fromDateTime(time))} · ${displayDate(time)}',
                        size: 12,
                        color: ParkColors.muted,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
      child: Column(
        children: [
          const PageHeading('Thông báo'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ParkingBanner(
                  label: 'Hộp thư',
                  icon: Icons.notifications_outlined,
                  title:
                      unread == 0 ? 'Không có tin mới' : '$unread tin chưa đọc',
                ),
                const SizedBox(height: 12),
                if (unread > 0) ...[
                  AsyncParkButton(
                    'Đọc tất cả',
                    action: repository.markNotificationsRead,
                  ),
                  const SizedBox(height: 12),
                ],
                Txt(
                  repository.deviceNotificationStatus,
                  size: 13,
                  color: ParkColors.muted,
                ),
                TextButton.icon(
                  onPressed:
                      () => runAction(
                        context,
                        repository.enableDeviceNotifications,
                      ),
                  icon: const Icon(Icons.notifications_outlined),
                  label: const Text('Bật thông báo trên điện thoại'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class ProfileEditScreen extends StatefulWidget {
  const ProfileEditScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  State<ProfileEditScreen> createState() => _ProfileEditScreenState();
}

class _ProfileEditScreenState extends State<ProfileEditScreen> {
  late final name = TextEditingController(text: widget.repository.name),
      phone = TextEditingController(
        text: widget.repository.profile['phone'] as String? ?? '',
      );
  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ParkPage(
    child: Column(
      children: [
        const PageHeading('Thông tin cá nhân'),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ParkingBanner(
                label: 'Tài khoản',
                title: widget.repository.name,
                icon: Icons.person_outline_rounded,
              ),
              const SizedBox(height: 20),
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'Họ tên',
                  prefixIcon: Icon(Icons.person_outline_rounded),
                ),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Số điện thoại',
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
              ),
              const SizedBox(height: 20),
              ListTile(
                leading: Icon(
                  Icons.email_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
                title: Txt(widget.repository.email, weight: FontWeight.w600),
                subtitle: const Txt(
                  'Email đăng nhập',
                  color: ParkColors.muted,
                  size: 13,
                ),
              ),
              const SizedBox(height: 24),
              AsyncParkButton(
                'Lưu thông tin',
                action: () async {
                  if (name.text.trim().isEmpty) {
                    throw const ParkFailure('Vui lòng nhập họ tên.');
                  }
                  await widget.repository.updateProfile(
                    name.text.trim(),
                    phone.text.trim(),
                  );
                },
                onSuccess: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});
  @override
  Widget build(BuildContext context) => const ParkPage(
    child: Column(
      children: [
        PageHeading('Trung tâm trợ giúp'),
        Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ParkingBanner(
                label: 'Hướng dẫn',
                icon: Icons.help_outline_rounded,
                title: 'Đặt chỗ và gửi xe',
              ),
              SizedBox(height: 16),
              ParkCard(
                child: Column(
                  children: [
                    ExpansionTile(
                      title: Txt('Đặt chỗ thế nào?', weight: FontWeight.w600),
                      children: [
                        Txt(
                          'Chọn bãi, xe và thời gian, sau đó xác nhận thanh toán. Bạn cần kết nối mạng để máy chủ xác nhận chỗ.',
                        ),
                      ],
                    ),
                    ExpansionTile(
                      title: Txt('Xe vào và ra bãi', weight: FontWeight.w600),
                      children: [
                        Txt(
                          'Camera tự quét biển số khi xe vào và ra. Máy chủ đối chiếu vé và tính phí.',
                        ),
                      ],
                    ),
                    ExpansionTile(
                      title: Txt('Khi mất mạng', weight: FontWeight.w600),
                      children: [
                        Txt(
                          'Số chỗ đã lưu có thể không còn chính xác. Xem các thao tác đang chờ trong mục Trạng thái đồng bộ.',
                        ),
                      ],
                    ),
                    ExpansionTile(
                      title: Txt('Vé bị trùng lịch', weight: FontWeight.w600),
                      children: [
                        Txt(
                          'Kiểm tra lịch sử vé và đổi xe hoặc giờ đặt. Liên hệ quản trị bãi nếu vẫn còn xung đột.',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
