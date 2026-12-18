import 'dart:async';
import 'package:flutter/material.dart';
import '../../../domain/plate_scanning.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../../shared/widgets/parking_banner.dart';
import '../../park_controller.dart';
import 'live_plate_camera.dart';
import 'gate_review.dart';

class StaffGateScreen extends StatefulWidget {
  const StaffGateScreen({super.key, required this.repository, this.shutter});
  final ParkController repository;
  @visibleForTesting
  final PlateShutter? shutter;

  @override
  State<StaffGateScreen> createState() => _StaffGateScreenState();
}

class _StaffGateScreenState extends State<StaffGateScreen> {
  String? lotId;
  PlateShutter? shutter;
  bool reading = false;
  ParkController get repo => widget.repository;

  @override
  void initState() {
    super.initState();
    shutter = widget.shutter;
    if (repo.staffLots.length == 1) lotId = repo.staffLots.single.id;
  }

  Future<void> capture() async {
    final take = shutter;
    if (reading || take == null) return;
    setState(() => reading = true);
    try {
      final photo = await take();
      if (mounted && shutter == take) await review(photo);
    } catch (_) {
      if (mounted && shutter == take) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Chưa chụp được ảnh. Hãy thử lại hoặc nhập biển số.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  Future<void> review([PlatePhoto? photo]) async {
    final lot = repo.staffLots.where((l) => l.id == lotId).firstOrNull;
    if (lot == null) return;
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Theme.of(context).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (_) => GateReview(repository: repo, lot: lot, photo: photo),
    );
    if (mounted && done == true) unawaited(repo.refresh());
  }

  Future<void> signOut() async {
    final ok = await runAction(context, repo.signOut);
    if (ok && mounted) {
      Navigator.pushNamedAndRemoveUntil(context, '/staff/login', (_) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lots = repo.staffLots;
    final lot = lots.where((l) => l.id == lotId).firstOrNull;
    final colors = Theme.of(context).colorScheme;
    final camera = LivePlateCamera(
      key: ValueKey(lotId),
      settingsKey: 'gate:camera:${repo.userId}:$lotId',
      onShutter: (value) {
        if (mounted && lot?.id == lotId) setState(() => shutter = value);
      },
    );
    return ParkPage(
      bottom:
          lot == null
              ? null
              : BottomAction(
                child: Row(
                  children: [
                    IconButton.filledTonal(
                      tooltip: 'Nhập biển số',
                      onPressed: reading ? null : () => review(),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(54, 54),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.keyboard_alt_outlined),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 54),
                          backgroundColor: ParkColors.blue,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: reading || shutter == null ? null : capture,
                        icon: const Icon(Icons.photo_camera_rounded),
                        label: Text(
                          reading ? 'Đang xử lý…' : 'Chụp biển số',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: ParkColors.blue,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.local_parking_rounded,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Txt('Cổng nhân viên', weight: FontWeight.w700, size: 19),
              ),
              IconButton(
                tooltip: 'Làm mới',
                onPressed: reading ? null : () => repo.refresh(),
                icon: const Icon(Icons.refresh_rounded),
              ),
              IconButton(
                tooltip: 'Đăng xuất',
                onPressed: reading ? null : signOut,
                icon: const Icon(Icons.logout_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (lot == null) ...[
            ParkingBanner(
              label: 'Nhân viên trực cổng',
              title: repo.name.isEmpty ? 'SmartPark' : repo.name,
              icon: Icons.badge_outlined,
            ),
            const SizedBox(height: 22),
            const Txt('Chọn bãi làm việc', size: 18, weight: FontWeight.w700),
            const SizedBox(height: 12),
            if (lots.isEmpty)
              const Txt(
                'Chưa có bãi được phân công. Hãy liên hệ chủ bãi.',
                color: ParkColors.muted,
              ),
            for (final item in lots)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: ParkCard(
                  onTap:
                      () => setState(() {
                        shutter = widget.shutter;
                        lotId = item.id;
                      }),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.location_on_outlined,
                      color: colors.primary,
                    ),
                    title: Txt(item.name, weight: FontWeight.w700, size: 16),
                    subtitle: Txt(item.area, size: 13, color: ParkColors.muted),
                    trailing: const Icon(Icons.chevron_right_rounded),
                  ),
                ),
              ),
          ] else ...[
            ParkingBanner(
              label: 'Bãi đang trực',
              title: lot.name,
              icon: Icons.location_on_outlined,
            ),
            Row(
              children: [
                Expanded(
                  child: Txt(
                    '${lot.spaces} chỗ trống',
                    color: lot.spaces > 0 ? ParkColors.green : colors.error,
                    weight: FontWeight.w600,
                  ),
                ),
                TextButton.icon(
                  onPressed:
                      reading
                          ? null
                          : () => setState(() {
                            shutter = widget.shutter;
                            lotId = null;
                          }),
                  icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                  label: const Text('Đổi bãi'),
                ),
              ],
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: ColoredBox(
                color: ParkColors.navy,
                child: SizedBox(
                  height: (MediaQuery.sizeOf(context).height - 420).clamp(
                    240.0,
                    460.0,
                  ),
                  child:
                      widget.shutter == null ? camera : const SizedBox.expand(),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Semantics(
              liveRegion: true,
              child: Txt(
                reading
                    ? 'Đang đọc biển số…'
                    : 'Căn biển số trong khung rồi nhấn chụp.',
                align: TextAlign.center,
                weight: FontWeight.w600,
                color: reading ? ParkColors.blue : ParkColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            const Txt(
              'Hệ thống tự xác định xe vào hay ra.',
              align: TextAlign.center,
              size: 13,
              color: ParkColors.muted,
            ),
          ],
        ],
      ),
    );
  }
}
