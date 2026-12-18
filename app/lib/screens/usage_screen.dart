import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../widgets/common.dart';

class UsageScreen extends StatefulWidget {
  const UsageScreen({super.key});

  @override
  State<UsageScreen> createState() => _UsageScreenState();
}

class _Agg {
  int count = 0;
  int tokens = 0;
  double cost = 0;
  void add(Rec r) {
    count++;
    tokens += (r['total_tokens'] as num).toInt();
    cost += (r['cost'] as num).toDouble();
  }
}

class _UsageScreenState extends State<UsageScreen> {
  late Future<List<Rec>> _f = _load();
  String _range = 'month';

  Future<List<Rec>> _load() {
    final s = AppScope.read(context);
    return s.listAll(
      'usage_records',
      filters: s.agencyFilter(),
      order: ['-created'],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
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
      ],
      child: FutureView<List<Rec>>(
        future: _f,
        onRetry: () => setState(() => _f = _load()),
        builder: (context, all) {
          final now = DateTime.now();
          final since = toEpoch(DateTime(now.year, now.month));
          final rows = all
              .where((r) => s.isManager || r['user'] == s.userId)
              .where((r) => _range == 'all' || (r['created'] as int) >= since)
              .toList();
          final total = _Agg();
          final byUser = <String, _Agg>{};
          final byKind = <String, _Agg>{};
          for (final r in rows) {
            total.add(r);
            byUser.putIfAbsent('${r['user_email']}', _Agg.new).add(r);
            byKind.putIfAbsent('${r['kind']}', _Agg.new).add(r);
          }
          final users = byUser.entries.toList()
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
              if (s.isManager && users.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text(
                  'Cost by team member',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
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
                                  color: Theme.of(context).colorScheme.primary,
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
                DataTable(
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
              ],
              const SizedBox(height: 24),
              Text(
                'Generation history',
                style: Theme.of(context).textTheme.titleMedium,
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
                      const DataColumn(label: Text('Type')),
                      const DataColumn(label: Text('Model')),
                      const DataColumn(
                        label: Text('Prompt tokens'),
                        numeric: true,
                      ),
                      const DataColumn(
                        label: Text('Completion tokens'),
                        numeric: true,
                      ),
                      const DataColumn(
                        label: Text('Total tokens'),
                        numeric: true,
                      ),
                      const DataColumn(label: Text('Cost'), numeric: true),
                    ],
                    rows: [
                      for (final r in rows)
                        DataRow(
                          cells: [
                            DataCell(Text(fmtDateTime(r['created']))),
                            if (s.isManager)
                              DataCell(Text('${r['user_email']}')),
                            DataCell(Text('${r['kind']}')),
                            DataCell(Text('${r['model']}')),
                            DataCell(Text(tokens(r['prompt_tokens']))),
                            DataCell(Text(tokens(r['completion_tokens']))),
                            DataCell(Text(tokens(r['total_tokens']))),
                            DataCell(Text(money(r['cost']))),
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
