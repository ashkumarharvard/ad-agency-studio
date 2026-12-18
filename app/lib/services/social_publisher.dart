import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

const _graph = 'https://graph.facebook.com/v21.0';
const _graphVideo = 'https://graph-video.facebook.com/v21.0';

class PublishException implements Exception {
  final String message;
  const PublishException(this.message);
  @override
  String toString() => message;
}

/// Publishes content directly to the social network APIs from the app.
class SocialPublisher {
  final http.Client _http;
  SocialPublisher({http.Client? client}) : _http = client ?? http.Client();

  /// Returns the external post id.
  Future<String> publish({
    required Map<String, dynamic> account,
    required Map<String, dynamic> content,
    required String caption,
    Uint8List? media,
  }) async {
    final token = '${account['access_token'] ?? ''}';
    final target = '${account['external_id'] ?? ''}';
    if (token.isEmpty || target.isEmpty) {
      throw const PublishException(
          'Social account is missing its ID or access token');
    }
    final kind = content['kind'];
    final text = [
      if (caption.isNotEmpty) caption,
      if (kind == 'text') '${content['text_output'] ?? ''}',
    ].join('\n\n');

    switch (account['platform']) {
      case 'facebook':
        if (kind == 'text') {
          final r = await _http.post(Uri.parse('$_graph/$target/feed'),
              body: {'message': text, 'access_token': token});
          return _id(r);
        }
        final isVideo = kind == 'video';
        final req = http.MultipartRequest(
            'POST',
            Uri.parse(isVideo
                ? '$_graphVideo/$target/videos'
                : '$_graph/$target/photos'))
          ..fields['access_token'] = token
          ..fields[isVideo ? 'description' : 'caption'] = text
          ..files.add(http.MultipartFile.fromBytes('source', media!,
              filename: isVideo ? 'video.mp4' : 'image.png'));
        return _id(await http.Response.fromStream(await _http.send(req)));
      case 'tiktok':
        if (kind != 'video') {
          throw const PublishException('TikTok accepts video posts only');
        }
        final init = await _http.post(
          Uri.parse('https://open.tiktokapis.com/v2/post/publish/video/init/'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json; charset=UTF-8',
          },
          body: jsonEncode({
            'post_info': {'title': text, 'privacy_level': 'SELF_ONLY'},
            'source_info': {
              'source': 'FILE_UPLOAD',
              'video_size': media!.length,
              'chunk_size': media.length,
              'total_chunk_count': 1,
            },
          }),
        );
        final data = _json(init)['data'];
        final upload = await _http.put(Uri.parse(data['upload_url']),
            headers: {
              'Content-Type': 'video/mp4',
              'Content-Range':
                  'bytes 0-${media.length - 1}/${media.length}',
            },
            body: media);
        if (upload.statusCode >= 300) {
          throw PublishException('TikTok upload failed (${upload.statusCode})');
        }
        return '${data['publish_id']}';
      case 'instagram':
        throw const PublishException(
            'Instagram publishing needs a publicly reachable media URL; '
            'enable public media hosting before posting to Instagram');
      default:
        throw PublishException('Unsupported platform ${account['platform']}');
    }
  }

  Map<String, dynamic> _json(http.Response r) {
    Map<String, dynamic>? body;
    try {
      body = jsonDecode(r.body);
    } catch (_) {}
    if (r.statusCode >= 300 || body == null) {
      final err = body?['error'];
      throw PublishException(
          'Post failed (${r.statusCode}): ${err is Map ? err['message'] : r.body}');
    }
    return body;
  }

  String _id(http.Response r) {
    final b = _json(r);
    return '${b['post_id'] ?? b['id']}';
  }
}
