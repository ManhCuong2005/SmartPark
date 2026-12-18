import 'package:flutter/material.dart';
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';
import 'booking_history_data.dart';
import 'ticket_pass.dart';

class TicketHistoryScreen extends StatefulWidget {
  const TicketHistoryScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  State<TicketHistoryScreen> createState() => _TicketHistoryScreenState();
}

class _TicketHistoryScreenState extends State<TicketHistoryScreen> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  bool _current = true;
  String _filter = 'all';
  ParkingSnapshot? _cachedSnapshot;
  String? _cachedUserId;
  BookingHistoryData? _cachedData;

  BookingHistoryData _historyData(ParkController repo) {
    if (_cachedData != null &&
        identical(_cachedSnapshot, repo.snapshot) &&
        _cachedUserId == repo.userId) {
      return _cachedData!;
    }
    _cachedSnapshot = repo.snapshot;
    _cachedUserId = repo.userId;
    return _cachedData = BookingHistoryData.fromSnapshot(
      repo.snapshot,
      repo.userId,
    );
  }
  static const _filters = {
    'all': 'Tất cả',
    'completed': 'Hoàn thành',
    'cancelled': 'Đã hủy',
    'expired': 'Hết hạn',
  };

  void _selectTab(bool current) {
    if (_current == current) return;
    FocusScope.of(context).unfocus();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _search.clear();
    setState(() {
      _current = current;
      _filter = 'all';
    });
  }

  void _open(HistoryBooking booking) {
    widget.repository.update(
      () => widget.repository.selectedBookingId = booking.id,
    );
    Navigator.pushNamed(context, '/tickets/detail');
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _tabs(int count) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PinnedHeaderSliver(
      child: ColoredBox(
        color: theme.scaffoldBackgroundColor,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
          child: Material(
            color: colors.surface,
            borderRadius: BorderRadius.circular(15),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  for (final current in [true, false])
                    Expanded(
                      child: Semantics(
                        selected: _current == current,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            backgroundColor:
                                _current == current
                                    ? ParkColors.blue
                                    : Colors.transparent,
                            foregroundColor:
                                _current == current
                                    ? Colors.white
                                    : colors.onSurfaceVariant,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                            ),
                            minimumSize: const Size(0, 44),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => _selectTab(current),
                          child: Text(
                            !current
                                ? 'Lịch sử'
                                : count > 1
                                ? 'Hiện tại ($count)'
                                : 'Hiện tại',
                            style: const TextStyle(fontWeight: FontWeight.w600),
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
    );
  }

  Widget _archiveTools(List<HistoryBooking> history) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('history-search'),
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                filled: true,
                fillColor: colors.surface,
                hintText: 'Tên bãi, biển số hoặc ngày',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon:
                    _search.text.isEmpty
                        ? null
                        : IconButton(
                          tooltip: 'Xóa tìm kiếm',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => setState(_search.clear),
                        ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final option in _filters.entries)
                  if (option.key == 'all' ||
                      option.key == _filter ||
                      history.any((b) => b.status == option.key))
                    ChoiceChip(
                      label: Text(option.value),
                      selected: _filter == option.key,
                      showCheckmark: false,
                      selectedColor: colors.primary,
                      backgroundColor: colors.surface,
                      side: BorderSide(
                        color:
                            _filter == option.key
                                ? colors.primary
                                : theme.dividerColor,
                      ),
                      labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color:
                            _filter == option.key
                                ? colors.onPrimary
                                : colors.onSurface,
                      ),
                      onSelected: (_) => setState(() => _filter = option.key),
                    ),
                if (_search.text.trim().isNotEmpty || _filter != 'all')
                  ActionChip(
                    avatar: const Icon(Icons.filter_alt_off_outlined, size: 16),
                    label: const Text('Xóa bộ lọc'),
                    onPressed: () {
                      _search.clear();
                      setState(() => _filter = 'all');
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = widget.repository;
    final data = _historyData(repo);
    final colors = Theme.of(context).colorScheme;
    final query = _search.text.trim().toLowerCase();
    final plate = query.replaceAll(RegExp(r'[.\s-]'), '');
    final ended =
        _current
            ? data.ended.where((b) => b.status == 'completed').take(2).toList()
            : data.ended.where((b) {
              if (_filter != 'all' && b.status != _filter) return false;
              return query.isEmpty ||
                  b.lotName.toLowerCase().contains(query) ||
                  b.dateLabel.contains(query) ||
                  (plate.isNotEmpty && b.plate.toLowerCase().contains(plate));
            }).toList();
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: repo.refresh,
                    child: CustomScrollView(
                      key: const PageStorageKey('booking-history-scroll'),
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      slivers: [
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(18, 10, 10, 4),
                            child: Row(
                              children: [
                                const DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: ParkColors.blue,
                                    borderRadius: BorderRadius.all(
                                      Radius.circular(11),
                                    ),
                                  ),
                                  child: Padding(
                                    padding: EdgeInsets.all(7),
                                    child: Icon(
                                      Icons.confirmation_number_outlined,
                                      color: Colors.white,
                                      size: 21,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                const Expanded(
                                  child: Txt(
                                    'Vé của tôi',
                                    size: 22,
                                    weight: FontWeight.w700,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Làm mới vé',
                                  icon: const Icon(Icons.refresh_rounded),
                                  onPressed: repo.refresh,
                                ),
                              ],
                            ),
                          ),
                        ),
                        _tabs(data.active.length),
                        if (_current) ...[
                          if (data.active.isEmpty)
                            SliverToBoxAdapter(
                              child: _EmptyTickets(
                                title: 'Chưa có vé đang hoạt động',
                                message:
                                    'Chọn bãi trên bản đồ để đặt chỗ cho xe của bạn.',
                                action: FilledButton.icon(
                                  onPressed:
                                      () => Navigator.pushNamed(
                                        context,
                                        '/parking/map',
                                      ),
                                  icon: const Icon(
                                    Icons.map_outlined,
                                    size: 19,
                                  ),
                                  label: const Text('Tìm bãi đỗ'),
                                ),
                              ),
                            ),
                          SliverList.builder(
                            itemCount: data.active.length,
                            itemBuilder: (_, i) {
                              final b = data.active[i];
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  18,
                                  0,
                                  18,
                                  12,
                                ),
                                child: TicketPass(
                                  key: ValueKey('history-active-${b.id}'),
                                  lotName: b.lotName,
                                  plate: b.plate,
                                  status: b.status,
                                  startsAt: b.startsAt,
                                  endsAt: b.endsAt,
                                  checkedInAt: b.checkedInAt,
                                  checkedOutAt: b.checkedOutAt,
                                  onTap: () => _open(b),
                                  footer: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Txt(
                                              b.priceCaption,
                                              size: 12,
                                              color: ParkColors.muted,
                                            ),
                                            Txt(
                                              money(b.amount),
                                              size: 17,
                                              weight: FontWeight.w700,
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      const Txt(
                                        'Xem vé',
                                        color: ParkColors.blue,
                                        weight: FontWeight.w700,
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: colors.primary,
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                          if (ended.isNotEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  18,
                                  0,
                                  10,
                                  4,
                                ),
                                child: Row(
                                  children: [
                                    const Expanded(
                                      child: Txt(
                                        'Gần đây',
                                        size: 19,
                                        weight: FontWeight.w700,
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () => _selectTab(false),
                                      child: const Text('Xem tất cả'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ] else ...[
                          if (data.ended.isNotEmpty) _archiveTools(data.ended),
                          if (ended.isEmpty)
                            SliverToBoxAdapter(
                              child: _EmptyTickets(
                                title:
                                    data.ended.isEmpty
                                        ? 'Chưa có lịch sử gửi xe'
                                        : 'Không tìm thấy vé phù hợp',
                                message:
                                    data.ended.isEmpty
                                        ? 'Vé đã hoàn thành, đã hủy hoặc hết hạn sẽ xuất hiện ở đây.'
                                        : 'Thử tên bãi, biển số khác hoặc đổi bộ lọc.',
                              ),
                            ),
                        ],
                        SliverList.builder(
                          itemCount: ended.length,
                          itemBuilder: (_, i) {
                            final b = ended[i];
                            final date = b.sortTime;
                            final month =
                                !_current &&
                                (i == 0 ||
                                    !DateUtils.isSameMonth(
                                      date,
                                      ended[i - 1].sortTime,
                                    ));
                            return Padding(
                              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (month)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 12,
                                      ),
                                      child: Txt(
                                        'Tháng ${date.month}/${date.year}',
                                        weight: FontWeight.w600,
                                        color: ParkColors.muted,
                                      ),
                                    ),
                                  _Receipt(booking: b, onTap: () => _open(b)),
                                ],
                              ),
                            );
                          },
                        ),
                        const SliverToBoxAdapter(child: SizedBox(height: 12)),
                      ],
                    ),
                  ),
                ),
                const ParkBottomNav(active: 2),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Receipt extends StatelessWidget {
  const _Receipt({required this.booking, required this.onTap});
  final HistoryBooking booking;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final b = booking;
    final colors = Theme.of(context).colorScheme;
    return ParkCard(
      key: ValueKey('history-ended-${b.id}'),
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Icon(
                b.motorcycle
                    ? Icons.two_wheeler_rounded
                    : Icons.directions_car_outlined,
                semanticLabel: b.motorcycle ? 'Xe máy' : 'Ô tô',
                color: colors.primary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Txt(b.lotName, size: 16, weight: FontWeight.w700),
                const SizedBox(height: 4),
                Txt(
                  '${b.plate} · ${b.dateLabel}',
                  size: 12,
                  color: ParkColors.muted,
                ),
                const SizedBox(height: 6),
                if (b.isExpired || b.isCancelled)
                  Txt(
                    b.isExpired
                        ? 'Hết hạn · Chưa sử dụng'
                        : b.prepaid
                        ? 'Đã hủy · Đã hoàn tiền'
                        : 'Đã hủy · Không thu phí',
                    color: ParkColors.muted,
                    size: 13,
                  )
                else
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Txt(
                        money(b.amount),
                        weight: FontWeight.w700,
                        color: ParkColors.blue,
                      ),
                      Txt(b.durationLabel, size: 12, color: ParkColors.muted),
                    ],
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
    );
  }
}

class _EmptyTickets extends StatelessWidget {
  const _EmptyTickets({
    required this.title,
    required this.message,
    this.action,
  });
  final String title, message;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
    child: ParkCard(
      child: Column(
        children: [
          Icon(
            Icons.confirmation_number_outlined,
            color: Theme.of(context).colorScheme.primary,
            size: 40,
          ),
          const SizedBox(height: 14),
          Txt(
            title,
            size: 17,
            weight: FontWeight.w700,
            align: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Txt(message, color: ParkColors.muted, align: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 18), action!],
        ],
      ),
    ),
  );
}
