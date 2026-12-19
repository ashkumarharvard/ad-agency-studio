import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../services/openrouter.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _a = AppScope.read(context).agency!;
  late final _name = TextEditingController(text: _a['name']);
  late final _contactName = TextEditingController(
    text: _a['contact_name'] ?? '',
  );
  late final _contactEmail = TextEditingController(
    text: _a['contact_email'] ?? '',
  );
  late final _contactPhone = TextEditingController(
    text: _a['contact_phone'] ?? '',
  );
  late final _defaults = {
    for (final k in ContentKind.values)
      k: _a['default_${k.name}_model'] as String?,
  };

  String? _v(TextEditingController c) =>
      c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    final s = AppScope.read(context);
    await guard(context, () async {
      await s.api('agencies').update(RecordId.integer(_a['id']), {
        'name': _name.text.trim(),
        'contact_name': _v(_contactName),
        'contact_email': _v(_contactEmail),
        'contact_phone': _v(_contactPhone),
        for (final k in ContentKind.values)
          'default_${k.name}_model': _defaults[k],
      });
      await s.reloadAgency();
    }, success: 'Settings saved');
  }

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Agency settings',
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(
                    labelText: 'Agency name',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                for (final (c, label, type) in [
                  (_contactName, 'Contact name', TextInputType.name),
                  (_contactEmail, 'Contact email', TextInputType.emailAddress),
                  (_contactPhone, 'Contact phone', TextInputType.phone),
                ]) ...[
                  TextField(
                    controller: c,
                    keyboardType: type,
                    decoration: InputDecoration(
                      labelText: '$label (optional)',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                for (final k in ContentKind.values) ...[
                  DropdownButtonFormField<String?>(
                    initialValue:
                        (AppScope.of(context).approvedModels[k] ?? []).contains(
                          _defaults[k],
                        )
                        ? _defaults[k]
                        : null,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Default ${k.name} model',
                      helperText: 'Only models approved by the platform admin are listed.',
                      border: const OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('First approved model'),
                      ),
                      for (final m
                          in AppScope.of(context).approvedModels[k] ??
                              const <String>[])
                        DropdownMenuItem(value: m, child: Text(m)),
                    ],
                    onChanged: (v) => setState(() => _defaults[k] = v),
                  ),
                  const SizedBox(height: 16),
                ],
                const SizedBox(height: 24),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: _save,
                    icon: const Icon(Icons.save),
                    label: const Text('Save settings'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
