import 'package:material_ui/material_ui.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:trailbase/trailbase.dart';

import '../services/social_publisher.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';
import '../widgets/media_view.dart';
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
  bool _publishing = false;

  Future<_CalData> _load() async {
    final s = AppScope.read(context);
    final r = await Future.wait([
      s.listAll('schedules', filters: s.agencyFilter(), order: ['scheduled_at']),
      s.listAll('contents', filters: s.agencyFilter()),
      s.listAll('social_accounts_view', filters: s.agencyFilter()),
    ]);
    return _CalData(r[0], r[1], r[2]);
  }

  void _reload() => setState(() => _f = _load());

  Future<void> _publish(List<Rec> items, _CalData d) async {
    final s = AppScope.read(context);
    final publisher = SocialPublisher();
    setState(() => _publishing = true);
    var ok = 0, failed = 0;
    try {
      final accounts = {
        for (final a in await s.listAll('social_accounts',
            filters: s.agencyFilter()))
          a['id'] as int: a
      };
      for (final item in items) {
        final content =
            d.contents.where((c) => c['id'] == item['content_id']).firstOrNull;
        final account = accounts[item['social_account_id']];
        Map<String, dynamic> update;
        try {
          if (content == null || account == null) {
            throw const PublishException('Content or account no longer exists');
          }
          final media = content['file'] == null
              ? null
              : await loadContentBytes(s, content);
          final postId = await publisher.publish(
              account: account,
              content: content,
              caption: '${item['caption']}',
              media: media);
          update = {'status': 'posted', 'external_post_id': postId, 'error': null};
          ok++;
        } catch (e) {
          update = {'status': 'failed', 'error': errorText(e)};
          failed++;
        }
        await s.api('schedules').update(RecordId.integer(item['id']), update);
      }
      if (mounted) showInfo(context, 'Published $ok, failed $failed');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _publishing = false);
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return PageScaffold(
      title: 'Posting calendar',
      actions: [
        if (s.isManager)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FutureBuilder<_CalData>(
              future: _f,
              builder: (context, snap) {
                final now = toEpoch(DateTime.now());
                final due = snap.data?.schedules
                        .where((x) =>
                            x['status'] == 'scheduled' &&
                            (x['scheduled_at'] as int) <= now)
                        .toList() ??
                    [];
                return OutlinedButton.icon(
                  onPressed: due.isEmpty || _publishing
                      ? null
                      : () => _publish(due, snap.data!),
                  icon: const Icon(Icons.send),
                  label: Text('Publish due posts (${due.length})'),
                );
              },
            ),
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
          return ListView(padding: const EdgeInsets.all(16), children: [
            Card(
              child: TableCalendar<Rec>(
                firstDay: DateTime(2020),
                lastDay: DateTime(2035),
                focusedDay: _focused,
                selectedDayPredicate: (day) => isSameDay(day, _selected),
                eventLoader: eventsFor,
                availableCalendarFormats: const {CalendarFormat.month: 'Month'},
                onDaySelected: (sel, foc) => setState(() {
                  _selected = sel;
                  _focused = foc;
                }),
                onPageChanged: (foc) => _focused = foc,
              ),
            ),
            const SizedBox(height: 16),
            Text('Posts on ${fmtDate(toEpoch(_selected))}',
                style: Theme.of(context).textTheme.titleMedium),
            if (dayItems.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Nothing scheduled.'),
              ),
            for (final x in dayItems)
              Builder(builder: (context) {
                final c = d.contents
                    .where((c) => c['id'] == x['content_id'])
                    .firstOrNull;
                final a = d.accounts
                    .where((a) => a['id'] == x['social_account_id'])
                    .firstOrNull;
                final canEdit = s.isManager || x['created_by'] == s.userId;
                return Card(
                  child: ListTile(
                    leading: Icon(platformIcons[a?['platform']] ?? Icons.share),
                    title: Text(
                        '${TimeOfDay.fromDateTime(fromEpoch(x['scheduled_at'])).format(context)} · '
                        '${a?['platform'] ?? '?'} · ${a?['account_name'] ?? ''}'),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${c?['kind'] ?? ''}: ${c?['prompt'] ?? 'deleted'}',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        if ('${x['caption']}'.isNotEmpty)
                          Text('Caption: ${x['caption']}'),
                        if (x['error'] != null)
                          Text('${x['error']}',
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.error)),
                      ],
                    ),
                    trailing: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        StatusChip('${x['status']}'),
                        if (s.isManager && x['status'] != 'posted')
                          IconButton(
                            tooltip: 'Publish now',
                            icon: const Icon(Icons.send),
                            onPressed:
                                _publishing ? null : () => _publish([x], d),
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
                                      {'status': 'cancelled'}))) {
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
                                      .delete(RecordId.integer(x['id'])))) {
                                _reload();
                              }
                            },
                          ),
                      ],
                    ),
                  ),
                );
              }),
          ]);
        },
      ),
    );
  }
}
