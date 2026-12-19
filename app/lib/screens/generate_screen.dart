import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../services/openrouter.dart';
import '../state/app_state.dart';
import '../widgets/adaptive.dart';
import '../widgets/common.dart';
import '../widgets/customer_picker.dart';
import '../widgets/media_view.dart';

class GenerateScreen extends StatefulWidget {
  const GenerateScreen({super.key});

  @override
  State<GenerateScreen> createState() => _GenerateScreenState();
}

class _GenerateScreenState extends State<GenerateScreen> {
  static final _modelCache = <ContentKind, List<OpenRouterModel>>{};

  ContentKind _kind = ContentKind.text;
  final _prompt = TextEditingController();
  final _model = TextEditingController();
  List<Rec> _campaigns = [];
  int? _campaignId;
  List<Rec> _customers = [];
  int? _customerId;
  List<OpenRouterModel> _models = [];
  String? _modelError;
  int _duration = 5;
  String _aspect = '16:9';
  bool _busy = false;
  String? _progress;
  GenerationResult? _result;

  /// Unsaved content record for the current result; saved only on confirmation.
  Rec? _pending;
  int? _usageId;
  Rec? _saved;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadCampaigns();
    _selectKind(_kind);
  }

  Future<void> _loadCampaigns() async {
    final s = AppScope.read(context);
    try {
      final all = await s.listAll(
        'campaigns',
        filters: s.agencyFilter(),
        order: ['-created'],
      );
      final links = await s.listAll(
        'campaign_artists',
        filters: s.agencyFilter(),
      );
      final customers = await s.listAll(
        'customers_view',
        filters: s.agencyFilter(),
        order: ['name'],
      );
      final mine = s.isManager
          ? all
          : all
                .where(
                  (c) => links.any(
                    (l) => l['campaign_id'] == c['id'] && l['user'] == s.userId,
                  ),
                )
                .toList();
      if (mounted) {
        setState(() {
          _campaigns = mine.where((c) => c['status'] != 'completed').toList();
          _customers = customers;
          if (customers.length == 1) _customerId ??= customers.first['id'];
        });
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _selectKind(ContentKind kind) async {
    final s = AppScope.read(context);
    setState(() {
      _kind = kind;
      _clearResult();
      _modelError = null;
    });
    _applyModels(s);
    if (_modelCache[kind] != null) return;
    try {
      _modelCache[kind] = await OpenRouterService.listModels(kind);
      if (mounted && _kind == kind) setState(() => _applyModels(s));
    } catch (e) {
      // The approved IDs are still usable without the catalog's names and prices.
      if (mounted)
        setState(
          () => _modelError = 'Model details unavailable: ${errorText(e)}',
        );
    }
  }

  /// Offers only the models a platform admin approved for the selected media type.
  void _applyModels(AppState s) {
    final approved = s.approvedModels[_kind] ?? const [];
    _models = OpenRouterModel.approved(
      _modelCache[_kind] ?? const [],
      approved,
    );
    final preferred = s.agency?['default_${_kind.name}_model'] as String?;
    _model.text = approved.contains(_model.text)
        ? _model.text
        : approved.contains(preferred)
        ? preferred!
        : (approved.firstOrNull ?? '');
  }

  void _clearResult() {
    _result = null;
    _pending = null;
    _usageId = null;
    _saved = null;
  }

  Rec? get _campaign =>
      _campaigns.where((c) => c['id'] == _campaignId).firstOrNull;

  Future<void> _generate() async {
    final s = AppScope.read(context);
    final or = s.openRouter;
    final prompt = _prompt.text.trim();
    final model = _model.text.trim();
    if (or == null) {
      showError(
        context,
        'The agency manager must add an OpenRouter API key in Settings.',
      );
      return;
    }
    if (prompt.isEmpty || model.isEmpty) {
      showError(context, 'Choose a model and enter a prompt.');
      return;
    }
    if (!(s.approvedModels[_kind] ?? const []).contains(model)) {
      showError(
        context,
        'Choose one of the models approved by the platform admin.',
      );
      return;
    }
    if (_customerId == null) {
      showError(context, 'Choose the customer this content is for.');
      return;
    }
    final c = _campaign;
    final context0 = c == null
        ? null
        : 'You are creating advertising content for the campaign "${c['name']}".\n'
              'Campaign objective: ${c['objective']}';
    final fullPrompt = context0 == null
        ? prompt
        : '$context0\n\nRequest: $prompt';

    setState(() {
      _busy = true;
      _clearResult();
      _progress = 'Generating…';
    });
    try {
      final result = switch (_kind) {
        ContentKind.text => await or.generateText(
          model,
          prompt,
          system: context0,
        ),
        ContentKind.image => await or.generateImage(model, fullPrompt),
        ContentKind.video => await or.generateVideo(
          model,
          fullPrompt,
          duration: _duration,
          aspectRatio: _aspect,
          onProgress: (p) {
            if (mounted) setState(() => _progress = 'Video job: $p');
          },
        ),
      };
      final ext = result.mimeType == 'video/mp4'
          ? 'mp4'
          : (result.mimeType ?? 'image/png').split('/').last;
      final record = <String, dynamic>{
        'agency_id': s.agencyId,
        'campaign_id': c?['id'],
        'customer_id': _customerId,
        'user': s.userId,
        'author_email': s.email,
        'kind': _kind.name,
        'source': 'generated',
        'model': model,
        'prompt': prompt,
        'full_prompt': fullPrompt,
        'text_output': result.text,
        if (result.bytes != null)
          'file': {
            'filename':
                '${_kind.name}-${DateTime.now().millisecondsSinceEpoch}.$ext',
            'content_type': result.mimeType,
            'data': base64Encode(result.bytes!),
          },
      };
      // OpenRouter bills every generation, so usage is recorded even if the
      // result is discarded. It is linked to the content once saved.
      final u = result.usage;
      final usageId = recordIdInt(
        await s.api('usage_records').create({
          'agency_id': s.agencyId,
          'campaign_id': c?['id'],
          'user': s.userId,
          'user_email': s.email,
          'kind': _kind.name,
          'model': model,
          'prompt_tokens': u.promptTokens,
          'completion_tokens': u.completionTokens,
          'total_tokens': u.totalTokens == 0
              ? u.promptTokens + u.completionTokens
              : u.totalTokens,
          'cost': u.cost,
          'generation_id': u.generationId,
        }),
      );
      if (mounted) {
        setState(() {
          _result = result;
          _pending = record;
          _usageId = usageId;
        });
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
          _progress = null;
        });
    }
  }

  Future<void> _save() async {
    final s = AppScope.read(context);
    final record = _pending;
    if (record == null) return;
    setState(() => _saving = true);
    final ok = await guard(context, () async {
      final id = recordIdInt(await s.api('contents').create(record));
      if (_usageId != null) {
        await s.api('usage_records').update(RecordId.integer(_usageId!), {
          'content_id': id,
        });
      }
      if (mounted) {
        setState(() {
          _saved = {'id': id};
          _pending = null;
        });
      }
    }, success: 'Saved to the shared library');
    if (!ok && mounted) setState(() {});
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _discard() async {
    if (!await confirm(
      context,
      'Discard this result? It will not be saved to the library. Its cost is still recorded.',
    )) {
      return;
    }
    if (mounted) setState(_clearResult);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final theme = Theme.of(context);
    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (s.openRouter == null || s.openRouterKeyIsPlaceholder)
          Card(
            color: theme.colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                s.openRouter == null
                    ? 'This agency has no OpenRouter API key. A manager can add one in Settings.'
                    : 'This agency still uses the FAKE placeholder OpenRouter key. A manager must replace it in Settings.',
              ),
            ),
          ),
        SegmentedButton<ContentKind>(
          segments: const [
            ButtonSegment(
              value: ContentKind.text,
              icon: Icon(Icons.notes),
              label: Text('Text'),
            ),
            ButtonSegment(
              value: ContentKind.image,
              icon: Icon(Icons.image_outlined),
              label: Text('Image'),
            ),
            ButtonSegment(
              value: ContentKind.video,
              icon: Icon(Icons.movie_outlined),
              label: Text('Video'),
            ),
          ],
          selected: {_kind},
          onSelectionChanged: _busy ? null : (v) => _selectKind(v.first),
        ),
        const SizedBox(height: 16),
        CustomerCampaignPicker(
          customers: _customers,
          campaigns: _campaigns,
          customerId: _customerId,
          campaignId: _campaignId,
          // A result is saved under the customer and campaign it was generated for.
          enabled: !_busy && _pending == null,
          border: const OutlineInputBorder(),
          onChanged: (cu, ca) => setState(() {
            _customerId = cu;
            _campaignId = ca;
          }),
        ),
        if (_campaign != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Objective added as context: ${_campaign!['objective']}',
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, c) => DropdownMenu<String>(
            controller: _model,
            width: c.maxWidth,
            enableFilter: true,
            requestFocusOnTap: true,
            menuHeight: 360,
            label: const Text('OpenRouter model'),
            helperText: _models.isEmpty
                ? 'No ${_kind.name} models approved yet. Ask the platform admin.'
                : _modelError ??
                      '${_models.length} approved ${_kind.name} models',
            dropdownMenuEntries: [
              for (final m in _models)
                DropdownMenuEntry(
                  value: m.id,
                  label: m.id,
                  labelWidget: Text(m.name),
                  trailingIcon: m.pricing.isEmpty
                      ? null
                      : Text(m.pricing, style: theme.textTheme.bodySmall),
                ),
            ],
          ),
        ),
        if (_kind == ContentKind.video) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: _duration,
                  decoration: const InputDecoration(
                    labelText: 'Duration (s)',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final d in [4, 5, 6, 8, 10])
                      DropdownMenuItem(value: d, child: Text('$d')),
                  ],
                  onChanged: (v) => setState(() => _duration = v!),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _aspect,
                  decoration: const InputDecoration(
                    labelText: 'Aspect ratio',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final a in ['16:9', '9:16', '1:1'])
                      DropdownMenuItem(value: a, child: Text(a)),
                  ],
                  onChanged: (v) => setState(() => _aspect = v!),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _prompt,
          minLines: 4,
          maxLines: 10,
          decoration: const InputDecoration(
            labelText: 'Prompt',
            hintText: 'Describe the ad content you want…',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : _generate,
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_awesome),
          label: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(_progress ?? 'Generate'),
          ),
        ),
      ],
    );

    final result = _result == null
        ? const SizedBox()
        : Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Result', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 16,
                    children: [
                      Text(
                        'Tokens: ${tokens(_result!.usage.totalTokens == 0 ? _result!.usage.promptTokens + _result!.usage.completionTokens : _result!.usage.totalTokens)}',
                      ),
                      Text('Cost: ${money(_result!.usage.cost)}'),
                    ],
                  ),
                  const Divider(),
                  if (_result!.text != null) SelectableText(_result!.text!),
                  if (_result!.bytes != null && _kind == ContentKind.image)
                    Image.memory(_result!.bytes!),
                  if (_result!.bytes != null && _kind == ContentKind.video)
                    BytesVideo(bytes: _result!.bytes!),
                  const SizedBox(height: 12),
                  if (_saved != null)
                    Row(
                      children: [
                        Icon(
                          Icons.check_circle,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text('Saved to library as #${_saved!['id']}'),
                      ],
                    )
                  else if (_pending != null) ...[
                    Text(
                      'Not saved yet. Save it to share it with your agency.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _saving ? null : _save,
                          icon: const Icon(Icons.save_alt),
                          label: const Text('Save to library'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _saving ? null : _discard,
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Discard'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          );

    return PageScaffold(
      title: 'Generate content',
      child: LayoutBuilder(
        builder: (context, c) {
          // Supporting-pane layout: the result sits beside the form on expanded windows.
          if (WindowSize.of(context).twoPane) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 460,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: form,
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: result,
                  ),
                ),
              ],
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [form, const SizedBox(height: 16), result],
          );
        },
      ),
    );
  }
}
