import 'package:material_ui/material_ui.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:trailbase/trailbase.dart';

import '../state/app_state.dart';
import '../widgets/adaptive.dart';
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

  /// Post shown in the detail pane on expanded windows.
  int? _postId;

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
  Future<bool> _publishNow(Rec item) async {
    final s = AppScope.read(context);
    final ok = await guard(
      context,
      () => s.api('schedules').update(RecordId.integer(item['id']), {
        'status': 'scheduled',
        'scheduled_at': toEpoch(DateTime.now()),
        'error': null,
      }),
      success: 'Queued. It is posted within a minute.',
    );
    if (ok) _reload();
    return ok;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return PageScaffold(
      title: 'Posting calendar',
      actions: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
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
          // Managers review every pending post; artists track their own.
          final waiting = d.schedules
              .where(
                (x) =>
                    x['approval'] == 'pending' &&
                    x['status'] == 'scheduled' &&
                    (s.isManager || x['created_by'] == s.userId),
              )
              .toList();
          final post = d.schedules.where((x) => x['id'] == _postId).firstOrNull;
          final margin = WindowSize.of(context).margin;
          return ListDetail(
            emptyHint: 'Select a post to preview it',
            detail: post == null
                ? null
                : _postDetail(
                    context,
                    d,
                    post,
                    inPane: true,
                    close: () => setState(() => _postId = null),
                  ),
            list: ListView(
              padding: EdgeInsets.fromLTRB(margin, 8, margin, margin),
              children: [
                if (waiting.isNotEmpty)
                  Card(
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    child: ExpansionTile(
                      initiallyExpanded: s.isManager,
                      leading: const Icon(Icons.pending_actions),
                      title: Text(
                        s.isManager
                            ? '${waiting.length} post${waiting.length == 1 ? '' : 's'} awaiting your approval'
                            : '${waiting.length} of your post${waiting.length == 1 ? '' : 's'} awaiting a manager\'s approval',
                      ),
                      children: [
                        for (final x in waiting)
                          _item(context, s, d, x, showDate: true),
                      ],
                    ),
                  ),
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
                for (final x in dayItems) _item(context, s, d, x),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<bool> _update(Rec x, Map<String, dynamic> data, String done) async {
    final s = AppScope.read(context);
    final ok = await guard(
      context,
      () => s.api('schedules').update(RecordId.integer(x['id']), data),
      success: done,
    );
    if (ok) _reload();
    return ok;
  }

  Future<bool> _review(Rec x, bool approve) async {
    final s = AppScope.read(context);
    final note = TextEditingController();
    final ok =
        approve ||
        await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: const Text('Reject post'),
                content: TextField(
                  controller: note,
                  autofocus: true,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Reason for the artist (optional)',
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('Reject'),
                  ),
                ],
              ),
            ) ==
            true;
    if (!ok || !mounted) return false;
    return _update(x, {
      'approval': approve ? 'approved' : 'rejected',
      'reviewed_by': s.userId,
      'review_note': note.text.trim().isEmpty ? null : note.text.trim(),
    }, approve ? 'Approved. It posts at its scheduled time.' : 'Rejected');
  }

  /// List-detail: the post opens beside the list on expanded windows, full-screen otherwise.
  void _open(_CalData d, Rec x) {
    if (WindowSize.of(context).twoPane) {
      setState(() => _postId = x['id']);
      return;
    }
    showDetailPage(
      context,
      title: 'Post preview',
      body: (ctx) => _postDetail(
        ctx,
        d,
        x,
        inPane: false,
        close: () => Navigator.pop(ctx),
      ),
    );
  }

  /// Preview of a post with every action the user may take on it.
  Widget _postDetail(
    BuildContext ctx,
    _CalData d,
    Rec x, {
    required bool inPane,
    required VoidCallback close,
  }) {
    final s = AppScope.read(context);
    final c = d.contents.where((c) => c['id'] == x['content_id']).firstOrNull;
    final a = d.accounts
        .where((a) => a['id'] == x['social_account_id'])
        .firstOrNull;
    final approval = '${x['approval'] ?? 'approved'}';
    // Once approved, only managers may change or remove a post.
    final canEdit =
        s.isManager || (x['created_by'] == s.userId && approval != 'approved');
    final open = !['publishing', 'posted'].contains(x['status']);
    final review = s.isManager && x['status'] == 'scheduled';
    final resubmit = approval == 'rejected' && x['created_by'] == s.userId;
    final theme = Theme.of(ctx);

    // A full-screen page closes after an action, since its data is a snapshot.
    Future<void> run(Future<bool> Function() action) async {
      if (await action() && !inPane && ctx.mounted) close();
    }

    final actions = <Widget>[
      if (canEdit)
        TextButton.icon(
          icon: const Icon(Icons.delete_outline),
          label: const Text('Delete'),
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          onPressed: () => run(() async {
            if (!await confirm(ctx, 'Delete this post?')) return false;
            if (!mounted) return false;
            final ok = await guard(
              context,
              () => s.api('schedules').delete(RecordId.integer(x['id'])),
            );
            if (ok) _reload();
            return ok;
          }),
        ),
      if (canEdit && x['status'] == 'scheduled')
        TextButton.icon(
          icon: const Icon(Icons.cancel_outlined),
          label: const Text('Cancel post'),
          onPressed: () =>
              run(() => _update(x, {'status': 'cancelled'}, 'Cancelled')),
        ),
      if (canEdit &&
          approval == 'approved' &&
          ['scheduled', 'failed', 'cancelled'].contains(x['status']))
        TextButton.icon(
          icon: const Icon(Icons.send),
          label: Text(x['status'] == 'failed' ? 'Retry now' : 'Publish now'),
          onPressed: () => run(() => _publishNow(x)),
        ),
      if (canEdit &&
          open &&
          (x['status'] == 'scheduled' || approval == 'rejected'))
        OutlinedButton.icon(
          icon: Icon(resubmit ? Icons.replay : Icons.edit_outlined),
          label: Text(resubmit ? 'Edit and resubmit' : 'Edit'),
          onPressed: () => run(() => _edit(x, resubmit: resubmit)),
        ),
      if (review && approval == 'pending')
        OutlinedButton.icon(
          icon: const Icon(Icons.block),
          label: const Text('Reject'),
          onPressed: () => run(() => _review(x, false)),
        ),
      if (review && approval != 'approved')
        FilledButton.icon(
          icon: const Icon(Icons.check),
          label: const Text('Approve'),
          onPressed: () => run(() => _review(x, true)),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (inPane)
          DetailHeader(
            title: Text(
              '${a?['platform'] ?? 'Post'} · ${a?['account_name'] ?? ''}',
              overflow: TextOverflow.ellipsis,
            ),
            onClose: close,
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!inPane)
                  Text(
                    '${a?['platform'] ?? 'Post'} · ${a?['account_name'] ?? ''}',
                    style: theme.textTheme.titleMedium,
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${fmtDate(x['scheduled_at'])} '
                      '${TimeOfDay.fromDateTime(fromEpoch(x['scheduled_at'])).format(ctx)}',
                    ),
                    StatusChip(_statusLabel(x, approval)),
                  ],
                ),
                const SizedBox(height: 16),
                if (c == null)
                  const Text('Content deleted')
                else
                  KeyedSubtree(
                    key: ValueKey('post-media-${c['id']}'),
                    child: ContentMedia(content: c),
                  ),
                const SizedBox(height: 16),
                Text('Caption', style: theme.textTheme.labelLarge),
                SelectableText(
                  '${x['caption'] ?? ''}'.isEmpty
                      ? '(none)'
                      : '${x['caption']}',
                ),
                if (c != null) ...[
                  const SizedBox(height: 12),
                  Text('Prompt', style: theme.textTheme.labelLarge),
                  SelectableText(
                    '${c['prompt']}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (approval == 'rejected') ...[
                  const SizedBox(height: 12),
                  Text(
                    'Rejected${x['review_note'] != null ? ': ${x['review_note']}' : ''}',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                if (x['error'] != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    '${x['error']}',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (actions.isNotEmpty) ...[
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: actions,
            ),
          ),
        ],
      ],
    );
  }

  String _statusLabel(Rec x, String approval) => approval == 'approved'
      ? '${x['status']}'
      : approval == 'pending'
      ? 'awaiting approval'
      : 'rejected';

  /// Edits caption and time. A rejected post goes back to the managers for approval.
  Future<bool> _edit(Rec x, {required bool resubmit}) async {
    final caption = TextEditingController(text: '${x['caption'] ?? ''}');
    var when = fromEpoch(x['scheduled_at']);
    final now = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(resubmit ? 'Edit and resubmit' : 'Edit post'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (x['review_note'] != null && resubmit)
                Text('Manager: ${x['review_note']}'),
              TextField(
                controller: caption,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Caption'),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event),
                    label: Text(fmtDate(toEpoch(when))),
                    onPressed: () async {
                      final d = await showDatePicker(
                        context: c,
                        initialDate: when.isBefore(now) ? now : when,
                        firstDate: DateTime(now.year, now.month, now.day),
                        lastDate: DateTime(now.year + 2),
                      );
                      if (d != null) {
                        set(
                          () => when = DateTime(
                            d.year,
                            d.month,
                            d.day,
                            when.hour,
                            when.minute,
                          ),
                        );
                      }
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.schedule),
                    label: Text(TimeOfDay.fromDateTime(when).format(c)),
                    onPressed: () async {
                      final t = await showTimePicker(
                        context: c,
                        initialTime: TimeOfDay.fromDateTime(when),
                      );
                      if (t != null) {
                        set(
                          () => when = DateTime(
                            when.year,
                            when.month,
                            when.day,
                            t.hour,
                            t.minute,
                          ),
                        );
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(resubmit ? 'Resubmit' : 'Save'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return false;
    return _update(x, {
      if (resubmit) ...{'approval': 'pending', 'status': 'scheduled'},
      'caption': caption.text.trim(),
      'scheduled_at': toEpoch(when),
    }, resubmit ? 'Sent to a manager for approval' : 'Post updated');
  }

  Widget _item(
    BuildContext context,
    AppState s,
    _CalData d,
    Rec x, {
    bool showDate = false,
  }) {
    final c = d.contents.where((c) => c['id'] == x['content_id']).firstOrNull;
    final a = d.accounts
        .where((a) => a['id'] == x['social_account_id'])
        .firstOrNull;
    final approval = '${x['approval'] ?? 'approved'}';
    final when = fromEpoch(x['scheduled_at']);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        selected: WindowSize.of(context).twoPane && x['id'] == _postId,
        selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
        onTap: () => _open(d, x),
        leading: SizedBox(
          width: 56,
          height: 56,
          child: c == null || c['kind'] == 'text'
              ? Icon(platformIcons[a?['platform']] ?? Icons.share)
              : ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ContentMedia(content: c, thumbnail: true),
                ),
        ),
        title: Text(
          '${showDate ? '${fmtDate(x['scheduled_at'])} ' : ''}'
          '${TimeOfDay.fromDateTime(when).format(context)} · '
          '${a?['platform'] ?? '?'} · ${a?['account_name'] ?? ''}',
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              c == null
                  ? 'Content deleted'
                  : c['kind'] == 'text'
                  ? '${c['text_output'] ?? c['prompt']}'
                  : '${c['kind']}: ${c['prompt']}',
              maxLines: c?['kind'] == 'text' ? 3 : 1,
              overflow: TextOverflow.ellipsis,
            ),
            if ('${x['caption']}'.isNotEmpty) Text('Caption: ${x['caption']}'),
            if (approval == 'rejected')
              Text(
                'Rejected${x['review_note'] != null ? ': ${x['review_note']}' : ''}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (x['error'] != null)
              Text(
                '${x['error']}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
        trailing: StatusChip(_statusLabel(x, approval)),
      ),
    );
  }
}
