import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/announcements.dart';
import '../state/app_state.dart';
import 'adaptive.dart';
import 'common.dart';

/// Top-bar megaphone with the unread count; opens [AnnouncementsDialog] and
/// shows a heads-up when an announcement arrives live.
class AnnouncementsButton extends StatefulWidget {
  const AnnouncementsButton({super.key});

  @override
  State<AnnouncementsButton> createState() => _AnnouncementsButtonState();
}

class _AnnouncementsButtonState extends State<AnnouncementsButton> {
  static bool _dialogOpen = false;
  StreamSubscription<Rec>? _arrivals;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _arrivals ??= AppScope.of(context).announcements.arrivals
        .listen(_onArrival);
  }

  @override
  void dispose() {
    _arrivals?.cancel();
    super.dispose();
  }

  void _onArrival(Rec a) {
    if (!mounted || _dialogOpen) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'New announcement: ${a['title']}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        action: SnackBarAction(label: 'View', onPressed: _open),
      ),
    );
  }

  Future<void> _open() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    try {
      await showDialog<void>(
        context: context,
        // The button sits in the app bar, whose light icon theme the dialog
        // would otherwise inherit.
        builder: (ctx) => IconTheme(
          data: IconThemeData(
            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
          ),
          child: const AnnouncementsDialog(),
        ),
      );
    } finally {
      _dialogOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ann = AppScope.of(context).announcements;
    return ListenableBuilder(
      listenable: ann,
      builder: (context, _) {
        final n = ann.unread;
        return IconButton(
          tooltip: n == 0 ? 'Announcements' : 'Announcements, $n unread',
          onPressed: _open,
          icon: Badge.count(
            count: n,
            isLabelVisible: n > 0,
            child: Icon(n > 0 ? Icons.campaign : Icons.campaign_outlined),
          ),
        );
      },
    );
  }
}

/// Messages dialog: managers post to their agency, everyone reads, authors
/// delete their own, and the platform admin can clear everything.
class AnnouncementsDialog extends StatefulWidget {
  const AnnouncementsDialog({super.key});

  @override
  State<AnnouncementsDialog> createState() => _AnnouncementsDialogState();
}

class _AnnouncementsDialogState extends State<AnnouncementsDialog> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  late final Announcements _ann;
  late final int _seenAtOpen;
  bool _busy = false;
  bool _platform = true;

  @override
  void initState() {
    super.initState();
    _ann = AppScope.read(context).announcements;
    _seenAtOpen = _ann.seenUntil;
    _ann.markAllRead().ignore();
  }

  @override
  void dispose() {
    _ann.markAllRead().ignore();
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    if (_title.text.trim().isEmpty) return;
    setState(() => _busy = true);
    final ok = await guard(
      context,
      () => _ann.post(_title.text, _body.text, platform: _toPlatform),
      success: 'Announcement posted',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      _title.clear();
      _body.clear();
    }
  }

  bool get _toPlatform {
    final s = AppScope.read(context);
    return s.isAdmin && (_platform || !(s.isManager && s.agency != null));
  }

  Future<void> _clearAll() async {
    if (!await confirm(
      context,
      'Delete all ${_ann.items.length} announcements for every agency? '
      'This cannot be undone.',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    await guard(context, _ann.deleteAll, success: 'Announcements cleared');
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final size = WindowSize.of(context);
    final theme = Theme.of(context);
    final agencyNames = {for (final a in s.agencies) a['id']: '${a['name']}'};
    final showAgency = s.isAdmin || s.memberships.length > 1;
    final canAgency = s.isManager && s.agency != null;
    final toPlatform = _toPlatform;

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Text('Announcements', style: theme.textTheme.headlineSmall),
          ),
          if (s.isAdmin)
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
              onPressed: _busy || _ann.items.isEmpty ? null : _clearAll,
              icon: const Icon(Icons.delete_sweep_outlined),
              label: const Text('Clear all'),
            ),
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );

    final composer = s.isAdmin || canAgency
        ? Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (s.isAdmin && canAgency) ...[
                  SegmentedButton<bool>(
                    segments: [
                      const ButtonSegment(
                        value: true,
                        icon: Icon(Icons.public),
                        label: Text('Everyone'),
                      ),
                      ButtonSegment(
                        value: false,
                        icon: const Icon(Icons.groups_outlined),
                        label: Text(
                          '${s.agency!['name']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    selected: {_platform},
                    onSelectionChanged: (v) =>
                        setState(() => _platform = v.first),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: _title,
                  maxLength: 200,
                  decoration: InputDecoration(
                    labelText: 'Title',
                    helperText: toPlatform
                        ? 'To every manager and artist on the platform'
                        : 'To everyone in ${s.agency!['name']}',
                    counterText: '',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _body,
                  maxLength: 5000,
                  minLines: 2,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'Message (optional)',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: _busy || _title.text.trim().isEmpty
                        ? null
                        : _post,
                    icon: const Icon(Icons.send),
                    label: const Text('Post'),
                  ),
                ),
              ],
            ),
          )
        : null;

    final list = ListenableBuilder(
      listenable: _ann,
      builder: (context, _) {
        if (_ann.items.isEmpty) {
          return SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.campaign_outlined,
                      size: 48,
                      color: theme.colorScheme.outline,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _ann.connected ? 'No announcements yet' : 'Connecting…',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          sliver: SliverList.separated(
            itemCount: _ann.items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final a = _ann.items[i];
              final own = isOwnAnnouncement(a, s.email);
              final isNew = !own && (a['created'] as int) > _seenAtOpen;
              final meta = [
                if (a['agency_id'] == null)
                  'Platform'
                else if (showAgency)
                  agencyNames[a['agency_id']] ?? 'Agency',
                own ? 'You' : '${a['author_email']}',
                fmtDateTime(a['created'] as int?),
              ].join(' · ');
              return Card.outlined(
                margin: EdgeInsets.zero,
                color: isNew ? theme.colorScheme.secondaryContainer : null,
                child: ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                  leading: isNew
                      ? Badge(
                          smallSize: 10,
                          backgroundColor: theme.colorScheme.primary,
                        )
                      : null,
                  title: Text(
                    '${a['title']}',
                    style: theme.textTheme.titleMedium,
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if ('${a['body'] ?? ''}'.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: SelectableText('${a['body']}'),
                        ),
                      const SizedBox(height: 4),
                      Text(meta, style: theme.textTheme.bodySmall),
                    ],
                  ),
                  trailing: own || s.isAdmin
                      ? IconButton(
                          tooltip: 'Delete',
                          onPressed: _busy
                              ? null
                              : () => guard(context, () => _ann.delete(a)),
                          icon: const Icon(Icons.delete_outline),
                        )
                      : null,
                ),
              );
            },
          ),
        );
      },
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        if (_busy) const LinearProgressIndicator(),
        // The composer scrolls with the messages so short screens can reach both.
        Expanded(
          child: CustomScrollView(
            slivers: [
              if (composer != null)
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [composer, const Divider(height: 24)],
                  ),
                ),
              list,
            ],
          ),
        ),
      ],
    );

    if (size.isCompact) {
      return Dialog.fullscreen(child: SafeArea(child: content));
    }
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
        child: content,
      ),
    );
  }
}
