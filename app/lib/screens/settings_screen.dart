import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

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
  late final _key = TextEditingController(text: _a['openrouter_key'] ?? '');
  late final _text = TextEditingController(text: _a['default_text_model'] ?? '');
  late final _image =
      TextEditingController(text: _a['default_image_model'] ?? '');
  late final _video =
      TextEditingController(text: _a['default_video_model'] ?? '');
  bool _showKey = false;

  String? _v(TextEditingController c) =>
      c.text.trim().isEmpty ? null : c.text.trim();

  Future<void> _save() async {
    final s = AppScope.read(context);
    await guard(context, () async {
      await s.api('agencies').update(RecordId.integer(_a['id']), {
        'name': _name.text.trim(),
        'openrouter_key': _v(_key),
        'default_text_model': _v(_text),
        'default_image_model': _v(_image),
        'default_video_model': _v(_video),
      });
      await s.reloadAgency();
    }, success: 'Settings saved');
  }

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Agency settings',
      child: ListView(padding: const EdgeInsets.all(16), children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                  controller: _name,
                  decoration: const InputDecoration(
                      labelText: 'Agency name', border: OutlineInputBorder())),
              const SizedBox(height: 16),
              TextField(
                controller: _key,
                obscureText: !_showKey,
                decoration: InputDecoration(
                  labelText: 'OpenRouter API key',
                  helperText:
                      'Used by every member of this agency for generation. Set a spend limit on the key in OpenRouter.',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
                    onPressed: () => setState(() => _showKey = !_showKey),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                  controller: _text,
                  decoration: const InputDecoration(
                      labelText: 'Default text model',
                      hintText: 'e.g. openai/gpt-4o-mini',
                      border: OutlineInputBorder())),
              const SizedBox(height: 16),
              TextField(
                  controller: _image,
                  decoration: const InputDecoration(
                      labelText: 'Default image model',
                      border: OutlineInputBorder())),
              const SizedBox(height: 16),
              TextField(
                  controller: _video,
                  decoration: const InputDecoration(
                      labelText: 'Default video model',
                      border: OutlineInputBorder())),
              const SizedBox(height: 24),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                    onPressed: _save,
                    icon: const Icon(Icons.save),
                    label: const Text('Save settings')),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}
