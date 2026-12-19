import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../services/openrouter.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';
import '../widgets/customer_picker.dart';

const _maxUploadBytes = 100 * 1024 * 1024;

/// Uploads custom (non-generated) text, image or video content to the shared
/// library. Returns true when content was saved.
Future<bool> showUploadDialog(BuildContext context, {int? customerId}) async {
  final s = AppScope.read(context);
  final campaigns = await _campaignsFor(s);
  final customers = await s.listAll(
    'customers_view',
    filters: s.agencyFilter(),
    order: ['name'],
  );
  if (!context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        builder: (_) => _UploadDialog(
          campaigns: campaigns,
          customers: customers,
          customerId:
              customerId ??
              (customers.length == 1 ? customers.first['id'] : null),
        ),
      ) ??
      false;
}

Future<List<Rec>> _campaignsFor(AppState s) async {
  final all = await s.listAll(
    'campaigns',
    filters: s.agencyFilter(),
    order: ['name'],
  );
  if (s.isManager) return all;
  final links = await s.listAll('campaign_artists', filters: s.agencyFilter());
  return all
      .where(
        (c) => links.any(
          (l) => l['campaign_id'] == c['id'] && l['user'] == s.userId,
        ),
      )
      .toList();
}

class _UploadDialog extends StatefulWidget {
  final List<Rec> campaigns;
  final List<Rec> customers;
  final int? customerId;
  const _UploadDialog({
    required this.campaigns,
    required this.customers,
    this.customerId,
  });

  @override
  State<_UploadDialog> createState() => _UploadDialogState();
}

class _UploadDialogState extends State<_UploadDialog> {
  ContentKind _kind = ContentKind.image;
  final _title = TextEditingController();
  final _text = TextEditingController();
  int? _campaignId;
  late int? _customerId = widget.customerId;
  String? _fileName;
  String? _mime;
  Uint8List? _bytes;
  bool _busy = false;

  Future<void> _pick() async {
    final f = await FilePicker.pickFile(
      type: switch (_kind) {
        ContentKind.image => FileType.image,
        ContentKind.video => FileType.video,
        ContentKind.text => FileType.custom,
      },
      allowedExtensions: _kind == ContentKind.text ? ['txt', 'md'] : null,
    );
    if (f == null) return;
    final bytes = await f.readAsBytes();
    if (bytes.length > _maxUploadBytes) {
      if (mounted) showError(context, 'Files must be 100 MB or smaller.');
      return;
    }
    setState(() {
      if (_kind == ContentKind.text) {
        _text.text = utf8.decode(bytes, allowMalformed: true);
      } else {
        _bytes = bytes;
        _fileName = f.name;
        _mime = _mimeFor(f.name, _kind);
      }
      if (_title.text.isEmpty) _title.text = f.name;
    });
  }

  static String _mimeFor(String name, ContentKind kind) {
    final ext = name.split('.').last.toLowerCase();
    const known = {
      'png': 'image/png',
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'gif': 'image/gif',
      'webp': 'image/webp',
      'mp4': 'video/mp4',
      'mov': 'video/quicktime',
      'webm': 'video/webm',
    };
    return known[ext] ??
        (kind == ContentKind.video ? 'video/mp4' : 'image/png');
  }

  Future<void> _save() async {
    final s = AppScope.read(context);
    final title = _title.text.trim();
    if (_customerId == null) {
      showError(context, 'Choose the customer this content is for.');
      return;
    }
    if (title.isEmpty) {
      showError(context, 'Enter a title or description.');
      return;
    }
    if (_kind == ContentKind.text
        ? _text.text.trim().isEmpty
        : _bytes == null) {
      showError(
        context,
        _kind == ContentKind.text
            ? 'Enter or load the text.'
            : 'Choose a file.',
      );
      return;
    }
    setState(() => _busy = true);
    final ok = await guard(context, () async {
      await s.api('contents').create({
        'agency_id': s.agencyId,
        'campaign_id': _campaignId,
        'customer_id': _customerId,
        'user': s.userId,
        'author_email': s.email,
        'kind': _kind.name,
        'source': 'uploaded',
        'model': 'upload',
        'prompt': title,
        'full_prompt': '',
        if (_kind == ContentKind.text) 'text_output': _text.text.trim(),
        if (_kind != ContentKind.text)
          'file': {
            'filename': _fileName,
            'content_type': _mime,
            'data': base64Encode(_bytes!),
          },
      });
    }, success: 'Uploaded to the shared library');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Upload your own content'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
                onSelectionChanged: _busy
                    ? null
                    : (v) => setState(() {
                        _kind = v.first;
                        _bytes = null;
                        _fileName = null;
                      }),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _title,
                decoration: const InputDecoration(
                  labelText: 'Title or description',
                ),
              ),
              const SizedBox(height: 12),
              CustomerCampaignPicker(
                customers: widget.customers,
                campaigns: widget.campaigns,
                customerId: _customerId,
                campaignId: _campaignId,
                enabled: !_busy,
                onChanged: (cu, ca) => setState(() {
                  _customerId = cu;
                  _campaignId = ca;
                }),
              ),
              const SizedBox(height: 12),
              if (_kind == ContentKind.text)
                TextField(
                  controller: _text,
                  minLines: 5,
                  maxLines: 12,
                  decoration: const InputDecoration(
                    labelText: 'Text',
                    border: OutlineInputBorder(),
                  ),
                ),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _pick,
                    icon: const Icon(Icons.upload_file),
                    label: Text(
                      _kind == ContentKind.text
                          ? 'Load from .txt file'
                          : 'Choose ${_kind.name} file',
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (_fileName != null)
                    Expanded(
                      child: Text(
                        '$_fileName (${(_bytes!.length / 1024 / 1024).toStringAsFixed(2)} MB)',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Upload'),
        ),
      ],
    );
  }
}
