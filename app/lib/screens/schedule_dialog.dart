import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../widgets/common.dart';
import '../widgets/media_view.dart';

/// Dialog to schedule a content item to a social account.
Future<bool> showScheduleDialog(
  BuildContext context, {
  Rec? content,
  DateTime? day,
}) async {
  final s = AppScope.read(context);
  List<Rec> accounts;
  List<Rec> contents;
  List<Rec> customers;
  List<Rec> campaigns;
  try {
    accounts = await s.listAll(
      'social_accounts_view',
      filters: s.agencyFilter(),
      order: ['platform'],
    );
    customers = await s.listAll('customers_view', filters: s.agencyFilter());
    campaigns = await s.listAll('campaigns', filters: s.agencyFilter());
    contents = content != null
        ? [content]
        : await s.listAll(
            'contents',
            filters: s.agencyFilter(),
            order: ['-created'],
          );
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
  if (!context.mounted) return false;
  if (accounts.isEmpty) {
    showError(
      context,
      'No social accounts are enrolled. A manager can add them under Social accounts.',
    );
    return false;
  }
  String customerName(Object? id) =>
      '${customers.where((c) => c['id'] == id).firstOrNull?['name'] ?? 'No customer'}';
  Object? customerOf(int? contentId) =>
      contents.where((c) => c['id'] == contentId).firstOrNull?['customer_id'];
  // A customer's content may only be posted to that customer's accounts.
  List<Rec> accountsFor(int? contentId) {
    final cu = customerOf(contentId);
    if (cu == null) return accounts;
    return accounts.where((a) => a['customer_id'] == cu).toList();
  }

  // Any campaign of the content's customer may use it.
  List<Rec> campaignsFor(int? contentId) {
    final cu = customerOf(contentId);
    return cu == null
        ? const []
        : campaigns.where((c) => c['customer_id'] == cu).toList();
  }

  int? campaignId = content?['campaign_id'];

  int? contentId = content?['id'];
  int? accountId = accountsFor(contentId).firstOrNull?['id'];
  // The account the user picked is kept whenever it is eligible for the chosen content.
  int? pickedAccountId;
  void choose(int? v) {
    contentId = v;
    campaignId = contents
        .where((c) => c['id'] == v)
        .firstOrNull?['campaign_id'];
    final eligible = accountsFor(v);
    if (eligible.any((a) => a['id'] == pickedAccountId)) {
      accountId = pickedAccountId;
    } else if (!eligible.any((a) => a['id'] == accountId)) {
      accountId = eligible.firstOrNull?['id'];
    }
  }

  final find = TextEditingController();
  String? findHelp;
  void findContent(String v) {
    final m = matchContent(contents, v);
    if (v.trim().isEmpty) {
      findHelp = null;
      return;
    }
    if (m.length == 1) {
      choose(m.first['id']);
      findHelp = 'Selected #${m.first['id']}';
      return;
    }
    if (!m.any((c) => c['id'] == contentId)) choose(null);
    findHelp = m.isEmpty
        ? 'No matching content'
        : '${m.length} matches. Type more, or pick below.';
  }

  final caption = TextEditingController();
  final now = DateTime.now();
  var when = day != null
      ? DateTime(day.year, day.month, day.day, 10)
      : now.add(const Duration(hours: 1));
  if (when.isBefore(now)) when = now.add(const Duration(minutes: 5));

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        return AlertDialog(
          title: const Text('Schedule post'),
          scrollable: true,
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (content == null)
                  TextField(
                    controller: find,
                    decoration: InputDecoration(
                      labelText: 'Paste or type to find content',
                      hintText: 'Content #12, or words from the prompt',
                      helperText: findHelp,
                      suffixIcon: IconButton(
                        tooltip: 'Paste',
                        icon: const Icon(Icons.content_paste),
                        onPressed: () async {
                          final d = await Clipboard.getData('text/plain');
                          final t = d?.text;
                          if (t == null) return;
                          find.text = t;
                          set(() => findContent(t));
                        },
                      ),
                    ),
                    onChanged: (v) => set(() => findContent(v)),
                  ),
                DropdownButtonFormField<int>(
                  key: ValueKey('content-$contentId'),
                  initialValue: contentId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Content'),
                  items: [
                    for (final c in contents)
                      DropdownMenuItem(
                        value: c['id'] as int,
                        child: Text(
                          '#${c['id']} ${customerName(c['customer_id'])} · ${c['kind']}: ${c['prompt']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => set(() {
                    choose(v);
                    find.clear();
                    findHelp = null;
                  }),
                ),
                if (contentId != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SizedBox(
                      height: 160,
                      width: double.infinity,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: ContentMedia(
                          key: ValueKey('preview-$contentId'),
                          content: contents.firstWhere(
                            (c) => c['id'] == contentId,
                          ),
                          thumbnail: true,
                        ),
                      ),
                    ),
                  ),
                DropdownButtonFormField<int>(
                  key: ValueKey(contentId),
                  initialValue: accountId,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Social account',
                    helperText: accountsFor(contentId).isEmpty
                        ? 'This campaign\'s customer has no social accounts yet.'
                        : null,
                  ),
                  items: [
                    for (final a in accountsFor(contentId))
                      DropdownMenuItem(
                        value: a['id'] as int,
                        child: Row(
                          children: [
                            Icon(platformIcons[a['platform']], size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${customerName(a['customer_id'])} · ${a['platform']} · ${a['account_name']}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (v) => set(() => accountId = pickedAccountId = v),
                ),
                DropdownButtonFormField<int?>(
                  key: ValueKey('sched-campaign-$contentId'),
                  initialValue: campaignId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Campaign (optional)',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('No campaign'),
                    ),
                    for (final c in campaignsFor(contentId))
                      DropdownMenuItem(
                        value: c['id'] as int,
                        child: Text(
                          '${c['name']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => set(() => campaignId = v),
                ),
                TextField(
                  controller: caption,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: 'Caption'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.event),
                      label: Text(fmtDate(toEpoch(when))),
                      onPressed: () async {
                        final d = await showDatePicker(
                          context: ctx,
                          initialDate: when,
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
                    TextButton.icon(
                      icon: const Icon(Icons.schedule),
                      label: Text(TimeOfDay.fromDateTime(when).format(ctx)),
                      onPressed: () async {
                        final t = await showTimePicker(
                          context: ctx,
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
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: accountId == null || contentId == null
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: const Text('Schedule'),
            ),
          ],
        );
      },
    ),
  );
  if (ok != true ||
      contentId == null ||
      accountId == null ||
      !context.mounted) {
    return false;
  }
  return guard(
    context,
    () async {
      await s.api('schedules').create({
        'agency_id': s.agencyId,
        'content_id': contentId,
        'social_account_id': accountId,
        'campaign_id': campaignId,
        'caption': caption.text.trim(),
        'scheduled_at': toEpoch(when),
        'created_by': s.userId,
      });
    },
    success: s.isManager ? 'Post scheduled' : 'Sent to a manager for approval',
  );
}
