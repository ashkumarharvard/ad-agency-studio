import 'dart:convert';

import 'openrouter.dart';

/// What a model accepts, read from OpenRouter's model catalogs. Empty lists mean "not declared".
class ModelCaps {
  /// Text: request parameters such as `temperature`, `max_tokens`, `reasoning`.
  final Set<String> params;
  final List<String> aspectRatios;
  final List<String> resolutions;
  final List<String> qualities;
  final List<int> durations;
  final bool audio;

  /// Video: the model always generates audio and rejects `generate_audio: false`.
  final bool audioAlways;

  /// How many attached images the model accepts (0 = none). Text: vision input;
  /// image: edit references; video: a first frame.
  final int imageInputs;

  /// Text: USD per prompt / completion token.
  final double? promptPrice;
  final double? completionPrice;

  /// Video: USD per second, keyed by OpenRouter's SKU (e.g. `duration_seconds_with_audio_720p`).
  final Map<String, double> videoSkus;

  const ModelCaps({
    this.params = const {},
    this.aspectRatios = const [],
    this.resolutions = const [],
    this.qualities = const [],
    this.durations = const [],
    this.audio = false,
    this.audioAlways = false,
    this.imageInputs = 0,
    this.promptPrice,
    this.completionPrice,
    this.videoSkus = const {},
  });

  static const none = ModelCaps();

  factory ModelCaps.fromCatalog(ContentKind kind, Map m) {
    double? num_(Object? v) => v == null ? null : double.tryParse('$v');
    List<String> strs(Object? v) =>
        v is List ? [for (final x in v) '$x'] : const [];
    List<String> enumOf(Object? p) => p is Map ? strs(p['values']) : const [];
    switch (kind) {
      case ContentKind.text:
        final pricing = m['pricing'];
        return ModelCaps(
          params: strs(m['supported_parameters']).toSet(),
          imageInputs:
              m['architecture'] is Map &&
                  strs(m['architecture']['input_modalities']).contains('image')
              ? 1
              : 0,
          promptPrice: pricing is Map ? num_(pricing['prompt']) : null,
          completionPrice: pricing is Map ? num_(pricing['completion']) : null,
        );
      case ContentKind.image:
        final p = m['supported_parameters'];
        final sp = p is Map ? p : const {};
        return ModelCaps(
          aspectRatios: enumOf(sp['aspect_ratio'])
              .where((a) => a != 'auto')
              .toList(),
          resolutions: enumOf(sp['resolution']),
          qualities: enumOf(sp['quality']).where((q) => q != 'auto').toList(),
          imageInputs: switch (sp['input_references']) {
            {'max': final num max} => max.toInt(),
            _ => 0,
          },
        );
      case ContentKind.video:
        final skus = m['pricing_skus'];
        return ModelCaps(
          aspectRatios: strs(m['supported_aspect_ratios']),
          resolutions: strs(m['supported_resolutions']),
          durations: [
            for (final d in (m['supported_durations'] as List? ?? const []))
              if (d is num && d > 0) d.toInt(),
          ]..sort(),
          audio: m['generate_audio'] == true,
          // Priced only with audio (e.g. Gemini Omni): audio can't be turned off.
          audioAlways:
              m['generate_audio'] == true &&
              skus is Map &&
              skus.keys.any((k) => '$k'.contains('with_audio')) &&
              !skus.keys.any((k) => '$k'.contains('without_audio')),
          imageInputs: strs(m['supported_frame_images']).contains('first_frame')
              ? 1
              : 0,
          videoSkus: {
            if (skus is Map)
              for (final e in skus.entries)
                if (num_(e.value) != null) '${e.key}': num_(e.value)!,
          },
        );
    }
  }
}

enum Creativity {
  precise('Precise', 0.2, 'Factual and consistent'),
  balanced('Balanced', 0.7, 'Clear with some flair'),
  creative('Creative', 1.0, 'Varied, more original'),
  bold('Bold', 1.3, 'Surprising, may go off-brief');

  const Creativity(this.label, this.temperature, this.hint);
  final String label;
  final double temperature;
  final String hint;
}

enum Length {
  short('Short', 150, 'about 50 words'),
  medium('Medium', 400, 'about 150 words'),
  long('Long', 1000, 'about 400 words');

  const Length(this.label, this.maxTokens, this.words);
  final String label;
  final int maxTokens;
  final String words;
}

enum TextFormat {
  caption(
    'Social caption',
    'a social media caption with a hook, 1-3 short lines and a few relevant emojis',
  ),
  adCopy(
    'Ad copy',
    'ad copy with a headline, primary text and a call to action',
  ),
  script(
    'Video script',
    'a short video script with scene directions and voice-over lines',
  ),
  hashtags('Hashtags', 'a list of relevant hashtags, most specific first'),
  free('Free form', '');

  const TextFormat(this.label, this.instruction);
  final String label;
  final String instruction;
}

