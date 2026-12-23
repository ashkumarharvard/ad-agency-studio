import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../state/app_state.dart';
import '../widgets/common.dart';

class CampaignsScreen extends StatefulWidget {
  const CampaignsScreen({super.key});

  @override
  State<CampaignsScreen> createState() => _CampaignsScreenState();
}

class _CampaignsScreenState extends State<CampaignsScreen> {
  late Future<List<List<Rec>>> _f = _load();

  Future<List<List<Rec>>> _load() {
    final s = AppScope.read(context);
    return Future.wait([
      s.listAll('campaigns', filters: s.agencyFilter(), order: ['-created']),
      s.listAll('campaign_artists', filters: s.agencyFilter()),
      s.listAll('members', filters: s.agencyFilter(), order: ['email']),
      s.listAll('customers_view', filters: s.agencyFilter(), order: ['name']),
      s.listAll('campaign_spend_view', filters: s.agencyFilter()),
    ]);
  }

  void _reload() => setState(() => _f = _load());

  Future<void> _edit(List<Rec> customers, [Rec? c]) async {
    if (!mounted) return;
    final s = AppScope.read(context);
    if (customers.isEmpty) {
      showError(context, 'Add a customer under Customers first.');
      return;
    }
    int customerId = c?['customer_id'] ?? customers.first['id'];
    final name = TextEditingController(text: c?['name'] ?? '');
    final objective = TextEditingController(text: c?['objective'] ?? '');
    final brief = {
      for (final k in _briefFields.keys)
        k: TextEditingController(text: '${c?[k] ?? ''}'),
    };
    var status = '${c?['status'] ?? 'active'}';
    final budget = TextEditingController(
      text: c?['budget_usd'] == null ? '' : '${c!['budget_usd']}',
    );
    var period = '${c?['budget_period'] ?? 'total'}';
    String? budgetError;
    double? budgetUsd;
    int? start = c?['start_date'];
    int? end = c?['end_date'];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          Future<void> pick(bool isStart) async {
            final d = await showDatePicker(
              context: ctx,
              firstDate: DateTime(2020),
              lastDate: DateTime(2035),
              initialDate: DateTime.now(),
            );
            if (d != null) {
              set(() => isStart ? start = toEpoch(d) : end = toEpoch(d));
            }
          }

          return AlertDialog(
            title: Text(c == null ? 'New campaign' : 'Edit campaign'),
            content: DialogForm(
              width: 520,
              children: [
                DropdownButtonFormField<int>(
                  initialValue: customerId,
                  decoration: const InputDecoration(labelText: 'Customer'),
                  items: [
                    for (final cu in customers)
                      DropdownMenuItem(
                        value: cu['id'] as int,
                        child: Text('${cu['name']}'),
                      ),
                  ],
                  onChanged: (v) => set(() => customerId = v!),
                ),
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Campaign name'),
                ),
                TextField(
                  controller: objective,
                  minLines: 3,
                  maxLines: 6,
                  decoration: const InputDecoration(
                    labelText: 'Objective',
                    helperText:
                        'Added as context to every generation in this campaign',
                    border: OutlineInputBorder(),
                  ),
                ),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Creative brief (optional)'),
                  subtitle: const Text(
                    'Also added to every generation in this campaign',
                  ),
                  initiallyExpanded: brief.values.any((t) => t.text.isNotEmpty),
                  children: [
                    for (final MapEntry(key: k, value: (label, hint))
                        in _briefFields.entries)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: TextField(
                          controller: brief[k],
                          maxLines: null,
                          decoration: InputDecoration(
                            labelText: label,
                            hintText: hint,
                          ),
                        ),
                      ),
                  ],
                ),
                TextField(
                  controller: budget,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Budget in US dollars (optional)',
                    prefixText: '\$ ',
                    helperText:
                        'Generation stops once this campaign has spent this much. '
                        'Leave empty for no limit.',
                    helperMaxLines: 2,
                    errorText: budgetError,
                  ),
                ),
                DropdownButtonFormField<String>(
                  initialValue: period,
                  decoration: const InputDecoration(
                    labelText: 'Budget applies to',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'total',
                      child: Text('The whole campaign'),
                    ),
                    DropdownMenuItem(
                      value: 'monthly',
                      child: Text('Each calendar month (UTC)'),
                    ),
                  ],
                  onChanged: (v) => set(() => period = v!),
                ),
                DropdownButtonFormField<String>(
                  initialValue: status,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: [
                    for (final v in ['draft', 'active', 'completed'])
                      DropdownMenuItem(value: v, child: Text(v)),
                  ],
                  onChanged: (v) => set(() => status = v!),
                ),
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: () => pick(true),
                      icon: const Icon(Icons.event),
                      label: Text('Start: ${fmtDate(start)}'),
                    ),
                    TextButton.icon(
                      onPressed: () => pick(false),
                      icon: const Icon(Icons.event),
                      label: Text('End: ${fmtDate(end)}'),
                    ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  var t = budget.text.trim();
                  if (RegExp(r'^\d{1,3}(,\d{3})+(\.\d*)?$').hasMatch(t)) {
                    t = t.replaceAll(',', '');
                  }
                  final v = t.isEmpty ? null : double.tryParse(t);
                  if (t.isNotEmpty && (v == null || v < 0 || !v.isFinite)) {
                    set(
                      () =>
                          budgetError = 'Enter an amount such as 250 or 99.50',
                    );
                    return;
                  }
                  budgetUsd = v;
                  Navigator.pop(ctx, true);
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true || !mounted) return;
    final data = {
      'customer_id': customerId,
      'name': name.text.trim(),
      'objective': objective.text.trim(),
      for (final MapEntry(key: k, value: t) in brief.entries) k: t.text.trim(),
      'status': status,
      'start_date': start,
      'end_date': end,
      'budget_usd': budgetUsd,
      'budget_period': period,
    };
    final saved = await guard(context, () async {
      if (c == null) {
        await s.api('campaigns').create({
          ...data,
          'agency_id': s.agencyId,
          'created_by': s.userId,
        });
      } else {
        try {
          await s.api('campaigns').update(RecordId.integer(c['id']), data);
        } on HttpException catch (e) {
          if (e.status != 403 || customerId == c['customer_id']) rethrow;
          throw Exception(
            "This campaign has posts queued on its customer's accounts. "
            'Cancel or reschedule them before moving it to another customer.',
          );
        }
      }
    }, success: 'Campaign saved');
    if (saved) _reload();
  }

  Future<void> _assign(Rec c, List<Rec> assigned) async {
    final s = AppScope.read(context);
    List<Rec> artists;
    try {
      artists = (await s.listAll(
        'members',
        filters: s.agencyFilter(),
        order: ['email'],
      )).where((m) => m['role'] == 'artist').toList();
    } catch (e) {
      if (mounted) showError(context, e);
      return;
    }
    if (!mounted) return;
    final selected = assigned.map((a) => a['user'] as String).toSet();
    final initial = {...selected};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Assign artists to ${c['name']}'),
          content: SizedBox(
            width: 420,
            child: artists.isEmpty
                ? const Text(
                    'No artists in this agency yet. Invite them from Team.',
                  )
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final a in artists)
                        CheckboxListTile(
                          value: selected.contains(a['user']),
                          title: Text('${a['email']}'),
                          onChanged: (v) => set(
                            () => v!
                                ? selected.add(a['user'])
                                : selected.remove(a['user']),
                          ),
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
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final saved = await guard(context, () async {
      for (final u in selected.difference(initial)) {
        await s.api('campaign_artists').create({
          'agency_id': s.agencyId,
          'campaign_id': c['id'],
          'user': u,
        });
      }
      for (final a in assigned.where((a) => !selected.contains(a['user']))) {
        await s.api('campaign_artists').delete(RecordId.integer(a['id']));
      }
    }, success: 'Assignments saved');
    if (saved) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return PageScaffold(
      title: 'Campaigns',
      actions: [
        if (s.isManager)
          FilledButton.icon(
            onPressed: () async => _edit((await _f)[3]),
            icon: const Icon(Icons.add),
            label: const Text('New campaign'),
          ),
      ],
      child: FutureView<List<List<Rec>>>(
        future: _f,
        onRetry: _reload,
        builder: (context, d) {
          final campaigns = d[0];
          final links = d[1];
          final members = d[2];
          final customers = d[3];
          final spend = {for (final r in d[4]) r['id']: r};
          String customerOf(Rec c) =>
              '${customers.where((x) => x['id'] == c['customer_id']).firstOrNull?['name'] ?? 'No customer'}';
          String emailOf(String user) =>
              '${members.where((m) => m['user'] == user).firstOrNull?['email'] ?? 'unknown'}';
          if (campaigns.isEmpty) {
            return Center(
              child: Text(
                s.isManager
                    ? 'No campaigns yet. Create one to give generations context.'
                    : 'No campaigns yet.',
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final c in campaigns)
                Builder(
                  builder: (context) {
                    final assigned = links
                        .where((l) => l['campaign_id'] == c['id'])
                        .toList();
                    final mine = assigned.any((a) => a['user'] == s.userId);
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    c['name'],
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                ),
                                if (!s.isManager && mine)
                                  const Padding(
                                    padding: EdgeInsets.only(right: 8),
                                    child: Chip(label: Text('Assigned to you')),
                                  ),
                                StatusChip('${c['status']}'),
                                if (s.isManager) ...[
                                  IconButton(
                                    tooltip: 'Edit campaign',
                                    onPressed: () => _edit(customers, c),
                                    icon: const Icon(Icons.edit_outlined),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete campaign',
                                    onPressed: () async {
                                      if (!await confirm(
                                        context,
                                        'Delete campaign ${c['name']}?',
                                      )) {
                                        return;
                                      }
                                      if (!context.mounted) return;
                                      if (await guard(
                                        context,
                                        () => s
                                            .api('campaigns')
                                            .delete(RecordId.integer(c['id'])),
                                      )) {
                                        _reload();
                                      }
                                    },
                                    icon: const Icon(Icons.delete_outline),
                                  ),
                                ],
                              ],
                            ),
                            Text(
                              '${customerOf(c)} · ${fmtDate(c['start_date'])} → ${fmtDate(c['end_date'])}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 8),
                            Text('Objective: ${c['objective']}'),
                            if (budgetOf(spend[c['id']]) case final b?) ...[
                              const SizedBox(height: 8),
                              Text(
                                b.text,
                                style: b.left > 0
                                    ? null
                                    : TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error,
                                      ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                const Text('Artists:'),
                                if (assigned.isEmpty) const Text('none'),
                                for (final a in assigned)
                                  Chip(label: Text(emailOf(a['user']))),
                                if (s.isManager)
                                  TextButton.icon(
                                    onPressed: () => _assign(c, assigned),
                                    icon: const Icon(Icons.group_add_outlined),
                                    label: const Text('Assign artists'),
                                  ),
                              ],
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

const _briefFields = {
  'audience': ('Target audience', 'e.g. Busy parents aged 30-45 in the US'),
  'tone': ('Tone of voice', 'e.g. Warm, playful, confident'),
  'key_message': ('Key message', 'e.g. Fresh meals in 15 minutes'),
  'call_to_action': ('Call to action', 'e.g. Order today at example.com'),
  'avoid': ('Avoid', 'Words, claims or imagery not to use'),
};
