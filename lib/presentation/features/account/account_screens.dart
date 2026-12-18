export 'live_account.dart';
import 'wallet_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/providers.dart';
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../../shared/widgets/parking_banner.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  Widget build(BuildContext context) => ParkPage(
    bottom: const ParkBottomNav(active: 3),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeading('Tài khoản', back: false),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
          child: ParkCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ParkingBanner(
                  label: 'Thành viên SmartPark',
                  icon: Icons.person_outline_rounded,
                  title: repository.name,
                  joined: true,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                  child: Txt(
                    repository.email,
                    size: 13,
                    color: ParkColors.muted,
                  ),
                ),
                ListTile(
                  onTap: () => Navigator.pushNamed(context, '/tickets'),
                  leading: Icon(
                    Icons.confirmation_number_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: Txt(
                    '${repository.bookings.where((b) => b['customer_id'] == repository.userId).length} lượt đỗ xe',
                    weight: FontWeight.w700,
                    size: 16,
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ),
        ),
        if (repository.userId != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: ProfileWalletCard(userId: repository.userId!),
          ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Txt('Cài đặt tài khoản', size: 17, weight: FontWeight.w700),
              const SizedBox(height: 17),
              ParkCard(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: [
                    for (final entry in const [
                      (
                        'Thông tin cá nhân',
                        Icons.person_outline_rounded,
                        '/profile/edit',
                      ),
                      (
                        'Phương tiện của tôi',
                        Icons.directions_car_outlined,
                        '/vehicles',
                      ),
                      (
                        'Trạng thái đồng bộ',
                        Icons.cloud_sync_outlined,
                        '/sync',
                      ),
                      (
                        'Thông báo',
                        Icons.notifications_none_rounded,
                        '/notifications',
                      ),
                      (
                        'Trung tâm trợ giúp',
                        Icons.help_outline_rounded,
                        '/help',
                      ),
                      ('Báo cáo đỗ sai', Icons.report_outlined, '/reports'),
                    ])
                      ListTile(
                        onTap: () => Navigator.pushNamed(context, entry.$3),
                        leading: Icon(
                          entry.$2,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        title: Txt(entry.$1, weight: FontWeight.w600),
                        subtitle:
                            entry.$3 != '/sync'
                                ? null
                                : Txt(
                                  repository.operations.isEmpty
                                      ? 'Tự động khi có kết nối mạng'
                                      : '${repository.operations.length} thao tác đang chờ xử lý',
                                  size: 12,
                                  color: ParkColors.muted,
                                ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                      ),
                  ],
                ),
              ),
              Consumer(
                builder:
                    (context, ref, _) => SwitchListTile(
                      title: const Text('Giao diện tối'),
                      value: Theme.of(context).brightness == Brightness.dark,
                      onChanged:
                          (dark) =>
                              ref.read(themeModeProvider.notifier).state =
                                  dark ? ThemeMode.dark : ThemeMode.light,
                    ),
              ),
              TextButton(
                onPressed: () async {
                  final ok = await runAction(context, repository.signOut);
                  if (!ok || !context.mounted) return;
                  Navigator.pushNamedAndRemoveUntil(
                    context,
                    '/login',
                    (r) => false,
                  );
                },
                child: const Row(
                  children: [
                    FigmaAsset('16:508', 'IconLogout', size: 19),
                    SizedBox(width: 12),
                    Txt(
                      'Đăng xuất',
                      size: 13,
                      color: Color(0xFFE46060),
                      weight: FontWeight.w600,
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
