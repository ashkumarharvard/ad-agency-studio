import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../config.dart';
import 'creative.dart';

enum ContentKind { text, image, video }

class OpenRouterModel {
  final String id;
  final String name;
  final String pricing;
  final ModelCaps caps;

  const OpenRouterModel(
    this.id,
    this.name,
    this.pricing, [
    this.caps = ModelCaps.none,
  ]);

  /// Keeps only admin-approved models, in approval order. Approved IDs missing
  /// from the remote catalog are still offered so generation keeps working.
  static List<OpenRouterModel> approved(
    List<OpenRouterModel> catalog,
    List<String> approvedIds,
  ) {
    final byId = {for (final m in catalog) m.id: m};
    return [
      for (final id in approvedIds) byId[id] ?? OpenRouterModel(id, id, ''),
    ];
  }
}

class Usage {
  final int promptTokens;
  final int completionTokens;
  final int totalTokens;
  final double cost;
  final String? generationId;

  int get tokens =>
      totalTokens == 0 ? promptTokens + completionTokens : totalTokens;

  Map<String, dynamic> toRecord() => {
    'prompt_tokens': promptTokens,
    'completion_tokens': completionTokens,
    'total_tokens': tokens,
    'cost': cost,
    'generation_id': generationId,
  };

  const Usage({
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.totalTokens = 0,
    this.cost = 0,
    this.generationId,
  });

  factory Usage.fromJson(Map<String, dynamic>? json, {String? generationId}) {
    if (json == null) return Usage(generationId: generationId);
    int asInt(Object? v) => v is num ? v.toInt() : 0;
    return Usage(
      promptTokens: asInt(json['prompt_tokens'] ?? json['input_tokens']),
      completionTokens: asInt(
        json['completion_tokens'] ?? json['output_tokens'],
      ),
      totalTokens: asInt(json['total_tokens']),
      cost: json['cost'] is num ? (json['cost'] as num).toDouble() : 0,
      generationId: generationId,
    );
  }
}

class GenerationResult {
  final String? text;
  final Uint8List? bytes;
  final String? mimeType;
  final Usage usage;

  const GenerationResult({
    this.text,
    this.bytes,
    this.mimeType,
    required this.usage,
  });
}

class OpenRouterException implements Exception {
  final String message;
  const OpenRouterException(this.message);
  @override
  String toString() => message;
}

/// The video was generated (and billed) but could not be downloaded.
class VideoDownloadException extends OpenRouterException {
  final Usage usage;
  const VideoDownloadException(super.message, this.usage);
}

/// Calls OpenRouter directly from the app over HTTPS.
class OpenRouterService {
  final String apiKey;
  final http.Client _http;

  OpenRouterService(this.apiKey, {http.Client? client})
    : _http = client ?? http.Client();

  Map<String, String> get _headers => {
    'Authorization': 'Bearer $apiKey',
    'Content-Type': 'application/json',
    'X-Title': 'Ad Agency Studio',
  };

  static Future<List<OpenRouterModel>> listModels(
    ContentKind kind, {
    http.Client? client,
  }) async {
    final c = client ?? http.Client();
    final path = switch (kind) {
      ContentKind.text => '/models?output_modalities=text',
      ContentKind.image => '/images/models',
      ContentKind.video => '/videos/models',
    };
    final resp = await c.get(Uri.parse('$openRouterBase$path'));
    if (resp.statusCode != 200) {
      throw OpenRouterException('Failed to load models (${resp.statusCode})');
    }
    final data = (jsonDecode(resp.body)['data'] as List).cast<Map>();
    return data.map((m) {
      final pricing = m['pricing'];
      String price = '';
      if (pricing is Map && pricing['prompt'] != null) {
        final p = double.tryParse('${pricing['prompt']}') ?? 0;
        final c = double.tryParse('${pricing['completion']}') ?? 0;
        price =
            '\$${(p * 1e6).toStringAsFixed(2)} in / \$${(c * 1e6).toStringAsFixed(2)} out per 1M tokens';
      }
      return OpenRouterModel(
        '${m['id']}',
        '${m['name'] ?? m['id']}',
        price,
        ModelCaps.fromCatalog(kind, m),
      );
    }).toList()..sort((a, b) => a.id.compareTo(b.id));
  }

  Future<GenerationResult> generateText(
    String model,
    String prompt, {
    String? system,
    double? temperature,
    int? maxTokens,
    bool reasoning = false,
    String? imageUrl,
  }) async {
    final resp = await _http.post(
      Uri.parse('$openRouterBase/chat/completions'),
      headers: _headers,
      body: jsonEncode({
        'model': model,
        'messages': [
          if (system != null) {'role': 'system', 'content': system},
          {
            'role': 'user',
            'content': imageUrl == null
                ? prompt
                : [
                    {'type': 'text', 'text': prompt},
                    {
                      'type': 'image_url',
                      'image_url': {'url': imageUrl},
                    },
                  ],
          },
        ],
        'temperature': ?temperature,
        'max_tokens': ?maxTokens,
        if (reasoning) 'reasoning': {'effort': 'low'},
        'usage': {'include': true},
      }),
    );
    final body = _decode(resp);
    final text = body['choices']?[0]?['message']?['content'];
    return GenerationResult(
      text: text is String ? text : jsonEncode(text),
      usage: Usage.fromJson(body['usage'], generationId: body['id']),
    );
  }

