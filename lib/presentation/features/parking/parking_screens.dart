export 'map_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../tickets/booking_history_data.dart';
import '../../../shared/widgets/parking_banner.dart';
import 'smart_parking_ai_card.dart';

Widget _filters(int selected, ValueChanged<int> onSelect) => Row(
  children: [
    for (var i = 0; i < 3; i++) ...[
      if (i != 0) const SizedBox(width: 8),
      Expanded(
        child: Semantics(
          selected: selected == i,
          child: Pill(
            ['Tất cả', 'Giá tốt', 'Còn chỗ'][i],
            selected: selected == i,
            onTap: () => onSelect(i),
          ),
        ),
      ),
    ],
  ],
);

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.repository, this.onOpenChat});
  final ParkController repository;
  final VoidCallback? onOpenChat;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int filter = 0;

  @override
  Widget build(BuildContext context) {
    final repo = widget.repository;
    final lots = repo.lots;
    if (filter == 1) lots.sort((a, b) => a.hourlyRate.compareTo(b.hourlyRate));
    if (filter == 2) lots.removeWhere((l) => l.spaces == 0);
    final ticket =
        BookingHistoryData.fromSnapshot(
          repo.snapshot,
          repo.userId,
          activeOnly: true,
        ).active.firstOrNull;
    final colors = Theme.of(context).colorScheme;
    final unread = repo.notifications.any((n) => n['read'] != true);
    final name = repo.name.trim();
    void open(String route) => Navigator.pushNamed(context, route);
    return ParkPage(
      bottom: const ParkBottomNav(active: 0),
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const DecoratedBox(
                decoration: BoxDecoration(
                  color: ParkColors.blue,
                  borderRadius: BorderRadius.all(Radius.circular(11)),
                ),
                child: Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(
                    Icons.local_parking_rounded,
                    color: Colors.white,
                    size: 23,
                  ),
                ),
              ),
              const SizedBox(width: 9),
              const Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Txt('SmartPark', size: 22, weight: FontWeight.w800),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Thông báo',
                onPressed: () => open('/notifications'),
                icon: Badge(
                  isLabelVisible: unread,
                  child: const Icon(Icons.notifications_none_rounded, size: 26),
                ),
              ),
              IconButton(
                tooltip: 'Tài khoản',
                onPressed: () => open('/profile'),
                icon: CircleAvatar(
                  radius: 18,
                  backgroundColor: colors.primaryContainer,
                  child:
                      name.isEmpty
                          ? const Icon(Icons.person_outline)
                          : Text(
                            name.characters.first.toUpperCase(),
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _MapBanner(onOpen: () => open('/parking/map')),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _shortcut(
                'Tìm kiếm',
                Icons.search_rounded,
                colors.primary,
                () => open('/parking/list'),
              ),
              _shortcut(
                'Xe của tôi',
                Icons.directions_car_outlined,
                colors.tertiary,
                () => open('/vehicles'),
              ),
              _shortcut(
                'Ví của tôi',
                Icons.account_balance_wallet_outlined,
                colors.brightness == Brightness.dark
                    ? const Color(0xFF60DFC0)
                    : const Color(0xFF007963),
                () => open('/wallet'),
              ),
              if (widget.onOpenChat != null)
                _shortcut(
                  'Trợ lý',
                  Icons.forum_outlined,
                  colors.brightness == Brightness.dark
                      ? const Color(0xFFFFB77A)
                      : const Color(0xFFB45309),
                  widget.onOpenChat!,
                ),
            ],
          ),
          if (ticket != null)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: ParkCard(
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                onTap: () {
                  repo.update(() => repo.selectedBookingId = ticket.id);
                  open('/tickets/detail');
                },
                child: Row(
                  children: [
                    Icon(
                      Icons.confirmation_number_outlined,
                      color: colors.primary,
                      size: 26,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Txt(
                            '${ticket.status == 'parked' ? 'Đang gửi xe' : 'Đã đặt'} · ${ticket.lotName}',
                            weight: FontWeight.w700,
                          ),
                          const SizedBox(height: 4),
                          Txt(
                            ticket.timeLabel,
                            size: 12,
                            color: ParkColors.muted,
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 14),
          SmartParkingAiCard(
            repository: repo,
            onOpenChat: widget.onOpenChat,
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Expanded(
                child: Txt('Bãi đỗ đề xuất', size: 19, weight: FontWeight.w700),
              ),
              TextButton(
                onPressed: () => open('/parking/list'),
                child: const Text('Xem tất cả'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          _filters(filter, (value) => setState(() => filter = value)),
          const SizedBox(height: 14),
          if (lots.isEmpty)
            const Txt('Chưa có bãi đỗ phù hợp.', color: ParkColors.muted),
          for (final lot in lots.take(2))
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ParkingCard(
                lot: lot,
                onTap: () {
                  repo.update(() => repo.lot = lot);
                  open('/parking/detail');
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _shortcut(
    String label,
    IconData icon,
    Color color,
    VoidCallback onTap,
  ) => Expanded(
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: color.withValues(alpha: .11),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Icon(icon, color: color),
              ),
            ),
            const SizedBox(height: 7),
            Txt(
              label,
              weight: FontWeight.w600,
              size: 12,
              align: TextAlign.center,
            ),
          ],
        ),
      ),
    ),
  );
}

class _ParkingArt extends StatelessWidget {
  const _ParkingArt();
  @override
  Widget build(BuildContext context) {
    final scroll = Scrollable.of(context).position;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final art = RepaintBoundary(
      child: SvgPicture.asset(
        'assets/figma/home_parking.svg',
        fit: BoxFit.fill,
        excludeFromSemantics: true,
      ),
    );

    if (reduceMotion) return art;
    return AnimatedBuilder(
      animation: scroll,
      child: art,
      builder:
          (_, child) => Transform.scale(
            scale: 1 + .04 * (scroll.pixels / 180).clamp(0.0, 1.0),
            child: child,
          ),
    );
  }
}

class _MapBanner extends StatelessWidget {
  const _MapBanner({required this.onOpen});
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: AspectRatio(
        aspectRatio: 2,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const _ParkingArt(),
            Positioned.fill(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onOpen,
                  child: FractionallySizedBox(
                    widthFactor: .55,
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 18),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Txt(
                              'Bạn muốn đỗ xe\nở đâu hôm nay?',
                              size: 27,
                              height: 1.22,
                              weight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 18),
                          const FractionallySizedBox(
                            widthFactor: .83,
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              alignment: Alignment.centerLeft,
                              fit: BoxFit.scaleDown,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.all(
                                    Radius.circular(12),
                                  ),
                                ),
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 15,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.map_outlined,
                                        color: ParkColors.blue,
                                        size: 19,
                                      ),
                                      SizedBox(width: 8),
                                      Text(
                                        'Mở bản đồ',
                                        style: TextStyle(
                                          color: ParkColors.blue,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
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
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ParkingCard extends StatelessWidget {
  const ParkingCard({super.key, required this.lot, required this.onTap});
  final ParkingLot lot;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ParkCard(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                Txt(lot.name, size: 17, weight: FontWeight.w700),
                Txt(
                  '${lot.spaces} chỗ trống',
                  color: lot.spaces > 0 ? ParkColors.green : colors.error,
                  weight: FontWeight.w600,
                  size: 12,
                ),
              ],
            ),
          ),
          const SizedBox(height: 5),
          Txt(lot.area, size: 13, color: ParkColors.muted),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  children: [
                    _rate(
                      context,
                      Icons.directions_car_outlined,
                      'Ô tô',
                      lot.hourlyRate,
                    ),
                    _rate(
                      context,
                      Icons.two_wheeler_rounded,
                      'Xe máy',
                      lot.motorcycleRate,
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: colors.onSurfaceVariant,
                size: 20,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _rate(BuildContext context, IconData icon, String label, int amount) =>
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 18,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            semanticLabel: label,
          ),
          const SizedBox(width: 5),
          Txt('${money(amount)}/h', size: 13, weight: FontWeight.w600),
        ],
      );
}

class ParkingListScreen extends StatefulWidget {
  const ParkingListScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  State<ParkingListScreen> createState() => _ParkingListScreenState();
}

class _ParkingListScreenState extends State<ParkingListScreen> {
  final _search = TextEditingController();
  String query = '';
  int filter = 0;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _resetFilters() {
    _search.clear();
    setState(() {
      query = '';
      filter = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final search = query.trim().toLowerCase();
    final hasFilters = search.isNotEmpty || filter != 0;
    final lots = widget.repository.lots;
    if (search.isNotEmpty) {
      lots.removeWhere(
        (l) => !'${l.name} ${l.area}'.toLowerCase().contains(search),
      );
    }
    if (filter == 1) lots.sort((a, b) => a.hourlyRate.compareTo(b.hourlyRate));
    if (filter == 2) lots.removeWhere((l) => l.spaces <= 0);
    return ParkPage(
      bottom: const ParkBottomNav(active: 1),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      itemCount: lots.length,
      itemBuilder: (context, index) {
        final lot = lots[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: ParkingCard(
            lot: lot,
            onTap: () {
              widget.repository.update(() => widget.repository.lot = lot);
              Navigator.pushNamed(context, '/parking/detail');
            },
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 16),
            Row(
              children: [
                const Expanded(
                  child: Txt('Tìm bãi đỗ', size: 24, weight: FontWeight.w700),
                ),
                TextButton.icon(
                  onPressed:
                      () => Navigator.pushReplacementNamed(
                        context,
                        '/parking/map',
                      ),
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Bản đồ'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SmartParkingAiCard(repository: widget.repository, compact: true),
            const SizedBox(height: 12),
            TextField(
              controller: _search,
              onChanged: (v) => setState(() => query = v),
              decoration: InputDecoration(
                hintText: 'Tìm theo tên hoặc khu vực',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon:
                    query.isEmpty
                        ? null
                        : IconButton(
                          tooltip: 'Xóa tìm kiếm',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _search.clear();
                            setState(() => query = '');
                          },
                        ),
              ),
            ),
            const SizedBox(height: 16),
            _filters(filter, (value) => setState(() => filter = value)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Txt(
                      lots.isEmpty
                          ? 'Không tìm thấy bãi đỗ. Hãy thử địa điểm khác.'
                          : '${lots.length} bãi đỗ phù hợp',
                      color: ParkColors.muted,
                    ),
                  ),
                  if (hasFilters)
                    TextButton.icon(
                      onPressed: _resetFilters,
                      icon: const Icon(Icons.filter_alt_off_outlined, size: 17),
                      label: const Text('Xóa bộ lọc'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void startParkingBooking(BuildContext context, ParkController repository) {
  final kinds = repository.bookingVehicleKinds;
  if (kinds.length == 1) {
    repository.selectBookingVehicleKind(kinds.single);
    Navigator.pushNamed(context, '/booking/time');
  } else {
    Navigator.pushNamed(context, '/booking/vehicle-type');
  }
}

class ParkingDetailScreen extends StatelessWidget {
  const ParkingDetailScreen({super.key, required this.repository});
  final ParkController repository;

  @override
  Widget build(BuildContext context) {
    final lot = repository.lot;
    final colors = Theme.of(context).colorScheme;
    return ParkPage(
      bottom: BottomAction(
        child: ParkButton(
          'Đặt chỗ đỗ xe',
          onPressed: () => startParkingBooking(context, repository),
        ),
      ),
      child: Column(
        children: [
          PageHeading(
            'Thông tin bãi đỗ',
            trailing: IconButton(
              tooltip: 'Lưu bãi đỗ',
              onPressed:
                  () => runAction(
                    context,
                    () => repository.toggleFavorite(lot.id),
                  ),
              icon: Icon(
                repository.isFavorite(lot.id)
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: colors.primary,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ParkCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AspectRatio(
                        aspectRatio: 2,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            const _ParkingArt(),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: FractionallySizedBox(
                                widthFactor: .52,
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 16),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Txt(
                                          'Hiện còn',
                                          size: 15,
                                          color: Colors.white,
                                          weight: FontWeight.w600,
                                        ),
                                        Txt(
                                          '${lot.spaces}',
                                          size: 42,
                                          weight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                        const Txt(
                                          'chỗ trống',
                                          size: 16,
                                          color: Colors.white,
                                          weight: FontWeight.w600,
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
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Txt(lot.name, size: 21, weight: FontWeight.w700),
                            const SizedBox(height: 6),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.location_on_outlined,
                                  color: colors.primary,
                                  size: 18,
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Txt(
                                    lot.area,
                                    color: ParkColors.muted,
                                    size: 13,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                const Txt('Giá gửi xe', size: 18, weight: FontWeight.w700),
                const SizedBox(height: 10),
                ParkCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: [
                      for (final car in [true, false]) ...[
                        if (!car) const Divider(height: 24),
                        Row(
                          children: [
                            VehicleIcon(car ? 'car' : 'motorcycle'),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  Txt(
                                    car ? 'Ô tô' : 'Xe máy',
                                    size: 16,
                                    weight: FontWeight.w600,
                                  ),
                                  Txt(
                                    '${money(car ? lot.hourlyRate : lot.motorcycleRate)}/giờ',
                                    size: 16,
                                    color:
                                        car
                                            ? ParkColors.blue
                                            : ParkColors.green,
                                    weight: FontWeight.w700,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                const Txt(
                  'Đặt trước bằng biển số xe. Chỗ trống sẽ được kiểm tra theo loại xe và thời gian bạn chọn.',
                  size: 13,
                  color: ParkColors.muted,
                  height: 1.45,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
