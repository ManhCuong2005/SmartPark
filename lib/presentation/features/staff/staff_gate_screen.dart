import 'dart:async';
import 'package:flutter/material.dart';
import '../../../domain/plate_scanning.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../../shared/widgets/parking_banner.dart';
import '../../park_controller.dart';
import 'live_plate_camera.dart';
import 'gate_review.dart';

class StaffGateScreen extends StatefulWidget {
  const StaffGateScreen({
    super.key,
    required this.repository,
    this.cameraBuilder,
  });
  final ParkController repository;
  final Widget Function(LivePlateCamera camera)? cameraBuilder;

  @override
  State<StaffGateScreen> createState() => _StaffGateScreenState();
}

class _StaffGateScreenState extends State<StaffGateScreen>
    with WidgetsBindingObserver {
  String? lotId;
  bool ready = false;
  int epoch = 0, frames = 0;
  Timer? timeout;
  final samples = PlateConsensus();
  final plates = <String>{};
  bool get reading => timeout != null;
  ParkController get repo => widget.repository;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (repo.staffLots.length == 1) lotId = repo.staffLots.single.id;
  }

  void stop() {
    epoch++;
    timeout?.cancel();
    timeout = null;
    samples.reset();
    plates.clear();
    frames = 0;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && reading) setState(stop);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    stop();
    super.dispose();
  }

  void capture() {
    if (reading) return;
    stop();
    setState(() {
      timeout = Timer(
        const Duration(seconds: 7),
        () => review(fromCamera: true),
      );
    });
  }

  Future<void> frame(
    List<String>? values, {
    PlateCapture? Function()? capture,
  }) async {
    if (!mounted || !reading) return;
    frames++;
    if (values != null) {
      plates.addAll(values);
      final agreed = samples.observe(values, DateTime.now(), capture: capture);
      if (agreed != null && plates.length == 1) {
        review(fromCamera: true, consistent: true);
        return;
      }
    }
    if (frames >= 5 || plates.length > 1) review(fromCamera: true);
  }

  Future<void> review({
    bool fromCamera = false,
    bool consistent = false,
  }) async {
    final lot = repo.staffLots.where((l) => l.id == lotId).firstOrNull;
    final choices = plates.toList();
    final shot =
        choices.length == 1 ? samples.bestCapture(choices.single) : null;
    setState(stop);
    if (lot == null) return;
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Theme.of(context).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: 480),
      builder:
          (_) => GateReview(
            repository: repo,
            lot: lot,
            choices: choices,
            shot: shot,
            fromCamera: fromCamera,
            consistent: consistent,
          ),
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
      manual: true,
      shouldRead: () => reading,
      readEpoch: () => epoch,
      onFrame: frame,
      onReady: (value) {
        if (!mounted || lot?.id != lotId) return;
        setState(() {
          ready = value;
          if (!value) stop();
        });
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
                        onPressed:
                            reading
                                ? () => setState(stop)
                                : ready || widget.cameraBuilder != null
                                ? capture
                                : null,
                        icon: Icon(
                          reading
                              ? Icons.close_rounded
                              : Icons.photo_camera_rounded,
                        ),
                        label: Text(
                          reading ? 'Hủy chụp' : 'Chụp biển số',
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
                        ready = false;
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
                            ready = false;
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
                  child: widget.cameraBuilder?.call(camera) ?? camera,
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
