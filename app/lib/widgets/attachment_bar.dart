import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../state/app_state.dart';
import 'common.dart';
import 'media_view.dart';

/// A photo sent with the prompt for the model to edit, animate or describe.
class Attachment {
  final String name;
  final String mime;
  final Uint8List bytes;

  /// Set for Library photos, which belong to one customer.
  final int? customerId;
  const Attachment(this.name, this.mime, this.bytes, {this.customerId});

  String get dataUrl => 'data:$mime;base64,${base64Encode(bytes)}';
}

const _maxBytes = 10 * 1024 * 1024;
const _mimes = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
};

/// Attach a photo from this device or from the customer's Library.
class AttachmentBar extends StatelessWidget {
  final Attachment? attachment;
  final int? customerId;
  final bool enabled;

  /// Shown when the selected model can't take an image, e.g. which models can.
  final String? warning;
  final ValueChanged<Attachment?> onChanged;

  const AttachmentBar({
    super.key,
    required this.attachment,
    required this.customerId,
    required this.enabled,
    required this.onChanged,
    this.warning,
  });

  Future<void> _fromDevice(BuildContext context) async {
    final f = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: _mimes.keys.toList(),
    );
    if (f == null) return;
    final bytes = await f.readAsBytes();
    if (!context.mounted) return;
    if (bytes.length > _maxBytes) {
      showError(context, 'Attach a photo of 10 MB or less.');
      return;
    }
    final mime = _mimes[f.name.split('.').last.toLowerCase()];
    if (mime == null) {
      showError(context, 'Attach a JPEG, PNG or WebP photo.');
      return;
    }
    onChanged(Attachment(f.name, mime, bytes));
  }

  Future<void> _fromLibrary(BuildContext context) async {
    final s = AppScope.read(context);
    if (customerId == null) {
      showError(context, 'Choose the customer first.');
      return;
    }
    final items = s.listAll(
      'contents',
      filters: [
        ...s.agencyFilter(),
        Filter(column: 'customer_id', value: '$customerId'),
        Filter(column: 'kind', value: 'image'),
      ],
      order: ['-created'],
    );
    var loading = false;
    String? error;
    final picked = await showDialog<Attachment>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text('Attach from Library'),
          content: SizedBox(
            width: 560,
            height: 420,
            child: FutureBuilder(
              future: items,
              builder: (ctx, snap) {
                if (snap.hasError) return Text(errorText(snap.error!));
                final items = snap.data;
                if (items == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (items.isEmpty) {
                  return const Center(
                    child: Text("This customer's Library has no images yet."),
                  );
                }
                Future<void> pick(Rec c) async {
                  setDialog(() {
                    loading = true;
                    error = null;
                  });
                  try {
                    final bytes = await loadContentBytes(s, c);
                    if (!ctx.mounted) return;
                    if (bytes.length > _maxBytes) {
                      setDialog(() {
                        loading = false;
                        error =
                            'Library #${c['id']} is over 10 MB. Choose a smaller photo.';
                      });
                      return;
                    }
                    Navigator.pop(
                      ctx,
                      Attachment(
                        'Library #${c['id']}',
                        contentMime(c),
                        bytes,
                        customerId: customerId,
                      ),
                    );
                  } catch (e) {
                    if (!ctx.mounted) return;
                    setDialog(() {
                      loading = false;
                      error = errorText(e);
                    });
                  }
                }

                if (loading) {
                  return const Center(child: CircularProgressIndicator());
                }
                final grid = GridView.extent(
                  maxCrossAxisExtent: 160,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  children: [
                    for (final c in items)
                      InkWell(
                        onTap: () => pick(c),
                        child: Tooltip(
                          message: '#${c['id']} ${c['prompt'] ?? ''}',
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: ContentMedia(content: c, thumbnail: true),
                          ),
                        ),
                      ),
                  ],
                );
                if (error == null) return grid;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      error!,
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                    const SizedBox(height: 8),
                    Expanded(child: grid),
                  ],
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: loading ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final a = attachment;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (a == null)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: enabled ? () => _fromDevice(context) : null,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Attach photo'),
              ),
              OutlinedButton.icon(
                onPressed: enabled ? () => _fromLibrary(context) : null,
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('From Library'),
              ),
              Text(
                'Optional: a photo to edit, embellish or animate',
                style: theme.textTheme.bodySmall,
              ),
            ],
          )
        else
          Card.outlined(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.memory(
                  a.bytes,
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                ),
              ),
              title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                'Attached photo · ${(a.bytes.length / 1024).ceil()} KB',
              ),
              trailing: IconButton(
                tooltip: 'Remove photo',
                onPressed: enabled ? () => onChanged(null) : null,
                icon: const Icon(Icons.close),
              ),
            ),
          ),
        if (warning != null && a != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    warning!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
