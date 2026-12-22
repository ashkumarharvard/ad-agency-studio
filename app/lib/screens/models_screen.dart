import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../services/openrouter.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';

/// Platform admins choose which OpenRouter models every agency may use, per media type.
class ModelsScreen extends StatefulWidget {
  const ModelsScreen({super.key});

  @override
  State<ModelsScreen> createState() => _ModelsScreenState();
}

class _ModelsScreenState extends State<ModelsScreen> {
  ContentKind _kind = ContentKind.text;
  final _catalog = <ContentKind, List<OpenRouterModel>>{};
  String? _catalogError;
  List<Rec> _filters = [];
  String _query = '';
  bool _approvedOnly = false;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _loadFilters();
    _loadCatalog(_kind);
  }

  Future<void> _loadFilters() async {
    final s = AppScope.read(context);
    try {
      final rows = await s.listAll('model_filters', order: ['model_id']);
      if (mounted) setState(() => _filters = rows);
      await s.loadApprovedModels();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _loadCatalog(ContentKind kind) async {
    setState(() => _catalogError = null);
    if (_catalog[kind] != null) return;
    try {
      final models = await OpenRouterService.listModels(kind);
      if (mounted) setState(() => _catalog[kind] = models);
    } catch (e) {
      if (mounted) setState(() => _catalogError = errorText(e));
    }
  }

  Rec? _filterFor(String id) => _filters
      .where((f) => f['kind'] == _kind.name && f['model_id'] == id)
      .firstOrNull;

  Future<void> _toggle(String id, bool approve) async {
    final s = AppScope.read(context);
    setState(() => _busy.add(id));
    await guard(context, () async {
      final f = _filterFor(id);
      if (approve && f == null) {
        await s.api('model_filters').create({
          'kind': _kind.name,
          'model_id': id,
        });
      } else if (!approve && f != null) {
        await s.api('model_filters').delete(RecordId.integer(f['id']));
      }
    });
    await _loadFilters();
    if (mounted) setState(() => _busy.remove(id));
  }

  Future<void> _addManually() async {
    final c = TextEditingController();
    final id = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Approve a ${_kind.name} model by ID'),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'OpenRouter model ID',
            hintText: 'vendor/model-name',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: const Text('Approve'),
          ),
        ],
      ),
    );
    if (id != null && id.isNotEmpty) await _toggle(id, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final approvedIds = [
      for (final f in _filters)
        if (f['kind'] == _kind.name) '${f['model_id']}',
    ];
    final catalog = _catalog[_kind] ?? const <OpenRouterModel>[];
    final extra = OpenRouterModel.approved(
      catalog,
      approvedIds,
    ).where((m) => !catalog.any((c) => c.id == m.id));
    final q = _query.toLowerCase();
    final rows = [...extra, ...catalog].where((m) {
      if (_approvedOnly && !approvedIds.contains(m.id)) return false;
      return q.isEmpty || '${m.id} ${m.name}'.toLowerCase().contains(q);
    }).toList();

    return PageScaffold(
      title: 'OpenRouter models',
      actions: [
        OutlinedButton.icon(
          onPressed: _addManually,
          icon: const Icon(Icons.add),
          label: const Text('Add by ID'),
        ),
      ],
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Approved models apply to every agency. The Generate dropdown shows only the approved models for the selected media type.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SegmentedButton<ContentKind>(
                      segments: [
                        for (final k in ContentKind.values)
                          ButtonSegment(
                            value: k,
                            icon: Icon(kindIcons[k.name]),
                            label: Text(
                              '${k.name[0].toUpperCase()}${k.name.substring(1)} (${_filters.where((f) => f['kind'] == k.name).length})',
                            ),
                          ),
                      ],
                      selected: {_kind},
                      onSelectionChanged: (v) {
                        setState(() => _kind = v.first);
                        _loadCatalog(v.first);
                      },
                    ),
                    SizedBox(
                      width: 260,
                      child: TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Search models',
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                    FilterChip(
                      label: const Text('Approved only'),
                      selected: _approvedOnly,
                      onSelected: (v) => setState(() => _approvedOnly = v),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _catalogError != null
                      ? 'Could not load the OpenRouter catalog: $_catalogError'
                      : '${approvedIds.length} approved of ${catalog.length} ${_kind.name} models on OpenRouter',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _catalogError != null
                        ? theme.colorScheme.error
                        : null,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _catalog[_kind] == null && _catalogError == null
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: rows.length,
                    itemBuilder: (context, i) {
                      final m = rows[i];
                      final on = approvedIds.contains(m.id);
                      return CheckboxListTile(
                        value: on,
                        onChanged: _busy.contains(m.id)
                            ? null
                            : (v) => _toggle(m.id, v!),
                        title: Text(m.name),
                        subtitle: Text(
                          [
                            m.id,
                            if (m.pricing.isNotEmpty) m.pricing,
                            if (catalog.isNotEmpty &&
                                !catalog.any((c) => c.id == m.id))
                              'No longer on OpenRouter; hidden from Generate',
                          ].join(' · '),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
