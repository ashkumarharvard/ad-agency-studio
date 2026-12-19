import 'dart:convert';
import 'dart:typed_data';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../services/blob.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';

class UsageScreen extends StatefulWidget {
  const UsageScreen({super.key});

  @override
  State<UsageScreen> createState() => _UsageScreenState();
}

/// OpenRouter's billed cost once the reconciliation job has checked it, else the reported one.
double costOf(Rec r) =>
    ((r['billed_cost'] ?? r['cost'] ?? 0) as num).toDouble();

/// How far a usage row's cost is confirmed by OpenRouter.
String billingState(Rec r) {
  if (r['status'] != 'succeeded') return '${r['status']}';
  if (r['verified_at'] != null) return 'verified';
  if ((r['generation_id'] ?? '') != '') return 'checking';
  return 'reported';
}

const _billingHelp = {
  'verified': 'Matches OpenRouter\'s own record for this generation.',
  'checking':
      'Waiting for OpenRouter\'s generation record (usually under a minute).',
  'reported': 'Cost from OpenRouter\'s response; it gives no per-request record to check.',
  'started': 'Generation in progress.',
  'failed': 'OpenRouter returned an error; usually not billed.',
  'interrupted': 'The app closed before OpenRouter answered; any charge shows in the key total.',
};

/// Usage rows as CSV, one line per generation.
String usageCsv(List<Rec> rows, Map<int?, String> customers) {
  String q(Object? v) {
    var t = '${v ?? ''}';
    // Text starting like a formula is quoted so spreadsheets don't evaluate it.
    if (v is String && RegExp(r'^[=+\-@\t\r]').hasMatch(t)) t = "'$t";
    return '"${t.replaceAll('"', '""')}"';
  }

  final lines = [
    'created_utc,member,customer,campaign_id,content_id,kind,model,status,billing,'
        'prompt_tokens,completion_tokens,total_tokens,reported_cost,billed_cost,generation_id,prompt',
    for (final r in rows)
      [
        fromEpoch(r['created']).toUtc().toIso8601String(),
        r['user_email'],
        customers[r['customer_id']] ?? '',
        r['campaign_id'],
        r['content_id'],
        r['kind'],
        r['model'],
        r['status'],
        billingState(r),
        r['prompt_tokens'],
        r['completion_tokens'],
        r['total_tokens'],
        r['cost'],
        r['billed_cost'],
        r['generation_id'],
        r['prompt'],
      ].map(q).join(','),
  ];
  return lines.join('\n');
}

class _Agg {
  int count = 0;
  int tokens = 0;
  double cost = 0;
  void add(Rec r) {
    count++;
    tokens += (r['total_tokens'] as num).toInt();
    cost += costOf(r);
  }
}

class _UsageScreenState extends State<UsageScreen> {
  late Future<(List<Rec>, List<Rec>)> _f = _load();
  String _range = 'month';

  Future<(List<Rec>, List<Rec>)> _load() async {
    final s = AppScope.read(context);
    final rows = await s.listAll(
      'usage_records',
      filters: s.agencyFilter(),
      order: ['-created'],
    );
    final customers = await s.listAll(
      'customers_view',
      filters: s.agencyFilter(),
    );
    return (rows, customers);
  }

  Future<void> _reload() async {
    final s = AppScope.read(context);
    await s.refresh();
    if (mounted) setState(() => _f = _load());
  }

