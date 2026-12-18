import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
    this.shutter,
    this.onToggleTheme,
  });
  final ParkController repository;
  @visibleForTesting
  final PlateShutter? shutter;
  final VoidCallback? onToggleTheme;

  @override
  State<StaffGateScreen> createState() => _StaffGateScreenState();
}

class _StaffGateScreenState extends State<StaffGateScreen> {
  String? lotId;
  PlateShutter? shutter;
  bool reading = false;
  bool _reviewOpen = false;
  late bool autoScan = widget.shutter == null;
  String? _autoHint;
  ParkController get repo => widget.repository;

  @override
  void initState() {
    super.initState();
    shutter = widget.shutter;
    if (repo.staffLots.length == 1) lotId = repo.staffLots.single.id;
  }

  Future<void> _handleAutoFrame(
    List<String>? plates, {
    PlateCapture? Function()? capture,
  }) async {
    if (!mounted || !autoScan || _reviewOpen || reading) return;
    if (plates != null && plates.isNotEmpty) {
      final next = 'Biển số phát hiện: ${plates.first}';
      if (_autoHint != next) setState(() => _autoHint = next);
    } else if (_autoHint != null) {
      setState(() => _autoHint = null);
    }
  }

  Future<void> _handleAutoCapture(PlatePhoto photo) async {
    if (!mounted || !autoScan || _reviewOpen || reading) return;
    await HapticFeedback.mediumImpact();
    if (!mounted) return;
    final found = photo.choices.isNotEmpty ? photo.choices.first : '';
    setState(
      () => _autoHint = found.isNotEmpty ? 'Đã tự chụp biển số $found' : null,
    );
    await review(photo: photo, autoPreview: true);
  }

  Future<void> capture() async {
    final take = shutter;
    if (reading || take == null) return;
    setState(() => reading = true);
    try {
      final photo = await take();
      if (mounted && shutter == take) await review(photo: photo);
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

  Future<void> review({PlatePhoto? photo, bool autoPreview = false}) async {
    final lot = repo.staffLots.where((l) => l.id == lotId).firstOrNull;
    if (lot == null || _reviewOpen) return;
    _reviewOpen = true;
    try {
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
              photo: photo,
              autoPreview: autoPreview,
            ),
      );
      if (mounted && done == true) unawaited(repo.refresh());
    } finally {
      _reviewOpen = false;
      if (mounted) setState(() => _autoHint = null);
    }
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final camera =
        lot != null && widget.shutter == null
            ? (autoScan
                ? LivePlateCamera(
                  key: ValueKey('auto:$lotId'),
                  settingsKey: 'gate:camera:${repo.userId}:$lotId',
                  fullFrame: true,
                  requiredMatches: 1,
                  onFrame: _handleAutoFrame,
                  onAutoCapture: _handleAutoCapture,
                  onShutter: (value) {
                    if (mounted && lot.id == lotId) {
                      setState(() => shutter = value);
                    }
                  },
                  shouldRead: () => autoScan && !_reviewOpen && !reading,
                )
                : LivePlateCamera(
                  key: ValueKey('manual:$lotId'),
                  settingsKey: 'gate:camera:${repo.userId}:$lotId',
                  fullFrame: true,
                  onShutter: (value) {
                    if (mounted && lot.id == lotId) {
                      setState(() => shutter = value);
                    }
                  },
                ))
            : null;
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
                          backgroundColor: colors.primary,
                          foregroundColor: colors.onPrimary,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed:
                            reading || shutter == null ? null : capture,
                        icon: Icon(
                          autoScan
                              ? Icons.center_focus_strong_rounded
                              : Icons.photo_camera_rounded,
                        ),
                        label: Text(
                          reading
                              ? 'Đang xử lý…'
                              : autoScan
                              ? 'Chụp ngay (AI đang tự quét)'
                              : 'Chụp biển số',
                          style: const TextStyle(
                            fontSize: 15,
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
                tooltip: 'Báo cáo sự cố AI',
                onPressed:
                    reading
                        ? null
                        : () => Navigator.pushNamed(
                          context,
                          '/staff/incidents',
                          arguments: lotId,
                        ),
                icon: const Icon(Icons.report_problem_outlined),
              ),
              if (widget.onToggleTheme != null)
                IconButton(
                  tooltip:
                      dark
                          ? 'Chuyển sang giao diện sáng'
                          : 'Chuyển sang giao diện tối',
                  onPressed: widget.onToggleTheme,
                  icon: Icon(
                    dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                  ),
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
            Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Txt(
                  '${lot.spaces} chỗ trống',
                  color: lot.spaces > 0 ? ParkColors.green : colors.error,
                  weight: FontWeight.w600,
                ),
                Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilterChip(
                      selected: autoScan,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(
                        autoScan
                            ? Icons.auto_mode_rounded
                            : Icons.photo_camera_outlined,
                        size: 15,
                      ),
                      label: Text(
                        autoScan ? 'Quét tự động' : 'Chụp tay',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      onSelected:
                          reading
                              ? null
                              : (v) {
                                setState(() {
                                  autoScan = v;
                                  _autoHint = null;
                                });
                              },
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
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      camera ?? const SizedBox.expand(),
                      if (autoScan)
                        Positioned(
                          left: 12,
                          top: 12,
                          right: 12,
                          child: IgnorePointer(
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color:
                                      _autoHint != null
                                          ? const Color(0xE6059669)
                                          : const Color(0xB80A1628),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _autoHint != null
                                          ? Icons.verified_rounded
                                          : Icons.radar_rounded,
                                      size: 15,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        _autoHint ?? 'AI đang quét biển số…',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Semantics(
              liveRegion: true,
              child: Txt(
                reading
                    ? 'Đang đọc biển số…'
                    : autoScan
                    ? (_autoHint ??
                        'AI tự tìm vị trí biển số trên toàn khung hình & tự chụp.')
                    : 'Đưa biển số vào camera rồi nhấn chụp.',
                align: TextAlign.center,
                weight: FontWeight.w600,
                color: reading || autoScan ? ParkColors.blue : ParkColors.ink,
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
