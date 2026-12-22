import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../services/creative.dart';
import '../services/openrouter.dart';
import '../state/app_state.dart';
import '../widgets/adaptive.dart';
import '../widgets/attachment_bar.dart';
import '../widgets/common.dart';
import '../widgets/customer_picker.dart';
import '../widgets/generation_controls.dart';
import '../widgets/media_view.dart';

class GenerateScreen extends StatefulWidget {
  const GenerateScreen({super.key});

  @override
  State<GenerateScreen> createState() => _GenerateScreenState();
}

const _noKey =
    'This customer has no OpenRouter API key yet. A manager adds it under Customers > Edit; '
    'OpenRouter then bills this customer\'s usage to its own key.';

class _GenerateScreenState extends State<GenerateScreen> {
  static final _modelCache = <ContentKind, List<OpenRouterModel>>{};

  /// Kinds whose catalog this screen fetched itself, so a cached one is refreshed at most once.
  final _fetched = <ContentKind>{};

  ContentKind _kind = ContentKind.text;
  final _prompt = TextEditingController();
  final _model = TextEditingController();
  List<Rec> _campaigns = [];
  int? _campaignId;

  /// The chosen campaign's spend against its budget (campaign_spend_view).
  Rec? _spend;
  List<Rec> _customers = [];
  int? _customerId;
  List<OpenRouterModel> _models = [];
  String? _modelError;
  final _settings = GenSettings();
  Attachment? _attachment;

  /// Average billed cost of recent image generations, by model, for the estimate.
  final _recentImageCost = <String, double?>{};
  bool _busy = false;
  String? _progress;
  GenerationResult? _result;

  /// Unsaved content record for the current result; saved only on confirmation.
  Rec? _pending;
  int? _usageId;
  Usage? _unrecorded;
  Rec? _saved;
  bool _saving = false;

  /// Video jobs of this user that finished (or may finish) without being saved.
  List<Rec> _resumable = [];

  late final AppState _app;

  @override
  void initState() {
    super.initState();
    _app = AppScope.read(context);
    _loadCampaigns();
    _loadResumable();
    _selectKind(_kind);
  }

  Future<void> _loadResumable() async {
    final s = AppScope.read(context);
    final since = toEpoch(DateTime.now().subtract(const Duration(days: 2)));
    try {
      final rows = await s.listAll(
        'usage_records',
        filters: [
          ...s.agencyFilter(),
          Filter(column: 'kind', value: 'video'),
          Filter(column: 'dismissed', value: '0'),
        ],
        order: ['-created'],
      );
      final mine = rows
          .where(
            (r) =>
                r['user'] == s.userId &&
                r['content_id'] == null &&
                (r['job_id'] ?? '') != '' &&
                ['started', 'succeeded'].contains(r['status']) &&
                (r['created'] as int) >= since &&
                r['id'] != _usageId,
          )
          .toList();
      if (mounted) setState(() => _resumable = mine);
    } catch (_) {
      // Resuming is a convenience; the reconciliation job still records the cost.
    }
  }

