import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../services/blob.dart';
import '../state/app_state.dart';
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
  String _query = '';

  Future<List<List<Rec>>> _load() {
    final s = AppScope.read(context);
    return Future.wait([
      s.listAll('contents', filters: s.agencyFilter(), order: ['-created']),
      s.listAll('campaigns', filters: s.agencyFilter(), order: ['name']),
    ]);
  }

  void _reload() => setState(() => _f = _load());

  Future<void> _open(Rec c, Map<int, String> campaignNames) async {
    final s = AppScope.read(context);
    final canDelete = s.isManager || c['user'] == s.userId;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(kindIcons[c['kind']]),
            const SizedBox(width: 8),
            Expanded(child: Text('Content #${c['id']}')),
          ],
        ),
        content: SizedBox(
          width: 720,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ContentMedia(content: c),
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
                ],
                _kv('Campaign', campaignNames[c['campaign_id']] ?? 'None'),
                _kv('Created by', c['author_email']),
                _kv('Created', fmtDateTime(c['created'])),
              ],
            ),
          ),
        ),
        actions: [
          if (canDelete)
            TextButton(
              onPressed: () async {
                if (!await confirm(ctx, 'Delete this content?')) return;
                if (!ctx.mounted) return;
                if (await guard(
                  ctx,
                  () => s.api('contents').delete(RecordId.integer(c['id'])),
                )) {
                  if (ctx.mounted) Navigator.pop(ctx);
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
                Clipboard.setData(ClipboardData(text: '${c['text_output']}'));
                showInfo(ctx, 'Copied');
              },
              child: const Text('Copy text'),
            )
          else
            TextButton(
              onPressed: () async {
                final Uint8List bytes = await loadContentBytes(s, c);
                downloadBytes(
                  bytes,
                  '${c['file']?['filename'] ?? 'content-${c['id']}'}',
                  contentMime(c),
                );
              },
              child: const Text('Download'),
            ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              showScheduleDialog(context, content: c);
            },
            child: const Text('Schedule post'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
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
        const SizedBox(width: 8),
        FilledButton.icon(
          onPressed: () async {
            if (await showUploadDialog(context)) _reload();
          },
          icon: const Icon(Icons.upload),
          label: const Text('Upload'),
        ),
      ],
      child: FutureView<List<List<Rec>>>(
        future: _f,
        onRetry: _reload,
        builder: (context, d) {
          final campaignNames = {
            for (final c in d[1]) c['id'] as int: '${c['name']}',
          };
          final q = _query.toLowerCase();
          final items = d[0].where((c) {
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
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final k in [null, 'text', 'image', 'video'])
                      ChoiceChip(
                        label: Text(k ?? 'All'),
                        selected: _kind == k,
                        onSelected: (_) => setState(() => _kind = k),
                      ),
                    SizedBox(
                      width: 220,
                      child: DropdownButtonFormField<int?>(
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
                    ? const Center(child: Text('No content yet.'))
                    : GridView.builder(
                        padding: const EdgeInsets.all(16),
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
                          return Card(
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _open(c, campaignNames),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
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
                                                overflow: TextOverflow.ellipsis,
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
          );
        },
      ),
    );
  }
}
