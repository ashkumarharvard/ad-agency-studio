import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../widgets/common.dart';

/// Managers and artists send ratings to the platform admin; only the admin can read them.
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key});

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  late Future<List<Rec>> _f = _load();
  final _comment = TextEditingController();
  int _rating = 0;
  int _sortColumn = 3;
  bool _ascending = false;

  Future<List<Rec>> _load() async {
    final s = AppScope.read(context);
    if (s.role != Role.admin) return const [];
    return s.listAll('feedback', order: ['-created']);
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final s = AppScope.read(context);
    final ok = await guard(
      context,
      () => s.api('feedback').create({
        'agency_id': s.agencyId,
        'user': s.userId,
        'rating': _rating,
        'comment': _comment.text.trim(),
      }),
      success: 'Thanks! Your feedback was sent to the admin.',
    );
    if (ok) {
      setState(() {
        _rating = 0;
        _comment.clear();
        _f = _load();
      });
    }
  }

  String _agencyName(AppState s, Rec r) =>
      '${s.agencies.where((a) => a['id'] == r['agency_id']).firstOrNull?['name'] ?? 'Agency #${r['agency_id']}'}';

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final isAdmin = s.role == Role.admin;
    return PageScaffold(
      title: 'Feedback',
      actions: [
        if (isAdmin)
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() => _f = _load()),
          ),
      ],
      child: FutureView<List<Rec>>(
        future: _f,
        onRetry: () => setState(() => _f = _load()),
        builder: (context, rows) => ListView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          children: [
            if (!isAdmin)
              _form(context)
            else ...[
              if (rows.isNotEmpty) _Summary(rows),
              const SizedBox(height: 8),
            ],
            if (!isAdmin)
              const SizedBox.shrink()
            else if (rows.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('No feedback yet.'),
              )
            else
              LayoutBuilder(
                builder: (context, c) => c.maxWidth >= 720
                    ? _table(s, rows)
                    : Column(children: [for (final r in rows) _card(s, r)]),
              ),
          ],
        ),
      ),
    );
  }

  Widget _form(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'How is the service working for you?',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const Text('Your rating and comments go to the platform admin.'),
          const SizedBox(height: 8),
          Wrap(
            children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  tooltip: '$i star${i == 1 ? '' : 's'}',
                  iconSize: 36,
                  color: Colors.amber.shade700,
                  icon: Icon(i <= _rating ? Icons.star : Icons.star_border),
                  onPressed: () => setState(() => _rating = i),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _comment,
            minLines: 2,
            maxLines: 6,
            maxLength: 2000,
            decoration: const InputDecoration(
              labelText: 'Comments (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              icon: const Icon(Icons.send),
              label: const Text('Submit'),
              onPressed: _rating == 0 ? null : _submit,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _table(AppState s, List<Rec> rows) {
    final keys = <Comparable Function(Rec)>[
      (r) => r['rating'] as int,
      (r) => _agencyName(s, r).toLowerCase(),
      (r) => '${r['author_name']}'.toLowerCase(),
      (r) => r['created'] as int,
    ];
    final sorted = [...rows]
      ..sort((a, b) {
        final c = keys[_sortColumn](a).compareTo(keys[_sortColumn](b));
        return _ascending ? c : -c;
      });
    DataColumn col(String label, {bool numeric = false}) => DataColumn(
      label: Text(label),
      numeric: numeric,
      onSort: (i, asc) => setState(() {
        _sortColumn = i;
        _ascending = asc;
      }),
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          sortColumnIndex: _sortColumn,
          sortAscending: _ascending,
          dataRowMaxHeight: double.infinity,
          columns: [
            col('Rating', numeric: true),
            col('Agency'),
            col('Name'),
            col('Date'),
            const DataColumn(label: Text('Comment')),
          ],
          rows: [
            for (final r in sorted)
              DataRow(
                cells: [
                  DataCell(_Stars(r['rating'] as int)),
                  DataCell(Text(_agencyName(s, r))),
                  DataCell(
                    Tooltip(
                      message: '${r['author_email']}',
                      child: Text('${r['author_name']}'),
                    ),
                  ),
                  DataCell(Text(fmtDate(r['created'] as int?))),
                  DataCell(
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text('${r['comment']}'),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _card(AppState s, Rec r) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _Stars(r['rating'] as int),
              const Spacer(),
              Text(
                fmtDate(r['created'] as int?),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${r['author_name']} · ${_agencyName(s, r)}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if ('${r['comment']}'.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('${r['comment']}'),
          ],
        ],
      ),
    ),
  );
}

class _Stars extends StatelessWidget {
  final int rating;
  const _Stars(this.rating);

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$rating out of 5 stars',
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 1; i <= 5; i++)
          Icon(
            i <= rating ? Icons.star : Icons.star_border,
            size: 18,
            color: Colors.amber.shade700,
          ),
      ],
    ),
  );
}

class _Summary extends StatelessWidget {
  final List<Rec> rows;
  const _Summary(this.rows);

  @override
  Widget build(BuildContext context) {
    final counts = List.filled(6, 0);
    for (final r in rows) {
      counts[r['rating'] as int]++;
    }
    final avg =
        rows.fold<int>(0, (t, r) => t + (r['rating'] as int)) / rows.length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Wrap(
          spacing: 32,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  avg.toStringAsFixed(1),
                  style: Theme.of(context).textTheme.displaySmall,
                ),
                _Stars(avg.round()),
                Text('${rows.length} response${rows.length == 1 ? '' : 's'}'),
              ],
            ),
            SizedBox(
              width: 240,
              child: Column(
                children: [
                  for (var i = 5; i >= 1; i--)
                    Row(
                      children: [
                        SizedBox(width: 16, child: Text('$i')),
                        Expanded(
                          child: LinearProgressIndicator(
                            value: counts[i] / rows.length,
                            minHeight: 8,
                          ),
                        ),
                        SizedBox(
                          width: 32,
                          child: Text('${counts[i]}', textAlign: TextAlign.end),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
