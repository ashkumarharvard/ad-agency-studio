import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../services/blob.dart';
import '../services/creative.dart';
import '../state/app_state.dart';
import '../widgets/adaptive.dart';
import '../widgets/common.dart';
import '../widgets/media_view.dart';
import 'schedule_dialog.dart';
import 'upload_dialog.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late Future<List<List<Rec>>> _f = _load();
  String? _kind;
  int? _campaignId;

  /// Selected customer; 0 lists content not yet assigned to a customer.
  int? _customerId;
  String _query = '';

  /// Content shown in the detail pane on expanded windows.
  int? _openId;

  Future<List<List<Rec>>> _load() {
    final s = AppScope.read(context);
    return Future.wait([
      s.listAll('contents', filters: s.agencyFilter(), order: ['-created']),
      s.listAll('campaigns', filters: s.agencyFilter(), order: ['name']),
      s.listAll('customers_view', filters: s.agencyFilter(), order: ['name']),
    ]);
  }

  void _reload() => setState(() => _f = _load());

  /// List-detail: content opens beside the grid on expanded windows, full-screen otherwise.
  void _open(
    Rec c,
    Map<int, String> campaignNames,
    Map<int, String> customerNames,
  ) {
    if (WindowSize.of(context).twoPane) {
      setState(() => _openId = c['id']);
      return;
    }
    showDetailPage(
      context,
      title: 'Content #${c['id']}',
      body: (ctx) => _detail(
        ctx,
        c,
        campaignNames,
        customerNames,
        inPane: false,
        close: () => Navigator.pop(ctx),
      ),
    );
  }

  Widget _detail(
    BuildContext ctx,
    Rec c,
    Map<int, String> campaignNames,
    Map<int, String> customerNames, {
    required bool inPane,
    required VoidCallback close,
  }) {
    final s = AppScope.read(context);
    final canDelete = s.isManager || c['user'] == s.userId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (inPane)
          DetailHeader(
            title: Row(
              children: [
                Icon(kindIcons[c['kind']]),
                const SizedBox(width: 8),
                Expanded(child: Text('Content #${c['id']}')),
              ],
            ),
            onClose: close,
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                KeyedSubtree(
                  key: ValueKey('content-media-${c['id']}'),
                  child: ContentMedia(content: c),
                ),
                const Divider(),
                if (c['source'] == 'uploaded') ...[
                  _kv('Title', c['prompt']),
                  _kv('Source', 'Uploaded (not generated)'),
                ] else ...[
                  _kv('Prompt', c['prompt']),
                  if (c['full_prompt'] != c['prompt'])
                    _kv(
                      'Prompt sent (with campaign context)',
                      c['full_prompt'],
                    ),
                  _kv('Model', c['model']),
                  if (describeSettings(c['settings']) case final st
                      when st.isNotEmpty)
                    _kv('Settings', st),
                ],
                _kv('Customer', customerNames[c['customer_id']] ?? 'None'),
                if (c['customer_id'] == null && canDelete)
                  DropdownButtonFormField<int>(
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Assign to customer',
                    ),
                    items: [
                      for (final e in customerNames.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) async {
                      if (v == null) return;
                      if (await guard(
                        ctx,
                        () => s.api('contents').update(
                          RecordId.integer(c['id']),
                          {'customer_id': v},
                        ),
                        success: 'Assigned to ${customerNames[v]}',
                      )) {
                        // A full-screen page holds a stale copy; the pane reloads in place.
                        if (!inPane && ctx.mounted) close();
                        _reload();
                      }
                    },
                  ),
                _kv('Campaign', campaignNames[c['campaign_id']] ?? 'None'),
                _kv('Created by', c['author_email']),
                _kv('Created', fmtDateTime(c['created'])),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              if (canDelete)
                TextButton(
                  onPressed: () async {
                    if (!await confirm(ctx, 'Delete this content?')) return;
                    if (!ctx.mounted) return;
                    if (await guard(
                      ctx,
                      () => s.api('contents').delete(RecordId.integer(c['id'])),
                    )) {
                      if (!inPane && ctx.mounted) close();
                      if (inPane) setState(() => _openId = null);
                      _reload();
                    }
                  },
                  child: const Text('Delete'),
                ),
              TextButton(
                onPressed: () => _copyRef(ctx, c),
                child: const Text('Copy reference'),
              ),
              if (c['kind'] == 'text')
                TextButton(
                  onPressed: () {
                    Clipboard.setData(
                      ClipboardData(text: '${c['text_output']}'),
                    );
                    showInfo(ctx, 'Copied');
                  },
                  child: const Text('Copy text'),
                )
              else
                TextButton(
                  onPressed: () async {
                    final Uint8List bytes = await loadContentBytes(s, c);
                    final path = await downloadBytes(
                      bytes,
                      '${c['file']?['filename'] ?? 'content-${c['id']}'}',
                      contentMime(c),
                    );
                    if (path != null && ctx.mounted) {
                      showInfo(ctx, 'Saved to $path');
                    }
                  },
                  child: const Text('Download'),
                ),
              TextButton(
                onPressed: () {
                  if (!inPane) close();
                  showScheduleDialog(context, content: c);
                },
                child: const Text('Schedule post'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _copyRef(BuildContext context, Rec c) {
    Clipboard.setData(ClipboardData(text: contentRef(c)));
    showInfo(
      context,
      'Copied "Content #${c['id']}". Paste it when scheduling a post.',
    );
  }

  Widget _kv(String k, Object? v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(k, style: const TextStyle(fontWeight: FontWeight.bold)),
        SelectableText('${v ?? ''}'),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Shared library',
      actions: [
        IconButton(
          tooltip: 'Reload',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
        FilledButton.icon(
          onPressed: () async {
            if (await showUploadDialog(
              context,
              customerId: _customerId == 0 ? null : _customerId,
            )) {
              _reload();
            }
          },
          icon: const Icon(Icons.upload),
          label: const Text('Upload'),
        ),
      ],
      child: FutureView<List<List<Rec>>>(
        future: _f,
        onRetry: _reload,
        builder: (context, d) {
          final customerNames = {
            for (final c in d[2]) c['id'] as int: '${c['name']}',
          };
          final unassigned = d[0].any((c) => c['customer_id'] == null);
          // Content is browsed one customer at a time.
          if (_customerId == null ||
              (_customerId == 0 && !unassigned) ||
              (_customerId != 0 && !customerNames.containsKey(_customerId))) {
            _customerId = customerNames.keys.firstOrNull ?? 0;
          }
          final campaignNames = {
            for (final c in d[1])
              if ((c['customer_id'] ?? 0) == _customerId)
                c['id'] as int: '${c['name']}',
          };
          final allCampaignNames = {
            for (final c in d[1]) c['id'] as int: '${c['name']}',
          };
          final q = _query.toLowerCase();
          final items = d[0].where((c) {
            if ((c['customer_id'] ?? 0) != _customerId) return false;
            if (_kind != null && c['kind'] != _kind) return false;
            if (_campaignId != null && c['campaign_id'] != _campaignId) {
              return false;
            }
            if (q.isNotEmpty &&
                !'${c['prompt']} ${c['text_output'] ?? ''} ${c['author_email']}'
                    .toLowerCase()
                    .contains(q)) {
              return false;
            }
            return true;
          }).toList();
          final opened = d[0].where((c) => c['id'] == _openId).firstOrNull;
          final margin = WindowSize.of(context).margin;
          return ListDetail(
            emptyHint: 'Select content to see its details',
            detail: opened == null
                ? null
                : _detail(
                    context,
                    opened,
                    allCampaignNames,
                    customerNames,
                    inPane: true,
                    close: () => setState(() => _openId = null),
                  ),
            list: Column(
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: margin),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 220,
                        child: DropdownButtonFormField<int>(
                          key: ValueKey('lib-customer-$_customerId'),
                          initialValue: _customerId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Customer',
                            isDense: true,
                          ),
                          items: [
                            for (final e in customerNames.entries)
                              DropdownMenuItem(
                                value: e.key,
                                child: Text(e.value),
                              ),
                            if (unassigned)
                              const DropdownMenuItem(
                                value: 0,
                                child: Text('No customer'),
                              ),
                          ],
                          onChanged: (v) => setState(() {
                            _customerId = v;
                            _campaignId = null;
                          }),
                        ),
                      ),
                      for (final k in [null, 'text', 'image', 'video'])
                        ChoiceChip(
                          label: Text(k ?? 'All'),
                          selected: _kind == k,
                          onSelected: (_) => setState(() => _kind = k),
                        ),
                      SizedBox(
                        width: 220,
                        child: DropdownButtonFormField<int?>(
                          key: ValueKey('lib-campaign-$_customerId'),
                          initialValue: _campaignId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Campaign',
                            isDense: true,
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: null,
                              child: Text('All campaigns'),
                            ),
                            for (final e in campaignNames.entries)
                              DropdownMenuItem(
                                value: e.key,
                                child: Text(e.value),
                              ),
                          ],
                          onChanged: (v) => setState(() => _campaignId = v),
                        ),
                      ),
                      SizedBox(
                        width: 240,
                        child: TextField(
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Search prompts',
                            isDense: true,
                          ),
                          onChanged: (v) => setState(() => _query = v),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: items.isEmpty
                      ? Center(
                          child: Text(
                            customerNames.isEmpty && !unassigned
                                ? 'No content yet.'
                                : 'No content for this customer yet.',
                          ),
                        )
                      : GridView.builder(
                          padding: EdgeInsets.all(margin),
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 300,
                                mainAxisExtent: 300,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                              ),
                          itemCount: items.length,
                          itemBuilder: (context, i) {
                            final c = items[i];
                            final selected =
                                WindowSize.of(context).twoPane &&
                                c['id'] == _openId;
                            return Card(
                              clipBehavior: Clip.antiAlias,
                              color: selected
                                  ? Theme.of(context)
                                        .colorScheme
                                        .secondaryContainer
                                  : null,
                              child: InkWell(
                                onTap: () =>
                                    _open(c, allCampaignNames, customerNames),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: ContentMedia(
                                        content: c,
                                        thumbnail: true,
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Icon(
                                                kindIcons[c['kind']],
                                                size: 16,
                                              ),
                                              if (c['source'] == 'uploaded')
                                                const Tooltip(
                                                  message: 'Uploaded',
                                                  child: Icon(
                                                    Icons.upload,
                                                    size: 16,
                                                  ),
                                                ),
                                              const SizedBox(width: 4),
                                              Expanded(
                                                child: Text(
                                                  '#${c['id']} ${c['prompt']}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: 'Copy reference',
                                                visualDensity:
                                                    VisualDensity.compact,
                                                iconSize: 18,
                                                icon: const Icon(Icons.copy),
                                                onPressed: () =>
                                                    _copyRef(context, c),
                                              ),
                                            ],
                                          ),
                                          Text(
                                            '${c['author_email']} · ${campaignNames[c['campaign_id']] ?? 'No campaign'}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
