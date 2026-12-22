import 'package:material_ui/material_ui.dart';

import '../services/creative.dart';
import '../services/openrouter.dart';

/// Creativity, length, format and media settings for the Generate page.
/// Only options the selected model accepts are offered.
class GenerationControls extends StatelessWidget {
  final ContentKind kind;
  final ModelCaps caps;
  final GenSettings settings;
  final bool enabled;
  final VoidCallback onChanged;

  const GenerationControls({
    super.key,
    required this.kind,
    required this.caps,
    required this.settings,
    required this.enabled,
    required this.onChanged,
  });

  void _set(void Function() f) {
    f();
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget label(String text, [String? help]) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Row(
        children: [
          Text(text, style: theme.textTheme.labelLarge),
          if (help != null) ...[
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                help,
                style: theme.textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );

    Widget segments<T>(
      List<T> values,
      T? selected,
      String Function(T) name,
      void Function(T) onSelect,
    ) => SizedBox(
      width: double.infinity,
      child: SegmentedButton<T>(
        showSelectedIcon: false,
        segments: [
          for (final v in values) ButtonSegment(value: v, label: Text(name(v))),
        ],
        selected: {?selected},
        emptySelectionAllowed: selected == null,
        onSelectionChanged: enabled
            ? (v) => v.isEmpty ? null : _set(() => onSelect(v.first))
            : null,
      ),
    );

    Widget dropdown<T>(
      String text,
      List<T> values,
      T? value,
      String Function(T) name,
      void Function(T) onSelect,
    ) => DropdownButtonFormField<T>(
      initialValue: values.contains(value) ? value : null,
      key: ValueKey('$text-$value-${values.length}'),
      isExpanded: true,
      decoration: InputDecoration(
        labelText: text,
        border: const OutlineInputBorder(),
      ),
      items: [
        for (final v in values)
          DropdownMenuItem(value: v, child: Text(name(v))),
      ],
      onChanged: enabled ? (v) => _set(() => onSelect(v as T)) : null,
    );

    Widget pair(Widget a, Widget? b) => Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Row(
        children: [
          Expanded(child: a),
          if (b != null) ...[const SizedBox(width: 12), Expanded(child: b)],
        ],
      ),
    );

    final children = switch (kind) {
      ContentKind.text => [
        label('Creativity', settings.creativity.hint),
        if (caps.params.isNotEmpty && !caps.params.contains('temperature'))
          Text(
            'This model ignores the creativity setting.',
            style: theme.textTheme.bodySmall,
          )
        else
          segments(
            Creativity.values,
            settings.creativity,
            (c) => c.label,
            (c) => settings.creativity = c,
          ),
        label('Length', '${settings.length.words}; also caps the cost'),
        segments(
          Length.values,
          settings.length,
          (l) => l.label,
          (l) => settings.length = l,
        ),
        pair(
          dropdown(
            'Format',
            TextFormat.values,
            settings.format,
            (f) => f.label,
            (f) => settings.format = f,
          ),
          null,
        ),
      ],
      ContentKind.image => [
        pair(
          dropdown(
            'Style',
            VisualStyle.values,
            settings.style,
            (v) => v.label,
            (v) => settings.style = v,
          ),
          dropdown(
            'Aspect ratio',
            caps.aspectRatios.isEmpty
                ? GenSettings.defaultImageAspects
                : caps.aspectRatios,
            settings.aspectRatio,
            _aspectName,
            (a) => settings.aspectRatio = a,
          ),
        ),
        if (caps.resolutions.isNotEmpty) ...[
          label('Resolution', 'higher costs more'),
          segments(
            caps.resolutions,
            settings.resolution,
            (r) => r,
            (r) => settings.resolution = r,
          ),
        ],
        if (caps.qualities.isNotEmpty) ...[
          label('Quality', 'higher costs more'),
          segments(
            caps.qualities,
            settings.quality,
            _cap,
            (q) => settings.quality = q,
          ),
        ],
      ],
      ContentKind.video => [
        pair(
          dropdown(
            'Duration',
            caps.durations.isEmpty
                ? GenSettings.defaultDurations
                : caps.durations,
            settings.duration,
            (d) => '$d seconds',
            (d) => settings.duration = d,
          ),
          dropdown(
            'Aspect ratio',
            caps.aspectRatios.isEmpty
                ? GenSettings.defaultVideoAspects
                : caps.aspectRatios,
            settings.aspectRatio,
            _aspectName,
            (a) => settings.aspectRatio = a,
          ),
        ),
        pair(
          dropdown(
            'Style',
            VisualStyle.values,
            settings.style,
            (v) => v.label,
            (v) => settings.style = v,
          ),
          caps.resolutions.isEmpty
              ? null
              : dropdown(
                  'Resolution',
                  caps.resolutions,
                  settings.resolution,
                  (r) => r,
                  (r) => settings.resolution = r,
                ),
        ),
        if (caps.audio)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Generate audio'),
            subtitle: Text(
              caps.audioAlways
                  ? 'This model always generates sound'
                  : 'Sound and dialogue; turning it off costs less',
            ),
            value: settings.audio,
            onChanged: enabled && !caps.audioAlways
                ? (v) => _set(() => settings.audio = v)
                : null,
          ),
      ],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  static String _cap(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static String _aspectName(String a) => switch (a) {
    '1:1' => '1:1 Square',
    '4:5' => '4:5 Portrait (feed)',
    '9:16' => '9:16 Vertical (Stories, Reels, TikTok)',
    '16:9' => '16:9 Landscape',
    _ => a,
  };
}