enum VisualStyle {
  none('No preset', ''),
  photo('Photo', 'photorealistic photograph, natural lighting, sharp focus'),
  cinematic(
    'Cinematic',
    'cinematic look, dramatic lighting, shallow depth of field',
  ),
  illustration('Illustration', 'clean digital illustration, bold shapes'),
  render3d('3D render', 'polished 3D render, soft studio lighting'),
  minimal('Minimal', 'minimalist flat design, generous negative space');

  const VisualStyle(this.label, this.prompt);
  final String label;
  final String prompt;
}

/// The Generate page's controls. Text, image and video each use their own subset.
class GenSettings {
  Creativity creativity = Creativity.balanced;
  Length length = Length.medium;
  TextFormat format = TextFormat.caption;
  VisualStyle style = VisualStyle.none;
  String? aspectRatio;
  String? resolution;
  String? quality;
  int? duration;
  bool audio = true;

  GenSettings();

  /// Snaps each choice to what [caps] accepts, picking a sensible default when unset.
  void fit(ContentKind kind, ModelCaps caps) {
    T? pick<T>(List<T> options, T? current, List<T> prefer) {
      if (options.isEmpty) return current;
      if (current != null && options.contains(current)) return current;
      return prefer.where(options.contains).firstOrNull ?? options.first;
    }

    switch (kind) {
      case ContentKind.text:
        return;
      case ContentKind.image:
        aspectRatio = pick(
          caps.aspectRatios.isEmpty ? defaultImageAspects : caps.aspectRatios,
          aspectRatio,
          ['1:1'],
        );
        resolution = caps.resolutions.isEmpty
            ? null
            : pick(caps.resolutions, resolution, ['1K']);
        quality = caps.qualities.isEmpty
            ? null
            : pick(caps.qualities, quality, ['medium']);
      case ContentKind.video:
        aspectRatio = pick(
          caps.aspectRatios.isEmpty ? defaultVideoAspects : caps.aspectRatios,
          aspectRatio,
          ['9:16', '16:9'],
        );
        resolution = caps.resolutions.isEmpty
            ? null
            : pick(caps.resolutions, resolution, ['720p']);
        duration = pick(
          caps.durations.isEmpty ? defaultDurations : caps.durations,
          duration,
          [6, 5, 4],
        );
        if (!caps.audio) audio = false;
        if (caps.audioAlways) audio = true;
    }
  }

  Map<String, dynamic> toJson(ContentKind kind) => switch (kind) {
    ContentKind.text => {
      'creativity': creativity.name,
      'temperature': creativity.temperature,
      'length': length.name,
      'max_tokens': length.maxTokens,
      'format': format.name,
    },
    ContentKind.image => {
      'style': style.name,
      'aspect_ratio': ?aspectRatio,
      'resolution': ?resolution,
      'quality': ?quality,
    },
    ContentKind.video => {
      'style': style.name,
      'duration': ?duration,
      'aspect_ratio': ?aspectRatio,
      'resolution': ?resolution,
      'audio': audio,
    },
  };

  /// Restores settings saved with a usage record (`request.settings`).
  void load(Map? json) {
    if (json == null) return;
    T? byName<T extends Enum>(List<T> values, Object? n) =>
        values.where((v) => v.name == n).firstOrNull;
    creativity = byName(Creativity.values, json['creativity']) ?? creativity;
    length = byName(Length.values, json['length']) ?? length;
    format = byName(TextFormat.values, json['format']) ?? format;
    style = byName(VisualStyle.values, json['style']) ?? style;
    aspectRatio = json['aspect_ratio'] as String? ?? aspectRatio;
    resolution = json['resolution'] as String? ?? resolution;
    quality = json['quality'] as String? ?? quality;
    duration = json['duration'] as int? ?? duration;
    audio = json['audio'] as bool? ?? audio;
  }

  static const defaultImageAspects = ['1:1', '4:5', '9:16', '16:9'];
  static const defaultVideoAspects = ['16:9', '9:16'];
  static const defaultDurations = [4, 6, 8];
}

/// One-line summary of stored settings, e.g. for the Library.
String describeSettings(String? json) {
  if (json == null || json.isEmpty) return '';
  final m = jsonDecode(json);
  if (m is! Map) return '';
  final parts = <String>[
    if (Creativity.values.where((v) => v.name == m['creativity']).firstOrNull
        case final c?)
      'Creativity: ${c.label}',
    if (Length.values.where((v) => v.name == m['length']).firstOrNull
        case final l?)
      'Length: ${l.label}',
    if (TextFormat.values.where((v) => v.name == m['format']).firstOrNull
        case final f?)
      f.label,
    if (VisualStyle.values.where((v) => v.name == m['style']).firstOrNull
        case final s? when s != VisualStyle.none)
      'Style: ${s.label}',
    if (m['duration'] != null) '${m['duration']} s',
    ?m['aspect_ratio'] as String?,
    ?m['resolution'] as String?,
    if (m['quality'] != null) 'Quality: ${m['quality']}',
    if (m['audio'] == true) 'Audio' else if (m['audio'] == false) 'No audio',
    if (m['reference'] != null) 'Attached: ${m['reference']}',
  ];
  return parts.join(' · ');
}