  Future<void> _exportCsv(List<Rec> rows, Map<int, String> customers) async {
    final path = await downloadBytes(
      Uint8List.fromList(utf8.encode(usageCsv(rows, customers))),
      'usage-$_range.csv',
      'text/csv',
    );
    if (mounted && path != null) showInfo(context, 'Saved to $path');
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final theme = Theme.of(context);
    return PageScaffold(
      title: s.isManager ? 'Agency usage & cost' : 'My usage & cost',
      actions: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'month', label: Text('This month')),
            ButtonSegment(value: 'all', label: Text('All time')),
          ],
          selected: {_range},
          onSelectionChanged: (v) => setState(() => _range = v.first),
        ),
        IconButton(
          tooltip: 'Refresh',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
      child: FutureView<(List<Rec>, List<Rec>)>(
        future: _f,
        onRetry: () => setState(() => _f = _load()),
        builder: (context, data) {
          final (all, customerRows) = data;
          final customers = {
            for (final c in customerRows) c['id'] as int: '${c['name']}',
          };
          final now = DateTime.now();
          final since = toEpoch(DateTime(now.year, now.month));
          final mine = all
              .where((r) => s.isManager || r['user'] == s.userId)
              .toList();
          final rows = mine
              .where((r) => _range == 'all' || (r['created'] as int) >= since)
              .toList();
          final total = _Agg();
          final byUser = <String, _Agg>{};
          final byKind = <String, _Agg>{};
          final byCustomer = <String, _Agg>{};
          final byState = <String, int>{};
          for (final r in rows) {
            total.add(r);
            byUser.putIfAbsent('${r['user_email']}', _Agg.new).add(r);
            byKind.putIfAbsent('${r['kind']}', _Agg.new).add(r);
            byCustomer
                .putIfAbsent(
                  customers[r['customer_id']] ?? 'No customer',
                  _Agg.new,
                )
                .add(r);
            byState.update(billingState(r), (n) => n + 1, ifAbsent: () => 1);
          }
          final users = byUser.entries.toList()
            ..sort((a, b) => b.value.cost.compareTo(a.value.cost));
          final custs = byCustomer.entries.toList()
            ..sort((a, b) => b.value.cost.compareTo(a.value.cost));
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  StatCard(
                    label: 'Generations',
                    value: '${total.count}',
                    icon: Icons.auto_awesome,
                  ),
                  StatCard(
                    label: 'Tokens',
                    value: tokens(total.tokens),
                    icon: Icons.token_outlined,
                  ),
                  StatCard(
                    label: 'Cost',
                    value: money(total.cost),
                    icon: Icons.attach_money,
                  ),
                  for (final k in byKind.entries)
                    StatCard(
                      label: '${k.key} cost',
                      value: money(k.value.cost),
                      icon: kindIcons[k.key] ?? Icons.category,
                    ),
                ],
              ),
              const SizedBox(height: 16),
              if (s.isManager)
                _Reconciliation(customers: customerRows, rows: all),
              if (byState.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('Cost status:', style: theme.textTheme.labelLarge),
                      for (final e in byState.entries)
                        Tooltip(
                          message: _billingHelp[e.key] ?? e.key,
                          child: StatusChip('${e.key} ${e.value}'.trim()),
                        ),
                    ],
                  ),
                ),
              if (custs.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text('Cost by customer', style: theme.textTheme.titleMedium),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: const [
                      DataColumn(label: Text('Customer')),
                      DataColumn(label: Text('Generations'), numeric: true),
                      DataColumn(label: Text('Tokens'), numeric: true),
                      DataColumn(label: Text('Cost'), numeric: true),
                    ],
                    rows: [
                      for (final c in custs)
                        DataRow(
                          cells: [
                            DataCell(Text(c.key)),
                            DataCell(Text('${c.value.count}')),
                            DataCell(Text(tokens(c.value.tokens))),
                            DataCell(Text(money(c.value.cost))),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
              if (s.isManager && users.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text('Cost by team member', style: theme.textTheme.titleMedium),
                SizedBox(
                  height: 220,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: BarChart(
                      BarChartData(
                        barGroups: [
                          for (var i = 0; i < users.length; i++)
                            BarChartGroupData(
                              x: i,
                              barRods: [
                                BarChartRodData(
                                  toY: users[i].value.cost,
                                  width: 24,
                                  borderRadius: BorderRadius.zero,
                                  color: theme.colorScheme.primary,
                                ),
                              ],
                            ),
                        ],
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(),
                          rightTitles: const AxisTitles(),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 64,
                              getTitlesWidget: (v, m) => Text(
                                money(v),
                                style: const TextStyle(fontSize: 10),
                              ),
                            ),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              getTitlesWidget: (v, m) => Text(
                                users[v.toInt()].key.split('@').first,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: const [
                      DataColumn(label: Text('Member')),
                      DataColumn(label: Text('Generations'), numeric: true),
                      DataColumn(label: Text('Tokens'), numeric: true),
                      DataColumn(label: Text('Cost'), numeric: true),
                    ],
                    rows: [
                      for (final u in users)
                        DataRow(
                          cells: [
                            DataCell(Text(u.key)),
                            DataCell(Text('${u.value.count}')),
                            DataCell(Text(tokens(u.value.tokens))),
                            DataCell(Text(money(u.value.cost))),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Generation history',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: rows.isEmpty
                        ? null
                        : () => _exportCsv(rows, customers),
                    icon: const Icon(Icons.download),
                    label: const Text('Export CSV'),
                  ),
                ],
              ),
              if (rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No generations in this period.'),
                )
              else
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: [
                      const DataColumn(label: Text('When')),
                      if (s.isManager) const DataColumn(label: Text('Member')),
                      const DataColumn(label: Text('Customer')),
                      const DataColumn(label: Text('Type')),
                      const DataColumn(label: Text('Model')),
                      const DataColumn(label: Text('Prompt')),
                      const DataColumn(label: Text('Tokens'), numeric: true),
                      const DataColumn(label: Text('Cost'), numeric: true),
                      const DataColumn(label: Text('Cost status')),
                    ],
                    rows: [
                      for (final r in rows)
                        DataRow(
                          cells: [
                            DataCell(Text(fmtDateTime(r['created']))),
                            if (s.isManager)
                              DataCell(Text('${r['user_email']}')),
                            DataCell(Text(customers[r['customer_id']] ?? '-')),
                            DataCell(Text('${r['kind']}')),
                            DataCell(Text('${r['model']}')),
                            DataCell(
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 240,
                                ),
                                child: Tooltip(
                                  message: '${r['prompt'] ?? ''}',
                                  child: Text(
                                    '${r['prompt'] ?? ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ),
                            DataCell(Text(tokens(r['total_tokens']))),
                            DataCell(Text(money(costOf(r)))),
                            DataCell(
                              Tooltip(
                                message: [
                                  _billingHelp[billingState(r)] ?? '',
                                  if (r['billed_cost'] != null &&
                                      r['billed_cost'] != r['cost'])
                                    'OpenRouter reported ${money(r['cost'])} at generation time.',
                                  if (r['error'] != null) '${r['error']}',
                                ].join('\n'),
                                child: StatusChip(billingState(r)),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Compares the app's recorded spend with each customer's OpenRouter bill (its own key).
class _Reconciliation extends StatelessWidget {
  final List<Rec> customers;
  final List<Rec> rows;
  const _Reconciliation({required this.customers, required this.rows});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now().toUtc();
    final monthStart = toEpoch(DateTime.utc(now.year, now.month));
    final recorded = <int, double>{};
    for (final r in rows) {
      if ((r['created'] as int) >= monthStart && r['customer_id'] != null) {
        recorded.update(
          r['customer_id'] as int,
          (v) => v + costOf(r),
          ifAbsent: () => costOf(r),
        );
      }
    }
    String m(double? v) => v == null ? '–' : money(v);
    DataRow row(Rec c) {
      final billed = (c['openrouter_usage_month'] as num?)?.toDouble();
      final app = recorded[c['id']] ?? 0;
      final noKey = '${c['openrouter_key_hint'] ?? ''}'.isEmpty;
      final err = c['openrouter_check_error'];
      return DataRow(
        cells: [
          DataCell(Text('${c['name']}')),
          DataCell(Text(noKey ? 'no key' : m(billed))),
          DataCell(Text(money(app))),
          DataCell(Text(billed == null ? '–' : m(billed - app))),
          DataCell(
            Tooltip(
              message: '${err ?? ''}',
              child: Text(
                err != null
                    ? 'error'
                    : c['openrouter_checked_at'] == null
                    ? '–'
                    : fmtDateTime(c['openrouter_checked_at']),
              ),
            ),
          ),
        ],
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Reconciliation with OpenRouter (this UTC month)',
              style: theme.textTheme.titleMedium,
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const [
                  DataColumn(label: Text('Customer')),
                  DataColumn(label: Text('OpenRouter bill'), numeric: true),
                  DataColumn(label: Text('Recorded in app'), numeric: true),
                  DataColumn(label: Text('Difference'), numeric: true),
                  DataColumn(label: Text('Checked')),
                ],
                rows: [for (final c in customers) row(c)],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              "OpenRouter figures come from each customer's own key and refresh every few minutes. "
              'A difference means the key was also used outside this app, or a generation was '
              'interrupted before its cost was reported.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