  /// Writes to the usage row, retrying briefly so a network blip does not lose the cost.
  Future<bool> _updateUsage(int id, Map<String, dynamic> data) async {
    // Runs after awaits that may outlive this screen; billed costs must still be written.
    final s = _app;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await s.api('usage_records').update(RecordId.integer(id), data);
        return true;
      } catch (_) {
        await Future.delayed(Duration(seconds: 1 << attempt));
      }
    }
    return false;
  }

  Future<void> _recordUsage(int id, Usage u) async {
    var ok = await _updateUsage(id, {...u.toRecord(), 'status': 'succeeded'});
    if (!ok) {
      // The server may have finished the row already (e.g. a resumed video job).
      try {
        final r = await _app.api('usage_records').read(RecordId.integer(id));
        ok = r['status'] != 'started';
      } catch (_) {}
    }
    if (mounted) setState(() => _unrecorded = ok ? null : u);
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
    await _loadCatalog(kind);
  }

  /// Fetches the model catalog (names, prices, capabilities) once per kind.
  Future<void> _loadCatalog(ContentKind kind) async {
    final s = _app;
    final cached = _modelCache[kind];
    final approved = s.approvedModels[kind] ?? const <String>[];
    // Refetch a cached catalog once if it lacks an approved model, e.g. one added to OpenRouter since.
    if (cached != null &&
        (_fetched.contains(kind) ||
            approved.every((id) => cached.any((m) => m.id == id)))) {
      return;
    }
    _fetched.add(kind);
    try {
      _modelCache[kind] = await OpenRouterService.listModels(kind);
      if (mounted && _kind == kind) setState(() => _applyModels(s));
    } catch (e) {
      // The approved IDs are still usable without the catalog's names and prices.
      if (mounted) {
        setState(
          () => _modelError = 'Model details unavailable: ${errorText(e)}',
        );
      }
    }
  }

  /// Offers only the models a platform admin approved for the selected media type.
  void _applyModels(AppState s) {
    final catalog = _modelCache[_kind] ?? const <OpenRouterModel>[];
    final all = s.approvedModels[_kind] ?? const <String>[];
    // Hide approved models OpenRouter no longer offers, but only once this screen has
    // fetched the catalog itself; a cached one may predate a newly approved model.
    final verified = _fetched.contains(_kind);
    final approved = [
      for (final id in all)
        if (catalog.isEmpty || !verified || catalog.any((m) => m.id == id)) id,
    ];
    if (!verified && approved.any((id) => !catalog.any((m) => m.id == id))) {
      _loadCatalog(_kind);
    }
    _models = OpenRouterModel.approved(catalog, approved);
    final preferred = s.agency?['default_${_kind.name}_model'] as String?;
    _model.text = approved.contains(_model.text)
        ? _model.text
        : approved.contains(preferred)
        ? preferred!
        : (approved.firstOrNull ?? '');
    // Without the model's catalog entry its audio support is unknown, so keep the choice.
    final audio = _settings.audio;
    _settings.fit(_kind, _caps);
    if (!catalog.any((m) => m.id == _model.text)) _settings.audio = audio;
    _loadRecentCost();
  }

  ModelCaps get _caps =>
      _models.where((m) => m.id == _model.text).firstOrNull?.caps ??
      ModelCaps.none;

  /// Why the attached photo can't be sent with the selected model, if it can't.
  String? get _attachWarning {
    if (_attachment == null || _modelCache[_kind] == null) return null;
    if (_caps.imageInputs > 0) return null;
    final able = [
      for (final m in _models)
        if (m.caps.imageInputs > 0) m.name,
    ];
    return able.isEmpty
        ? 'None of the approved ${_kind.name} models accept a photo. Remove it, or ask the platform admin to approve one that does.'
        : 'This model can\'t use the attached photo. Choose ${able.join(', ')}, or remove the photo.';
  }

  Rec? get _customer =>
      _customers.where((c) => c['id'] == _customerId).firstOrNull;

  String? get _brief => creativeBrief(customer: _customer, campaign: _campaign);

  /// [refresh] reloads a known average, keeping it until the new one arrives.
  Future<void> _loadRecentCost({String? model, bool refresh = false}) async {
    model ??= _model.text;
    if (_kind != ContentKind.image ||
        (!refresh && _recentImageCost.containsKey(model))) {
      return;
    }
    _recentImageCost.putIfAbsent(model, () => null);
    try {
      final rows = await _app
          .api('usage_records')
          .list(
            pagination: Pagination(limit: 5),
            filters: [
              ..._app.agencyFilter(),
              Filter(column: 'model', value: model),
              Filter(column: 'status', value: 'succeeded'),
            ],
            order: ['-created'],
          );
      final costs = [
        for (final r in rows.records)
          if (((r['billed_cost'] ?? r['cost']) as num?) case final c?
              when c > 0)
            c.toDouble(),
      ];
      if (mounted) {
        setState(
          () => _recentImageCost[model!] = costs.isEmpty
              ? null
              : costs.reduce((a, b) => a + b) / costs.length,
        );
      }
    } catch (_) {
      // The estimate is optional.
    }
  }

  void _clearResult() {
    _result = null;
    _pending = null;
    _usageId = null;
    _unrecorded = null;
    _saved = null;
  }

  Rec? get _campaign =>
      _campaigns.where((c) => c['id'] == _campaignId).firstOrNull;

  Future<void> _loadSpend() async {
    final id = _campaignId;
    Rec? spend;
    if (id != null) {
      try {
        spend = await _app
            .api('campaign_spend_view')
            .read(RecordId.integer(id));
      } catch (_) {
        // The server still enforces the budget.
      }
    }
    if (mounted && id == _campaignId) setState(() => _spend = spend);
  }

  ({double usd, bool upTo})? get _estimateNow => estimateCost(
    _kind,
    _caps,
    _settings,
    promptChars: _prompt.text.length + (_brief?.length ?? 0) + 200,
    recentImageCost: _recentImageCost[_model.text],
  );

  /// Why the campaign budget can't cover a generation costing [usd], or null if it can.
  String? _overBudget(double? usd) {
    final b = budgetOf(_spend);
    if (b == null) return null;
    if (b.left <= 0) {
      return 'This campaign has used its budget (${money(b.spent)} of ${money(b.budget)}). '
          'A manager can raise it on the Campaigns page.';
    }
    if ((usd ?? 0) > b.left + 1e-9) {
      return 'The estimated cost (${money(usd!)}) is more than the ${money(b.left)} '
          "left in this campaign's budget. Choose a cheaper model or setting, "
          'or ask a manager to raise the budget.';
    }
    return null;
  }

  Future<void> _generate() async {
    final s = AppScope.read(context);
    final prompt = _prompt.text.trim();
    final model = _model.text.trim();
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
    if (_attachWarning case final w?) {
      showError(context, w);
      return;
    }
    // Fixed before the await, so the key's customer is the one the cost is recorded for.
    final customerId = _customerId!;
    final c = _campaign;
    final OpenRouterService? or;
    try {
      or = await s.openRouterFor(customerId);
    } catch (e) {
      if (mounted) showError(context, e);
      return;
    }
    if (or == null) {
      if (mounted) showError(context, _noKey);
      return;
    }
    if (!mounted) return;
    if (c != null) {
      await _loadSpend();
      if (!mounted) return;
      if (_prompt.text.trim() != prompt ||
          _model.text.trim() != model ||
          _campaignId != c['id']) {
        showError(
          context,
          'The form changed while checking the budget. Press Generate again.',
        );
        return;
      }
    }
    // After the last await, so it matches the settings sent to OpenRouter.
    final estimate = _estimateNow?.usd;
    if (c != null) {
      if (_overBudget(estimate) case final reason?) {
        showError(context, reason);
        return;
      }
    }
    final kind = _kind;
    final caps = _caps;
    final att = _attachment;
    final settings = {
      ..._settings.toJson(kind),
      if (att != null) 'reference': att.name,
    };
    final composed = composePrompt(
      kind,
      prompt,
      _settings,
      brief: _brief,
      attached: att != null,
    );
    final context0 = composed.system;
    final fullPrompt = context0 == null
        ? composed.prompt
        : '$context0\n\nRequest: $prompt';

    setState(() {
      _busy = true;
      _clearResult();
      _progress = 'Recording…';
    });
    // Outbox: the usage row exists before OpenRouter is called, so a closed tab or a
    // failed write can't lose a billed generation. The server reconciles it later.
    final int usageId;
    try {
      usageId = recordIdInt(
        await s.api('usage_records').create({
          'agency_id': s.agencyId,
          'customer_id': customerId,
          'campaign_id': c?['id'],
          'user': s.userId,
          'user_email': s.email,
          'kind': _kind.name,
          'model': model,
          'prompt': prompt,
          'status': 'started',
          'estimated_cost': estimate,
          'request': jsonEncode({
            'full_prompt': fullPrompt,
            'settings': settings,
          }),
        }),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
        final budgeted =
            e is HttpException && e.status == 403 && budgetOf(_spend) != null;
        showError(
          context,
          budgeted
              ? "Generation not started: this campaign's budget does not cover it. "
                    'A manager can raise the budget on the Campaigns page.'
              : 'Generation not started: its cost could not be recorded (${errorText(e)}).',
        );
        if (budgeted) _loadSpend();
      }
      return;
    }
    _usageId = usageId;
    String? jobId;
    if (mounted) setState(() => _progress = 'Generating…');
    try {
      bool accepts(String p) => caps.params.isEmpty || caps.params.contains(p);
      final result = switch (kind) {
        ContentKind.text => await or.generateText(
          model,
          prompt,
          system: context0,
          temperature: accepts('temperature') ? settings['temperature'] : null,
          maxTokens: maxOutputTokens(caps, _settings.length),
          reasoning: caps.params.contains('reasoning'),
          imageUrl: att?.dataUrl,
        ),
        ContentKind.image => await or.generateImage(
          model,
          composed.prompt,
          aspectRatio: settings['aspect_ratio'],
          resolution: settings['resolution'],
          quality: settings['quality'],
          referenceUrl: att?.dataUrl,
        ),
        ContentKind.video => await or.generateVideo(
          model,
          composed.prompt,
          duration: settings['duration'],
          aspectRatio: settings['aspect_ratio'],
          resolution: settings['resolution'],
          generateAudio: caps.audio ? settings['audio'] : null,
          firstFrameUrl: att?.dataUrl,
          onSubmitted: (id) async {
            jobId = id;
            await _updateUsage(usageId, {'job_id': id});
          },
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
        'customer_id': customerId,
        'user': s.userId,
        'author_email': s.email,
        'kind': _kind.name,
        'source': 'generated',
        'model': model,
        'prompt': prompt,
        'full_prompt': fullPrompt,
        'settings': jsonEncode(settings),
        'text_output': result.text,
        'usage_id': usageId,
        if (result.bytes != null)
          'file': {
            'filename':
                '${_kind.name}-${DateTime.now().millisecondsSinceEpoch}.$ext',
            'content_type': result.mimeType,
            'data': base64Encode(result.bytes!),
          },
      };
      if (mounted) {
        setState(() {
          _result = result;
          _pending = record;
        });
      }
      await _recordUsage(usageId, result.usage);
    } on VideoDownloadException catch (e) {
      await _updateUsage(usageId, {
        ...e.usage.toRecord(),
        'status': 'succeeded',
      });
      if (mounted) {
        showError(
          context,
          '${e.message}. The video is billed and listed under "Unfinished videos"; press Resume to download it again.',
        );
      }
    } catch (e) {
      // OpenRouter itself ended the job; timeouts and network errors leave it running.
      final rejected =
          e is OpenRouterException &&
          RegExp(r'^Video generation (failed|cancelled|expired)')
              .hasMatch(e.message);
      // A submitted video job may still finish; the server polls it and records the cost.
      if (jobId == null || rejected) {
        await _updateUsage(usageId, {
          'status': 'failed',
          'error': errorText(e),
        });
      }
      if (mounted) showError(context, e);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
        _loadResumable();
        _loadSpend();
        if (kind == ContentKind.image) {
          _loadRecentCost(model: model, refresh: true);
        }
      }
    }
  }

  /// Continues an unfinished video job and shows its result for saving.
  Future<void> _resume(Rec u) async {
    final s = AppScope.read(context);
    final id = u['id'] as int;
    final OpenRouterService? or;
    try {
      or = await s.openRouterFor(u['customer_id'] as int);
    } catch (e) {
      if (mounted) showError(context, e);
      return;
    }
    if (or == null) {
      if (mounted) showError(context, _noKey);
      return;
    }
    if (!mounted) return;
    final request = jsonDecode(u['request'] as String? ?? '{}') as Map;
    setState(() {
      _busy = true;
      _clearResult();
      _kind = ContentKind.video;
      _modelError = null;
      _customerId = u['customer_id'];
      _campaignId = u['campaign_id'];
      _spend = null;
      _applyModels(s);
      _model.text = '${u['model'] ?? ''}';
      _prompt.text = '${u['prompt'] ?? ''}';
      _settings.load(request['settings'] as Map? ?? request);
      // Without the catalog the caps are unknown; _loadCatalog fits once it arrives.
      if (_modelCache[_kind] != null) _settings.fit(_kind, _caps);
      _usageId = id;
      _progress = 'Resuming video job…';
    });
    _loadCatalog(ContentKind.video);
    try {
      final result = await or.resumeVideo(
        '${u['job_id']}',
        onProgress: (p) {
          if (mounted) setState(() => _progress = 'Video job: $p');
        },
      );
      if (mounted) {
        setState(() {
          _result = result;
          _pending = {
            'agency_id': u['agency_id'],
            'campaign_id': u['campaign_id'],
            'customer_id': u['customer_id'],
            'user': s.userId,
            'author_email': s.email,
            'kind': 'video',
            'source': 'generated',
            'model': u['model'],
            'prompt': u['prompt'],
            'full_prompt': request['full_prompt'] ?? u['prompt'],
            if (request['settings'] != null)
              'settings': jsonEncode(request['settings']),
            'usage_id': id,
            'file': {
              'filename': 'video-${DateTime.now().millisecondsSinceEpoch}.mp4',
              'content_type': 'video/mp4',
              'data': base64Encode(result.bytes!),
            },
          };
        });
      }
      if (u['status'] == 'started') await _recordUsage(id, result.usage);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
        _loadResumable();
      }
    }
  }

  Future<void> _dismiss(Rec u) async {
    if (!await confirm(
      context,
      'Remove this unfinished video from the list? Its cost stays recorded.',
    )) {
      return;
    }
    await _updateUsage(u['id'] as int, {'dismissed': 1});
    _loadResumable();
  }

  Future<void> _save() async {
    final s = AppScope.read(context);
    final record = _pending;
    if (record == null) return;
    setState(() => _saving = true);
    final ok = await guard(context, () async {
      // The content row links its usage row in the same write (server trigger).
      final id = recordIdInt(await s.api('contents').create(record));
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
    final id = _usageId;
    if (mounted) setState(_clearResult);
    if (id != null) await _updateUsage(id, {'dismissed': 1});
  }

  Widget _estimate(ThemeData theme) {
    final e = _estimateNow;
    final text = switch ((e, _kind)) {
      (null, ContentKind.image) =>
        'Estimated cost appears after the first image with this model.',
      (null, _) =>
        'No estimate for this model; the cost is shown after generating.',
      ((usd: final usd, upTo: true)?, _) =>
        'Estimated cost: up to ${money(usd)} (capped by the length setting)',
      ((usd: final usd, upTo: false)?, ContentKind.image) =>
        'Estimated cost: about ${money(usd)} (average of recent images with this model)',
      ((usd: final usd, upTo: false)?, _) =>
        'Estimated cost: about ${money(usd)}',
    };
    final budget = budgetOf(_spend);
    final over = _overBudget(e?.usd);
    final row = Row(
      children: [
        Icon(
          Icons.payments_outlined,
          size: 18,
          color: theme.colorScheme.primary,
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
      ],
    );
    if (budget == null) return row;
    final color = over == null ? null : theme.colorScheme.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        row,
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.account_balance_wallet_outlined,
              size: 18,
              color: color ?? theme.colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                over ?? budget.text,
                style: theme.textTheme.bodySmall?.copyWith(color: color),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    AppScope.of(context);
    final theme = Theme.of(context);
    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_customerId != null &&
            '${_customers.where((c) => c['id'] == _customerId).firstOrNull?['openrouter_key_hint'] ?? ''}'
                .isEmpty)
          Card(
            color: theme.colorScheme.errorContainer,
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text(_noKey),
            ),
          ),
        if (_resumable.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Unfinished videos', style: theme.textTheme.titleSmall),
                  Text(
                    'These video jobs were started but not saved. Resume one to download and save it.',
                    style: theme.textTheme.bodySmall,
                  ),
                  for (final u in _resumable)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: const Icon(Icons.movie_outlined),
                      title: Text(
                        '${u['prompt']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${fmtDateTime(u['created'])} · ${u['status'] == 'started' ? 'in progress' : 'ready'}',
                      ),
                      trailing: Wrap(
                        children: [
                          TextButton(
                            onPressed: _busy || _pending != null
                                ? null
                                : () => _resume(u),
                            child: const Text('Resume'),
                          ),
                          IconButton(
                            tooltip: 'Remove from list',
                            onPressed: _busy ? null : () => _dismiss(u),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                ],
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
          onChanged: (cu, ca) {
            setState(() {
              _customerId = cu;
              if (_campaignId != ca) _spend = null;
              _campaignId = ca;
              if (_attachment?.customerId case final id? when id != cu) {
                _attachment = null;
              }
            });
            _loadSpend();
          },
        ),
        if (_brief case final brief?)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            leading: const Icon(Icons.campaign_outlined),
            title: const Text('Creative brief added to the prompt'),
            subtitle: Text(
              'From the customer and campaign. Edit it under Customers or Campaigns.',
              style: theme.textTheme.bodySmall,
            ),
            expandedAlignment: Alignment.centerLeft,
            children: [SelectableText(brief, style: theme.textTheme.bodySmall)],
          ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, c) => DropdownMenu<String>(
            controller: _model,
            width: c.maxWidth,
            onSelected: (_) => setState(() {
              _settings.fit(_kind, _caps);
              _loadRecentCost();
            }),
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
        const SizedBox(height: 16),
        GenerationControls(
          kind: _kind,
          caps: _caps,
          settings: _settings,
          enabled: !_busy,
          onChanged: () => setState(() {}),
        ),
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
        AttachmentBar(
          attachment: _attachment,
          customerId: _customerId,
          enabled: !_busy,
          warning: _attachWarning,
          onChanged: (a) => setState(() => _attachment = a),
        ),
        const SizedBox(height: 8),
        _estimate(theme),
        const SizedBox(height: 8),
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
                      Text('Tokens: ${tokens(_result!.usage.tokens)}'),
                      Text('Cost: ${money(_result!.usage.cost)}'),
                    ],
                  ),
                  Text(
                    _result!.usage.generationId == null
                        ? 'Cost as reported by OpenRouter.'
                        : 'Cost as reported by OpenRouter; checked against its bill within a minute.',
                    style: theme.textTheme.bodySmall,
                  ),
                  if (_unrecorded != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          Icon(
                            Icons.warning_amber,
                            color: theme.colorScheme.error,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'The cost could not be recorded yet. Retry before saving.',
                            ),
                          ),
                          TextButton(
                            onPressed: () =>
                                _recordUsage(_usageId!, _unrecorded!),
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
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
                          onPressed: _saving || _unrecorded != null
                              ? null
                              : _save,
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
