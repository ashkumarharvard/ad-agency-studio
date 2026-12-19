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
      s.listAll('customers_view', filters: s.agencyFilter(), order: ['name']),
      s.listAll('campaigns', filters: s.agencyFilter()),
      s.listAll('social_accounts_view', filters: s.agencyFilter()),
      // Contact details are visible to managers only.
      s.isManager
          ? s.listAll('customer_contacts_view', filters: s.agencyFilter())
          : Future.value(<Rec>[]),
    ]);
  }

  void _reload() => setState(() => _f = _load());

  Future<void> _edit([Rec? c, Rec? contact]) async {
    final s = AppScope.read(context);
    final name = TextEditingController(text: c?['name'] ?? '');
    final notes = TextEditingController(text: c?['notes'] ?? '');
    final brandGuidelines = TextEditingController(
      text: c?['brand_guidelines'] ?? '',
    );
    final contactName = TextEditingController(
      text: contact?['contact_name'] ?? '',
    );
    final contactEmail = TextEditingController(
      text: contact?['contact_email'] ?? '',
    );
    final contactPhone = TextEditingController(
      text: contact?['contact_phone'] ?? '',
    );
    final fbId = TextEditingController(text: c?['facebook_app_id'] ?? '');
    final ttKey = TextEditingController(text: c?['tiktok_client_key'] ?? '');
    // Secrets are write-only: the fields start empty and only a masked hint is shown.
    final fbSecret = TextEditingController();
    final orKey = TextEditingController();
    final ttSecret = TextEditingController();
    String? savedHint(String field) {
      final hint = '${c?['${field}_hint'] ?? ''}';
      return hint.isEmpty
          ? null
          : 'Saved ($hint). Leave empty to keep it, or type a new value to replace it.';
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(c == null ? 'New customer' : 'Edit customer'),
        content: SizedBox(
          width: 460,
          child: ListView(
            shrinkWrap: true,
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
              TextField(
                controller: brandGuidelines,
                minLines: 2,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Brand guidelines (optional)',
                  helperText: 'Voice, colors, products, do\'s and don\'ts. Added as context to every generation for this customer.',
                  helperMaxLines: 3,
                ),
              ),
              for (final (ctl, label, type) in [
                (contactName, 'Contact name', TextInputType.name),
                (contactEmail, 'Contact email', TextInputType.emailAddress),
                (contactPhone, 'Contact phone', TextInputType.phone),
              ])
                TextField(
                  controller: ctl,
                  keyboardType: type,
                  decoration: InputDecoration(labelText: '$label (optional)'),
                ),
              const SizedBox(height: 16),
              TextField(
                controller: orKey,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: 'OpenRouter API key',
                  helperText: savedHint('openrouter_key') ?? "The customer's own key from openrouter.ai/settings/keys. Generations for this customer are billed to it. Set a spend limit on the key.",
                  helperMaxLines: 3,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                "This customer's developer apps, used to connect its Facebook, Instagram and TikTok accounts.",
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              TextField(
                controller: fbId,
                decoration: const InputDecoration(labelText: 'Meta app ID'),
              ),
              TextField(
                controller: fbSecret,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: 'Meta app secret',
                  helperText: savedHint('facebook_app_secret'),
                  helperMaxLines: 2,
                ),
              ),
              TextField(
                controller: ttKey,
                decoration: const InputDecoration(
                  labelText: 'TikTok client key',
                ),
              ),
              TextField(
                controller: ttSecret,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: 'TikTok client secret',
                  helperText: savedHint('tiktok_client_secret'),
                  helperMaxLines: 2,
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
    );
    if (ok != true || !mounted) return;
    final data = {
      'name': name.text.trim(),
      'notes': notes.text.trim(),
      'brand_guidelines': brandGuidelines.text.trim(),
      // Only edited contact fields are sent, so a contact that failed to load is never blanked.
      for (final (k, ctl) in [
        ('contact_name', contactName),
        ('contact_email', contactEmail),
        ('contact_phone', contactPhone),
      ])
        if (ctl.text.trim() != '${contact?[k] ?? ''}')
          k: ctl.text.trim().isEmpty ? null : ctl.text.trim(),
      'facebook_app_id': fbId.text.trim(),
      'tiktok_client_key': ttKey.text.trim(),
      if (fbSecret.text.trim().isNotEmpty)
        'facebook_app_secret': fbSecret.text.trim(),
      if (ttSecret.text.trim().isNotEmpty)
        'tiktok_client_secret': ttSecret.text.trim(),
      if (orKey.text.trim().isNotEmpty) 'openrouter_key': orKey.text.trim(),
    };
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
          final contacts = {for (final x in d[3]) x['id']: x};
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
                        if (contactSummary(contacts[c['id']]) case final ct
                            when ct.isNotEmpty)
                          'Contact: $ct',
                        '${campaigns.where((x) => x['customer_id'] == c['id']).length} campaign(s)',
                        '${accounts.where((x) => x['customer_id'] == c['id']).length} social account(s)',
                        if ('${c['openrouter_key_hint']}'.isEmpty)
                          'OpenRouter key not set'
                        else
                          'OpenRouter key ${c['openrouter_key_hint']}'
                              '${c['openrouter_usage_month'] == null ? '' : ' · ${money(c['openrouter_usage_month'])} this month'}',
                        if ('${c['facebook_app_id']}'.isEmpty ||
                            '${c['facebook_app_secret_hint']}'.isEmpty)
                          'Meta app not set',
                        if ('${c['tiktok_client_key']}'.isEmpty ||
                            '${c['tiktok_client_secret_hint']}'.isEmpty)
                          'TikTok app not set',
                        if ('${c['notes']}'.isNotEmpty) '${c['notes']}',
                      ].join(' · '),
                    ),
                    trailing: s.isManager
                        ? Wrap(
                            children: [
                              IconButton(
                                tooltip: 'Edit customer',
                                onPressed: () => _edit(c, contacts[c['id']]),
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