  Future<GenerationResult> generateImage(
    String model,
    String prompt, {
    String? aspectRatio,
    String? resolution,
    String? quality,
    String? referenceUrl,
  }) async {
    final resp = await _http.post(
      Uri.parse('$openRouterBase/images'),
      headers: _headers,
      body: jsonEncode({
        'model': model,
        'prompt': prompt,
        'response_format': 'b64_json',
        'aspect_ratio': ?aspectRatio,
        'resolution': ?resolution,
        'quality': ?quality,
        if (referenceUrl != null)
          'input_references': [
            {
              'type': 'image_url',
              'image_url': {'url': referenceUrl},
            },
          ],
      }),
    );
    final body = _decode(resp);
    final image = (body['data'] as List).first as Map;
    Uint8List bytes;
    if (image['b64_json'] != null) {
      bytes = base64Decode(image['b64_json']);
    } else {
      final dl = await _http.get(Uri.parse(image['url']));
      bytes = dl.bodyBytes;
    }
    return GenerationResult(
      bytes: bytes,
      mimeType: image['media_type'] ?? 'image/png',
      usage: Usage.fromJson(body['usage']),
    );
  }

  /// Submits a video job, polls until completion and downloads the MP4.
  /// [onSubmitted] receives the job id as soon as OpenRouter accepts the job.
  Future<GenerationResult> generateVideo(
    String model,
    String prompt, {
    int? duration,
    String? aspectRatio,
    String? resolution,
    bool? generateAudio,
    String? firstFrameUrl,
    void Function(String status)? onProgress,
    Future<void> Function(String jobId)? onSubmitted,
    Duration pollInterval = const Duration(seconds: 10),
    int maxPolls = 120,
  }) async {
    final submit = await _http.post(
      Uri.parse('$openRouterBase/videos'),
      headers: _headers,
      body: jsonEncode({
        'model': model,
        'prompt': prompt,
        'duration': ?duration,
        'aspect_ratio': ?aspectRatio,
        'resolution': ?resolution,
        'generate_audio': ?generateAudio,
        if (firstFrameUrl != null)
          'frame_images': [
            {
              'type': 'image_url',
              'image_url': {'url': firstFrameUrl},
              'frame_type': 'first_frame',
            },
          ],
      }),
    );
    final job = _decode(submit);
    await onSubmitted?.call('${job['id']}');
    return _pollVideo(
      job,
      onProgress: onProgress,
      pollInterval: pollInterval,
      maxPolls: maxPolls,
    );
  }

  /// Continues a video job started earlier, e.g. after the app was closed.
  Future<GenerationResult> resumeVideo(
    String jobId, {
    void Function(String status)? onProgress,
    Duration pollInterval = const Duration(seconds: 10),
    int maxPolls = 120,
  }) async {
    final job = _decode(
      await _http.get(
        Uri.parse('$openRouterBase/videos/$jobId'),
        headers: _headers,
      ),
    );
    return _pollVideo(
      job,
      onProgress: onProgress,
      pollInterval: pollInterval,
      maxPolls: maxPolls,
    );
  }

  Future<GenerationResult> _pollVideo(
    Map<String, dynamic> job, {
    void Function(String status)? onProgress,
    required Duration pollInterval,
    required int maxPolls,
  }) async {
    final pollingUrl =
        job['polling_url'] as String? ?? '$openRouterBase/videos/${job['id']}';
    for (var i = 0; i < maxPolls; i++) {
      final status = job['status'];
      onProgress?.call(
        '$status${job['progress'] != null ? ' ${(job['progress'] as num).toStringAsFixed(0)}%' : ''}',
      );
      if (status == 'completed') break;
      if (['failed', 'cancelled', 'expired'].contains(status)) {
        throw OpenRouterException('Video generation $status: ${job['error']}');
      }
      await Future.delayed(pollInterval);
      job = _decode(await _http.get(Uri.parse(pollingUrl), headers: _headers));
    }
    if (job['status'] != 'completed') {
      throw const OpenRouterException('Video generation timed out');
    }
    final usage = Usage.fromJson(
      job['usage'],
      generationId: job['generation_id'],
    );
    final url = (job['unsigned_urls'] as List).first as String;
    final dl = await _http.get(Uri.parse(url), headers: _headers);
    if (dl.statusCode != 200) {
      throw VideoDownloadException(
        'Video download failed (${dl.statusCode})',
        usage,
      );
    }
    return GenerationResult(
      bytes: dl.bodyBytes,
      mimeType: 'video/mp4',
      usage: usage,
    );
  }

  /// Key-scoped spend and limit. Works with any API key.
  Future<Map<String, dynamic>> keyInfo() async {
    final resp = await _http.get(
      Uri.parse('$openRouterBase/key'),
      headers: _headers,
    );
    return _decode(resp)['data'] as Map<String, dynamic>;
  }

  /// Account balance. Requires a management or org-admin key; may return 403.
  Future<({double total, double used})?> credits() async {
    final resp = await _http.get(
      Uri.parse('$openRouterBase/credits'),
      headers: _headers,
    );
    if (resp.statusCode != 200) return null;
    final data = jsonDecode(resp.body)['data'];
    return (
      total: (data['total_credits'] as num).toDouble(),
      used: (data['total_usage'] as num).toDouble(),
    );
  }

  Map<String, dynamic> _decode(http.Response resp) {
    Map<String, dynamic>? body;
    try {
      body = jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {}
    if (resp.statusCode < 200 || resp.statusCode >= 300 || body == null) {
      final msg = body?['error'] is Map
          ? body!['error']['message']
          : resp.body.isEmpty
          ? 'HTTP ${resp.statusCode}'
          : resp.body;
      throw OpenRouterException('OpenRouter error (${resp.statusCode}): $msg');
    }
    return body;
  }
}
