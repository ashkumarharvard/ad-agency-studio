import 'package:ad_agency_studio/services/creative.dart';
import 'package:ad_agency_studio/services/openrouter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const veo = {
    'supported_durations': [4, 6, 8],
    'supported_resolutions': ['720p', '1080p', '4K'],
    'supported_aspect_ratios': ['16:9', '9:16'],
    'generate_audio': true,
    'pricing_skus': {
      'duration_seconds_with_audio': '0.12',
      'duration_seconds_without_audio': '0.10',
      'duration_seconds_with_audio_720p': '0.10',
      'duration_seconds_with_audio_4k': '0.30',
    },
  };

  test(
    'snaps video settings to what the model accepts and prices per second',
    () {
      final caps = ModelCaps.fromCatalog(ContentKind.video, veo);
      final s = GenSettings()
        ..duration = 5
        ..aspectRatio = '1:1';
      s.fit(ContentKind.video, caps);
      expect(s.duration, 6);
      expect(s.aspectRatio, '9:16');
      expect(s.resolution, '720p');
      expect(
        estimateCost(ContentKind.video, caps, s, promptChars: 0)!.usd,
        closeTo(0.60, 1e-9),
      );
      s
        ..resolution = '1080p'
        ..audio = false;
      // No 1080p SKU: the unsuffixed rate applies.
      expect(
        estimateCost(ContentKind.video, caps, s, promptChars: 0)!.usd,
        closeTo(0.60, 1e-9),
      );
      s.resolution = '4K';
      s.audio = true;
      expect(
        estimateCost(ContentKind.video, caps, s, promptChars: 0)!.usd,
        closeTo(1.80, 1e-9),
      );
    },
  );

  test('prices video models without an audio split by resolution', () {
    final caps = ModelCaps.fromCatalog(ContentKind.video, const {
      'supported_durations': [2, 5, 10],
      'supported_resolutions': ['480p', '720p', '1080p'],
      'generate_audio': true,
      'pricing_skus': {
        'duration_seconds_480p': '0.05',
        'duration_seconds_720p': '0.1',
        'input_video_seconds_720p': '0.1',
      },
    });
    final s = GenSettings()
      ..duration = 5
      ..resolution = '480p'
      ..audio = false;
    s.fit(ContentKind.video, caps);
    expect(caps.audioAlways, isFalse);
    expect(
      estimateCost(ContentKind.video, caps, s, promptChars: 0)!.usd,
      closeTo(0.25, 1e-9),
    );
  });

  test('keeps audio on for models that always generate it', () {
    final caps = ModelCaps.fromCatalog(ContentKind.video, const {
      'supported_durations': [3, 4, 5, 6, 8, 10],
      'supported_resolutions': ['720p', '1080p', '4K', '360p'],
      'generate_audio': true,
      'pricing_skus': {
        'duration_seconds_with_audio': '0.104256',
        'duration_seconds_with_audio_360p': '0.023172',
      },
    });
    expect(caps.audioAlways, isTrue);
    expect(ModelCaps.fromCatalog(ContentKind.video, veo).audioAlways, isFalse);
    const toggleOnly = {
      'generate_audio': true,
      'pricing_skus': {'duration_seconds_720p': '0.10'},
    };
    expect(
      ModelCaps.fromCatalog(ContentKind.video, toggleOnly).audioAlways,
      isFalse,
    );
    final s = GenSettings()
      ..duration = 10
      ..resolution = '360p'
      ..audio = false;
    s.fit(ContentKind.video, caps);
    expect(s.audio, isTrue);
    expect(
      estimateCost(ContentKind.video, caps, s, promptChars: 0)!.usd,
      closeTo(0.23172, 1e-9),
    );
    s.resolution = '1080p';
    expect(
      estimateCost(ContentKind.video, caps, s, promptChars: 0)!.usd,
      closeTo(1.04256, 1e-9),
    );
  });

  test('text cost is an upper bound from the length cap', () {
    final caps = ModelCaps.fromCatalog(ContentKind.text, {
      'pricing': {'prompt': '0.000001', 'completion': '0.00001'},
      'supported_parameters': ['temperature', 'max_tokens'],
    });
    final s = GenSettings()..length = Length.short;
    final e = estimateCost(ContentKind.text, caps, s, promptChars: 400)!;
    expect(e.upTo, isTrue);
    expect(e.usd, closeTo(100 * 0.000001 + 150 * 0.00001, 1e-12));
    expect(s.toJson(ContentKind.text)['temperature'], 0.7);
    final reasoning = ModelCaps.fromCatalog(ContentKind.text, {
      'pricing': {'prompt': '0', 'completion': '0.00001'},
      'supported_parameters': ['max_tokens', 'reasoning'],
    });
    expect(maxOutputTokens(reasoning, Length.short), 150 + 1024);
    expect(
      estimateCost(ContentKind.text, reasoning, s, promptChars: 0)!.usd,
      closeTo(1174 * 0.00001, 1e-12),
    );
    final uncapped = ModelCaps.fromCatalog(ContentKind.text, {
      'pricing': {'prompt': '0', 'completion': '0.00001'},
      'supported_parameters': ['temperature'],
    });
    expect(maxOutputTokens(uncapped, Length.short), isNull);
    expect(estimateCost(ContentKind.text, uncapped, s, promptChars: 0), isNull);
  });

  test('image caps drop auto and keep declared options', () {
    final caps = ModelCaps.fromCatalog(ContentKind.image, {
      'supported_parameters': {
        'aspect_ratio': {
          'type': 'enum',
          'values': ['1:1', '16:9', 'auto'],
        },
        'quality': {
          'type': 'enum',
          'values': ['auto', 'low', 'high'],
        },
      },
    });
    final s = GenSettings()..fit(ContentKind.image, caps);
    expect(caps.aspectRatios, ['1:1', '16:9']);
    expect(s.aspectRatio, '1:1');
    expect(s.quality, 'low');
    expect(s.resolution, isNull);
  });

  test('brief includes customer and campaign fields, skipping blanks', () {
    final brief = creativeBrief(
      customer: {'name': 'Acme', 'brand_guidelines': 'Never use red'},
      campaign: {
        'name': 'Spring',
        'objective': 'Launch',
        'audience': 'Students',
        'tone': '',
      },
    )!;
    expect(brief, contains('Brand / customer: Acme'));
    expect(brief, contains('Brand guidelines: Never use red'));
    expect(brief, contains('Target audience: Students'));
    expect(brief, isNot(contains('Tone')));
    expect(creativeBrief(), isNull);

    final s = GenSettings()
      ..format = TextFormat.hashtags
      ..length = Length.short;
    final text = composePrompt(ContentKind.text, 'Sale', s, brief: brief);
    expect(text.prompt, 'Sale');
    expect(text.system, contains('hashtags'));
    expect(text.system, contains('about 50 words'));

    s.style = VisualStyle.photo;
    final image = composePrompt(ContentKind.image, 'Shoe', s, brief: brief);
    expect(image.system, isNull);
    expect(image.prompt, contains('Request: Shoe'));
    expect(image.prompt, contains('photorealistic'));
    expect(
      composePrompt(ContentKind.image, 'Shoe', GenSettings()).prompt,
      'Shoe',
    );
  });

  test('reads which models accept an attached photo', () {
    expect(
      ModelCaps.fromCatalog(ContentKind.text, {
        'architecture': {
          'input_modalities': ['text', 'image'],
        },
      }).imageInputs,
      1,
    );
    expect(ModelCaps.fromCatalog(ContentKind.text, {}).imageInputs, 0);
    expect(
      ModelCaps.fromCatalog(ContentKind.image, {
        'supported_parameters': {
          'input_references': {'type': 'range', 'min': 0, 'max': 3},
        },
      }).imageInputs,
      3,
    );
    expect(
      ModelCaps.fromCatalog(ContentKind.video, {
        'supported_frame_images': ['first_frame', 'last_frame'],
      }).imageInputs,
      1,
    );
    final edit = composePrompt(
      ContentKind.image,
      'Warmer light',
      GenSettings(),
      attached: true,
    );
    expect(edit.prompt, contains('attached photo as the source image'));
    expect(edit.prompt, contains('Request: Warmer light'));
  });

  test('settings round-trip and describe', () {
    final s = GenSettings()
      ..duration = 8
      ..aspectRatio = '9:16'
      ..audio = false
      ..style = VisualStyle.cinematic;
    final json = s.toJson(ContentKind.video);
    final back = GenSettings()..load(json);
    expect(back.duration, 8);
    expect(back.style, VisualStyle.cinematic);
    expect(
      describeSettings(
        '{"style":"cinematic","duration":8,"aspect_ratio":"9:16","audio":false}',
      ),
      'Style: Cinematic · 8 s · 9:16 · No audio',
    );
    expect(describeSettings(null), '');
  });
}