/// Builds the creative brief from the customer and campaign. Empty fields are left out.
String? creativeBrief({Map? customer, Map? campaign}) {
  String f(Map? m, String k) => '${m?[k] ?? ''}'.trim();
  final lines = <String>[
    if (f(customer, 'name').isNotEmpty)
      'Brand / customer: ${f(customer, 'name')}',
    if (f(customer, 'brand_guidelines').isNotEmpty)
      'Brand guidelines: ${f(customer, 'brand_guidelines')}',
    if (f(campaign, 'name').isNotEmpty) 'Campaign: ${f(campaign, 'name')}',
    if (f(campaign, 'objective').isNotEmpty)
      'Objective: ${f(campaign, 'objective')}',
    if (f(campaign, 'audience').isNotEmpty)
      'Target audience: ${f(campaign, 'audience')}',
    if (f(campaign, 'tone').isNotEmpty) 'Tone of voice: ${f(campaign, 'tone')}',
    if (f(campaign, 'key_message').isNotEmpty)
      'Key message: ${f(campaign, 'key_message')}',
    if (f(campaign, 'call_to_action').isNotEmpty)
      'Call to action: ${f(campaign, 'call_to_action')}',
    if (f(campaign, 'avoid').isNotEmpty) 'Avoid: ${f(campaign, 'avoid')}',
  ];
  if (lines.isEmpty) return null;
  return 'You are creating advertising content.\n${lines.join('\n')}';
}

/// What is sent to OpenRouter: a system message for text, a single prompt for images and video.
({String? system, String prompt}) composePrompt(
  ContentKind kind,
  String request,
  GenSettings s, {
  String? brief,
  bool attached = false,
}) {
  if (kind == ContentKind.text) {
    final instructions = [
      if (s.format.instruction.isNotEmpty) 'Write ${s.format.instruction}.',
      'Keep it to ${s.length.words}.',
    ].join(' ');
    return (system: [?brief, instructions].join('\n\n'), prompt: request);
  }
  final parts = [
    ?brief,
    if (attached) ?_attachedNote[kind],
    'Request: $request',
    if (s.style.prompt.isNotEmpty) 'Visual style: ${s.style.prompt}.',
  ];
  return (
    system: null,
    prompt: parts.length == 1 ? request : parts.join('\n\n'),
  );
}

const _attachedNote = {
  ContentKind.image:
      'Use the attached photo as the source image. Enhance or embellish it as requested, '
      'keeping its subject recognizable.',
  ContentKind.video:
      'Animate the attached image; it is the first frame of the video.',
};

/// The `max_tokens` sent for [length], or null when the model doesn't accept a cap.
/// Reasoning tokens count toward the cap, so reasoning models get extra headroom.
int? maxOutputTokens(ModelCaps caps, Length length) {
  if (caps.params.isNotEmpty && !caps.params.contains('max_tokens')) {
    return null;
  }
  return length.maxTokens + (caps.params.contains('reasoning') ? 1024 : 0);
}

/// A pre-generation cost estimate in USD, or null when OpenRouter publishes no usable price.
/// Text is an upper bound (the output cap); video is per second from the model's SKUs.
({double usd, bool upTo})? estimateCost(
  ContentKind kind,
  ModelCaps caps,
  GenSettings s, {
  required int promptChars,
  double? recentImageCost,
}) {
  switch (kind) {
    case ContentKind.text:
      final p = caps.promptPrice, c = caps.completionPrice;
      final cap = maxOutputTokens(caps, s.length);
      if (p == null || c == null || cap == null) return null;
      return (usd: (promptChars / 4).ceil() * p + cap * c, upTo: true);
    case ContentKind.image:
      return recentImageCost == null
          ? null
          : (usd: recentImageCost, upTo: false);
    case ContentKind.video:
      final secs = s.duration;
      if (secs == null || caps.videoSkus.isEmpty) return null;
      final suffix = switch (s.resolution) {
        '4K' => '_4k',
        '720p' => '_720p',
        '1080p' => '_1080p',
        '360p' => '_360p',
        '480p' => '_480p',
        _ => '',
      };
      final base = 'duration_seconds_${s.audio ? 'with' : 'without'}_audio';
      // Some models (e.g. Wan) price by resolution only, with no audio split.
      final rate =
          caps.videoSkus['$base$suffix'] ??
          caps.videoSkus[base] ??
          caps.videoSkus['duration_seconds$suffix'] ??
          caps.videoSkus['duration_seconds'];
      return rate == null ? null : (usd: rate * secs, upTo: false);
  }
}
