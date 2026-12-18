import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../../core/format/vi_date_format.dart';
import '../../../domain/parking_rules.dart';
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';
import '../../../shared/widgets/plate_input.dart';

const reportStatuses = {
  'open': 'Mới gửi',
  'move_requested': 'Đã yêu cầu di chuyển',
  'assigned': 'Đã giao nhân viên',
  'in_progress': 'Đang xử lý',
  'resolved': 'Đã giải quyết',
  'rejected': 'Đã từ chối',
};

class ParkingReportsScreen extends StatefulWidget {
  const ParkingReportsScreen({super.key, required this.repository});
  final ParkController repository;
  @override
  State<ParkingReportsScreen> createState() => _ParkingReportsScreenState();
}

class _ParkingReportsScreenState extends State<ParkingReportsScreen> {
  final plate = TextEditingController(), description = TextEditingController();
  String operationId = const Uuid().v4(), reportId = const Uuid().v4();
  Json? submitted;
  @override
  void dispose() {
    plate.dispose();
    description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = widget.repository;
    final lots = repo.lots;
    final reports = repo.snapshot.rows('reports');
    final lotNames = {for (final lot in lots) lot.id: lot.name};
    final selected = repo.lot.id;
    final events = <Object?, List<Json>>{};
    for (final event in repo.snapshot.rows('report_events')) {
      (events[event['report_id']] ??= []).add(event);
    }
    return ParkPage(
      child: Column(
        children: [
          PageHeading(
            repo.canStaff ? 'Báo cáo được phân công' : 'Báo cáo đỗ sai',
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!repo.canStaff) ...[
                  ParkCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.location_on_outlined,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Txt(
                                'Bãi đỗ',
                                size: 13,
                                color: ParkColors.muted,
                              ),
                              DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  isExpanded: true,
                                  itemHeight: null,
                                  hint: const Text('Chọn bãi đỗ'),
                                  value:
                                      lotNames.containsKey(selected)
                                          ? selected
                                          : null,
                                  items: [
                                    for (final l in lots)
                                      DropdownMenuItem(
                                        value: l.id,
                                        child: Txt(
                                          l.name,
                                          weight: FontWeight.w700,
                                          size: 16,
                                        ),
                                      ),
                                  ],
                                  onChanged:
                                      (id) => repo.update(
                                        () =>
                                            repo.lot = repo.lots.firstWhere(
                                              (l) => l.id == id,
                                            ),
                                      ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  ParkCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        PlateInput(
                          controller: plate,
                          capture: repo.recognizePlate,
                        ),
                        const SizedBox(height: 18),
                        TextField(
                          controller: description,
                          maxLength: 1000,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            labelText: 'Mô tả đỗ sai',
                            hintText: 'Vị trí và tình trạng xe',
                            hintMaxLines: 2,
                            alignLabelWithHint: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  AsyncParkButton(
                    'Xác nhận biển số và gửi báo cáo',
                    action: () async {
                      final actor = repo.userId, lotId = repo.lot.id;
                      final normalized = normalizePlate(plate.text);
                      if (!isValidPlate(normalized) ||
                          description.text.trim().isEmpty) {
                        throw const ParkFailure(
                          'Kiểm tra biển số và nhập mô tả.',
                        );
                      }
                      if (!await confirmAction(
                        context,
                        'Gửi báo cáo xe $normalized tại ${repo.lot.name}?',
                      )) {
                        return;
                      }
                      if (repo.userId != actor || repo.lot.id != lotId) {
                        throw const ParkFailure(
                          'Tài khoản hoặc bãi đã thay đổi. Hãy gửi lại báo cáo.',
                        );
                      }
                      final payload = <String, dynamic>{
                        'id': reportId,
                        'lot_id': repo.lot.id,
                        'plate': normalized,
                        'description': description.text.trim(),
                      };
                      if (submitted != null &&
                          payload.entries.any(
                            (e) => submitted![e.key] != e.value,
                          )) {
                        operationId = const Uuid().v4();
                        reportId = const Uuid().v4();
                        payload['id'] = reportId;
                      }
                      submitted = payload;
                      await repo.backend.execute(
                        operationId,
                        'report.create',
                        payload,
                      );
                      if (!mounted || repo.userId != actor) {
                        return;
                      }
                      operationId = const Uuid().v4();
                      reportId = const Uuid().v4();
                      submitted = null;
                      plate.clear();
                      description.clear();
                      await repo.refresh();
                    },
                  ),
                  const SizedBox(height: 20),
                  const Txt(
                    'Báo cáo đã gửi',
                    size: 17,
                    weight: FontWeight.w700,
                  ),
                  const SizedBox(height: 12),
                ],
                for (final r in reports)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: ParkCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 12,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Txt(
                                r['plate'] as String,
                                size: 18,
                                weight: FontWeight.w700,
                              ),
                              Txt(
                                reportStatuses[r['status']] ??
                                    r['status'] as String,
                                color: switch (r['status']) {
                                  'resolved' => ParkColors.green,
                                  'rejected' =>
                                    Theme.of(context).colorScheme.error,
                                  _ => ParkColors.blue,
                                },
                                size: 13,
                                weight: FontWeight.w600,
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Txt(
                            lotNames[r['lot_id']] ?? '',
                            color: ParkColors.muted,
                            size: 13,
                          ),
                          const Divider(height: 24),
                          Txt(r['description'] as String),
                          for (final e in events[r['id']] ?? const <Json>[])
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                reportStatuses[e['status']] ??
                                    e['status'] as String,
                              ),
                              subtitle: Text(
                                '${formatViIsoDateTime(e['created_at'])} · ${e['note'] ?? ''}',
                              ),
                            ),
                          if (repo.canStaff &&
                              r['assigned_to'] == repo.userId &&
                              ['assigned', 'in_progress'].contains(r['status']))
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final status in [
                                  'in_progress',
                                  'resolved',
                                ])
                                  AsyncParkButton(
                                    reportStatuses[status]!,
                                    action: () async {
                                      await repo.backend.execute(
                                        const Uuid().v4(),
                                        'report.progress',
                                        {
                                          'report_id': r['id'],
                                          'expected_version': r['version'],
                                          'status': status,
                                        },
                                      );
                                      await repo.refresh();
                                    },
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                if (reports.isEmpty)
                  const Txt('Chưa có báo cáo.', color: ParkColors.muted),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
