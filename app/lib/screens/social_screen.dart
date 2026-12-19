import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';
import 'package:url_launcher/url_launcher.dart';

import 'dart:convert';

import '../state/app_state.dart';
import '../widgets/common.dart';

const _idHelp = {
  'facebook': 'Facebook Page ID',
  'instagram': 'Instagram Business account ID',
  'tiktok': 'TikTok open_id (optional)',
};

const _tokenHelp = {
  'facebook': 'Page access token (pages_manage_posts)',
  'instagram': 'Access token (instagram_content_publish)',
  'tiktok': 'User access token (video.publish)',
};

class SocialScreen extends StatefulWidget {
  const SocialScreen({super.key});

  @override
  State<SocialScreen> createState() => _SocialScreenState();
}

class _SocialScreenState extends State<SocialScreen> {
  late Future<List<Rec>> _f = _load();
  List<Rec> _customers = [];
  int? _customerId;

  Future<List<Rec>> _load() async {
    final s = AppScope.read(context);
    final r = await Future.wait([
      s.listAll('customers_view', filters: s.agencyFilter(), order: ['name']),
      s.listAll(
        'social_accounts_view',
        filters: s.agencyFilter(),
        order: ['platform', 'account_name'],
      ),
    ]);
    _customers = r[0];
    if (!_customers.any((c) => c['id'] == _customerId)) {
      _customerId = _customers.firstOrNull?['id'];
    }
    return r[1];
  }

  bool _needCustomer() {
    if (_customerId != null) return false;
    showError(context, 'Add a customer under Customers first.');
    return true;
  }

  void _reload() => setState(() => _f = _load());

  Future<void> _edit([Rec? a]) async {
    if (a == null && _needCustomer()) return;
    final s = AppScope.read(context);
    var platform = '${a?['platform'] ?? 'facebook'}';
    final name = TextEditingController(text: a?['account_name'] ?? '');
    final ext = TextEditingController(text: a?['external_id'] ?? '');
    // Tokens are write-only; the app only learns whether one is saved.
    final token = TextEditingController();
    final tokenSaved = a?['token_saved'] == 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(a == null ? 'Add social account' : 'Edit social account'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: platform,
                  decoration: const InputDecoration(labelText: 'Platform'),
                  items: [
                    for (final p in ['facebook', 'instagram', 'tiktok'])
                      DropdownMenuItem(
                        value: p,
                        child: Row(
                          children: [
                            Icon(platformIcons[p], size: 18),
                            const SizedBox(width: 8),
                            Text(p),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (v) => set(() => platform = v!),
                ),
                TextField(
                  controller: name,
                  decoration: const InputDecoration(
                    labelText: 'Display name (e.g. client brand page)',
                  ),
                ),
                TextField(
                  controller: ext,
                  decoration: InputDecoration(labelText: _idHelp[platform]),
                ),
                TextField(
                  controller: token,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: _tokenHelp[platform],
                    helperText: tokenSaved
                        ? 'Saved. Leave empty to keep it, or paste a new token to replace it.'
                        : null,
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
    final data = {
      'platform': platform,
      'account_name': name.text.trim(),
      'external_id': ext.text.trim(),
      if (token.text.trim().isNotEmpty) 'access_token': token.text.trim(),
    };
    final saved = await guard(context, () async {
      if (a == null) {
        await s.api('social_accounts').create({
          ...data,
          'agency_id': s.agencyId,
          'customer_id': _customerId,
          'created_by': s.userId,
        });
      } else {
        await s.api('social_accounts').update(RecordId.integer(a['id']), data);
      }
    }, success: 'Social account saved');
    if (saved) _reload();
  }

  /// Starts the OAuth "Connect account" flow handled by the TrailBase handlers.
  Future<void> _connect(String platform) async {
    if (_needCustomer()) return;
    final s = AppScope.read(context);
    await guard(context, () async {
      final resp = await s.client.fetch(
        '/api/agency/oauth/$platform/start',
        method: Method.post,
        body: jsonEncode({'agency_id': s.agencyId, 'customer_id': _customerId}),
      );
      final url = jsonDecode(resp.body)['url'] as String;
      await launchUrl(Uri.parse(url), webOnlyWindowName: '_blank');
    }, success: 'Finish signing in on the new tab, then press Reload.');
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return PageScaffold(
      title: 'Social accounts',
      actions: [
        IconButton(
          tooltip: 'Reload',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
        const SizedBox(width: 8),
        FilledButton.tonalIcon(
          onPressed: () => _connect('facebook'),
          icon: Icon(platformIcons['facebook']),
          label: const Text('Connect Facebook & Instagram'),
        ),
        const SizedBox(width: 8),
        FilledButton.tonalIcon(
          onPressed: () => _connect('tiktok'),
          icon: Icon(platformIcons['tiktok']),
          label: const Text('Connect TikTok'),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: () => _edit(),
          icon: const Icon(Icons.add),
          label: const Text('Add manually'),
        ),
      ],
      child: FutureView<List<Rec>>(
        future: _f,
        onRetry: _reload,
        builder: (context, all) {
          if (_customers.isEmpty) {
            return const Center(
              child: Text(
                'Add a customer under Customers first. Social accounts belong to a customer.',
              ),
            );
          }
          final rows = all
              .where((a) => a['customer_id'] == _customerId)
              .toList();
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: DropdownButtonFormField<int>(
                  initialValue: _customerId,
                  decoration: const InputDecoration(
                    labelText: 'Customer',
                    helperText:
                        'Connect and add accounts for the selected customer.',
                  ),
                  items: [
                    for (final c in _customers)
                      DropdownMenuItem(
                        value: c['id'] as int,
                        child: Text('${c['name']}'),
                      ),
                  ],
                  onChanged: (v) => setState(() => _customerId = v),
                ),
              ),
              const SizedBox(height: 16),
              if (rows.isEmpty)
                const Text(
                  'No social accounts for this customer yet. Connect or add its Facebook, Instagram or TikTok accounts.',
                ),
              for (final a in rows)
                Card(
                  child: ListTile(
                    leading: Icon(platformIcons[a['platform']]),
                    title: Text('${a['account_name']}'),
                    subtitle: Text(
                      '${a['platform']} · ID ${a['external_id'] ?? '-'} · token ${a['token_saved'] == 1 ? 'saved' : 'missing'}',
                    ),
                    trailing: Wrap(
                      children: [
                        IconButton(
                          tooltip: 'Edit',
                          onPressed: () => _edit(a),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                        IconButton(
                          tooltip: 'Delete',
                          onPressed: () async {
                            if (!await confirm(
                              context,
                              'Delete ${a['account_name']}? Scheduled posts for it are removed.',
                            )) {
                              return;
                            }
                            if (!context.mounted) return;
                            if (await guard(
                              context,
                              () => s
                                  .api('social_accounts')
                                  .delete(RecordId.integer(a['id'])),
                            )) {
                              _reload();
                            }
                          },
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
