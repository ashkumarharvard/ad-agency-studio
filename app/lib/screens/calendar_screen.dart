import 'package:material_ui/material_ui.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:trailbase/trailbase.dart';

import '../state/app_state.dart';
import '../widgets/common.dart';
import 'schedule_dialog.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalData {
  final List<Rec> schedules, contents, accounts;
  _CalData(this.schedules, this.contents, this.accounts);
}

class _CalendarScreenState extends State<CalendarScreen> {
  late Future<_CalData> _f = _load();
  DateTime _focused = DateTime.now();
  DateTime _selected = DateTime.now();

  Future<_CalData> _load() async {
    final s = AppScope.read(context);
    final r = await Future.wait([
      s.listAll(
        'schedules',
        filters: s.agencyFilter(),
        order: ['scheduled_at'],
      ),
      s.listAll('contents', filters: s.agencyFilter()),
      s.listAll('social_accounts_view', filters: s.agencyFilter()),
    ]);
    return _CalData(r[0], r[1], r[2]);
  }

  void _reload() => setState(() => _f = _load());

  /// Queues a post for the publishing job, which runs every minute in TrailBase.
  Future<void> _publishNow(Rec item) async {
    final s = AppScope.read(context);
    if (await guard(
      context,
      () => s.api('schedules').update(RecordId.integer(item['id']), {
        'status': 'scheduled',
        'scheduled_at': toEpoch(DateTime.now()),
        'error': null,
      }),
      success: 'Queued. It is posted within a minute.',
    )) {
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return PageScaffold(
      title: 'Posting calendar',
      actions: [
        const Padding(
          padding: EdgeInsets.only(right: 12),
          child: Tooltip(
            message: 'TrailBase posts due items automatically every minute, even when nobody has the app open.',
            child: Icon(Icons.schedule_send_outlined),
          ),
        ),
        IconButton(
          tooltip: 'Reload',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
        FilledButton.icon(
          onPressed: () async {
            if (await showScheduleDialog(context, day: _selected)) _reload();
          },
          icon: const Icon(Icons.add),
          label: const Text('Schedule post'),
        ),
      ],
      child: FutureView<_CalData>(
        future: _f,
        onRetry: _reload,
        builder: (context, d) {
          List<Rec> eventsFor(DateTime day) => d.schedules
              .where((x) => isSameDay(fromEpoch(x['scheduled_at']), day))
              .toList();
          final dayItems = eventsFor(_selected);
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: TableCalendar<Rec>(
                  firstDay: DateTime(2020),
                  lastDay: DateTime(2035),
                  focusedDay: _focused,
                  selectedDayPredicate: (day) => isSameDay(day, _selected),
                  eventLoader: eventsFor,
                  availableCalendarFormats: const {
                    CalendarFormat.month: 'Month',
                  },
                  onDaySelected: (sel, foc) => setState(() {
                    _selected = sel;
                    _focused = foc;
                  }),
                  onPageChanged: (foc) => _focused = foc,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Posts on ${fmtDate(toEpoch(_selected))}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (dayItems.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Nothing scheduled.'),
                ),
              for (final x in dayItems)
                Builder(
                  builder: (context) {
                    final c = d.contents
                        .where((c) => c['id'] == x['content_id'])
                        .firstOrNull;
                    final a = d.accounts
                        .where((a) => a['id'] == x['social_account_id'])
                        .firstOrNull;
                    final canEdit = s.isManager || x['created_by'] == s.userId;
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          platformIcons[a?['platform']] ?? Icons.share,
                        ),
                        title: Text(
                          '${TimeOfDay.fromDateTime(fromEpoch(x['scheduled_at'])).format(context)} · '
                          '${a?['platform'] ?? '?'} · ${a?['account_name'] ?? ''}',
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${c?['kind'] ?? ''}: ${c?['prompt'] ?? 'deleted'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if ('${x['caption']}'.isNotEmpty)
                              Text('Caption: ${x['caption']}'),
                            if (x['error'] != null)
                              Text(
                                '${x['error']}',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                          ],
                        ),
                        trailing: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            StatusChip('${x['status']}'),
                            if (canEdit &&
                                [
                                  'scheduled',
                                  'failed',
                                  'cancelled',
                                ].contains(x['status']))
                              IconButton(
                                tooltip: x['status'] == 'failed'
                                    ? 'Retry now'
                                    : 'Publish now',
                                icon: const Icon(Icons.send),
                                onPressed: () => _publishNow(x),
                              ),
                            if (canEdit && x['status'] == 'scheduled')
                              IconButton(
                                tooltip: 'Cancel post',
                                icon: const Icon(Icons.cancel_outlined),
                                onPressed: () async {
                                  if (await guard(
                                    context,
                                    () => s.api('schedules').update(
                                      RecordId.integer(x['id']),
                                      {'status': 'cancelled'},
                                    ),
                                  )) {
                                    _reload();
                                  }
                                },
                              ),
                            if (canEdit)
                              IconButton(
                                tooltip: 'Delete',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () async {
                                  if (await guard(
                                    context,
                                    () => s
                                        .api('schedules')
                                        .delete(RecordId.integer(x['id'])),
                                  )) {
                                    _reload();
                                  }
                                },
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
            ],
          );
        },
      ),
    );
  }
}
