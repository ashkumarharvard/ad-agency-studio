import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../config.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';

const _fields = [
  (
    'public_url',
    'Public URL of this deployment',
    'e.g. https://studio.example.com. Used for OAuth callbacks and Instagram media links.',
    false,
  ),
  ('stripe_webhook_secret', 'Stripe webhook signing secret', 'whsec_…', true),
  (
    'facebook_app_id',
    'Meta app ID',
    'For Facebook and Instagram "Connect account".',
    false,
  ),
  ('facebook_app_secret', 'Meta app secret', '', true),
  (
    'tiktok_client_key',
    'TikTok client key',
    'For TikTok "Connect account".',
    false,
  ),
  ('tiktok_client_secret', 'TikTok client secret', '', true),
  ('facebook_graph_base', 'Facebook Graph API base URL', '', false),
  ('tiktok_api_base', 'TikTok API base URL', '', false),
];

/// Platform-wide settings shared by all agencies (platform admins only).
class PlatformSettingsScreen extends StatefulWidget {
  const PlatformSettingsScreen({super.key});

  @override
  State<PlatformSettingsScreen> createState() => _PlatformSettingsScreenState();
}

class _PlatformSettingsScreenState extends State<PlatformSettingsScreen> {
  final _c = {for (final f in _fields) f.$1: TextEditingController()};
  final _shown = <String>{};

  /// Masked hints of saved secrets; the secrets themselves are never sent to the app.
  final _hints = <String, String>{};
  late Future<void> _f = _load();
  String _handlers = 'checking…';

  Future<void> _load() async {
    final s = AppScope.read(context);
    final r = await s.api('platform_settings_view').read(RecordId.integer(1));
    for (final f in _fields) {
      if (f.$4) {
        _c[f.$1]!.clear();
        _hints[f.$1] = '${r['${f.$1}_hint'] ?? ''}';
      } else {
        _c[f.$1]!.text = '${r[f.$1] ?? ''}';
      }
    }
    try {
      await s.client.fetch('/api/agency/health');
      _handlers = 'running';
    } catch (e) {
      _handlers = 'not reachable (${errorText(e)})';
    }
  }

  Future<void> _save() async {
    final s = AppScope.read(context);
    final saved = await guard(context, () async {
      await s.api('platform_settings').update(RecordId.integer(1), {
        for (final f in _fields)
          // Empty secret fields keep the saved secret.
          if (!f.$4 || _c[f.$1]!.text.trim().isNotEmpty)
            f.$1: _c[f.$1]!.text.trim(),
        'updated': toEpoch(DateTime.now()),
      });
    }, success: 'Platform settings saved');
    if (saved) setState(() => _f = _load());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = _c['public_url']!.text.trim().isEmpty
        ? trailbaseUrl
        : _c['public_url']!.text.trim().replaceAll(RegExp(r'/$'), '');
    return PageScaffold(
      title: 'Platform settings',
      child: FutureView<bool>(
        future: _f.then((_) => true),
        onRetry: () => setState(() => _f = _load()),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'TrailBase handlers: $_handlers',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  for (final f in _fields) ...[
                    TextField(
                      controller: _c[f.$1],
                      obscureText: f.$4 && !_shown.contains(f.$1),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: f.$2,
                        helperText: f.$4 && (_hints[f.$1] ?? '').isNotEmpty
                            ? 'Saved (${_hints[f.$1]}). Leave empty to keep it, or type a new value to replace it.'
                            : (f.$3.isEmpty ? null : f.$3),
                        border: const OutlineInputBorder(),
                        suffixIcon: f.$4
                            ? IconButton(
                                icon: Icon(
                                  _shown.contains(f.$1)
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                ),
                                onPressed: () => setState(
                                  () => _shown.contains(f.$1)
                                      ? _shown.remove(f.$1)
                                      : _shown.add(f.$1),
                                ),
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: _save,
                      icon: const Icon(Icons.save),
                      label: const Text('Save'),
                    ),
                  ),
                  const Divider(height: 32),
                  Text(
                    'Register these URLs with your providers',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    'Stripe webhook: $base/api/agency/stripe/webhook\n'
                    'Meta OAuth redirect: $base/api/agency/oauth/facebook/callback\n'
                    'TikTok OAuth redirect: $base/api/agency/oauth/tiktok/callback',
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
