import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../state/app_state.dart';
import '../widgets/common.dart';

/// Customers (brands) of the agency. Each has its own campaigns and social accounts.
class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  late Future<List<List<Rec>>> _f = _load();

  Future<List<List<Rec>>> _load() {
    final s = AppScope.read(context);
    return Future.wait([
      s.listAll('customers', filters: s.agencyFilter(), order: ['name']),
      s.listAll('campaigns', filters: s.agencyFilter()),
      s.listAll('social_accounts_view', filters: s.agencyFilter()),
    ]);
  }

  void _reload() => setState(() => _f = _load());

  Future<void> _edit([Rec? c]) async {
    final s = AppScope.read(context);
    final name = TextEditingController(text: c?['name'] ?? '');
    final notes = TextEditingController(text: c?['notes'] ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(c == null ? 'New customer' : 'Edit customer'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Customer name'),
              ),
              TextField(
                controller: notes,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Notes'),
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
    );
    if (ok != true || !mounted) return;
    final data = {'name': name.text.trim(), 'notes': notes.text.trim()};
    final saved = await guard(context, () async {
      if (c == null) {
        await s.api('customers').create({
          ...data,
          'agency_id': s.agencyId,
          'created_by': s.userId,
        });
      } else {
        await s.api('customers').update(RecordId.integer(c['id']), data);
      }
    }, success: 'Customer saved');
    if (saved) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return PageScaffold(
      title: 'Customers',
      actions: [
        if (s.isManager)
          FilledButton.icon(
            onPressed: () => _edit(),
            icon: const Icon(Icons.add),
            label: const Text('New customer'),
          ),
      ],
      child: FutureView<List<List<Rec>>>(
        future: _f,
        onRetry: _reload,
        builder: (context, d) {
          final (customers, campaigns, accounts) = (d[0], d[1], d[2]);
          if (customers.isEmpty) {
            return Center(
              child: Text(
                s.isManager
                    ? 'No customers yet. Add the brands this agency works for; campaigns and social accounts belong to a customer.'
                    : 'No customers yet.',
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final c in customers)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.storefront_outlined),
                    title: Text('${c['name']}'),
                    subtitle: Text(
                      [
                        '${campaigns.where((x) => x['customer_id'] == c['id']).length} campaign(s)',
                        '${accounts.where((x) => x['customer_id'] == c['id']).length} social account(s)',
                        if ('${c['notes']}'.isNotEmpty) '${c['notes']}',
                      ].join(' · '),
                    ),
                    trailing: s.isManager
                        ? Wrap(
                            children: [
                              IconButton(
                                tooltip: 'Edit customer',
                                onPressed: () => _edit(c),
                                icon: const Icon(Icons.edit_outlined),
                              ),
                              IconButton(
                                tooltip: 'Delete customer',
                                onPressed: () async {
                                  if (!await confirm(
                                    context,
                                    'Delete ${c['name']}? Its campaigns, social accounts and scheduled posts are removed too.',
                                  )) {
                                    return;
                                  }
                                  if (!context.mounted) return;
                                  if (await guard(
                                    context,
                                    () => s
                                        .api('customers')
                                        .delete(RecordId.integer(c['id'])),
                                  )) {
                                    _reload();
                                  }
                                },
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          )
                        : null,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
