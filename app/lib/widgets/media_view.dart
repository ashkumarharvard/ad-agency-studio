import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../services/blob.dart';
import '../state/app_state.dart';
import 'common.dart';

final _cache = <int, Uint8List>{};

Future<Uint8List> loadContentBytes(AppState s, Rec content) async {
  final id = content['id'] as int;
  return _cache[id] ??= Uint8List.fromList(
    await s.downloadFile('contents', id, 'file'),
  );
}

String contentMime(Rec c) {
  final f = c['file'];
  if (f is Map && f['content_type'] != null) return f['content_type'];
  return c['kind'] == 'video' ? 'video/mp4' : 'image/png';
}

/// Renders a generated text, image or video from TrailBase.
class ContentMedia extends StatelessWidget {
  final Rec content;
  final bool thumbnail;
  const ContentMedia({
    super.key,
    required this.content,
    this.thumbnail = false,
  });

  @override
  Widget build(BuildContext context) {
    final kind = content['kind'];
    if (kind == 'text' || content['file'] == null) {
      final text = '${content['text_output'] ?? ''}';
      return thumbnail
          ? Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                text,
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            )
          : SelectableText(text);
    }
    if (kind == 'video' && thumbnail) {
      return Container(
        color: Colors.black87,
        alignment: Alignment.center,
        child: const Icon(
          Icons.play_circle_outline,
          color: Colors.white,
          size: 48,
        ),
      );
    }
    final s = AppScope.read(context);
    return FutureView<Uint8List>(
      future: loadContentBytes(s, content),
      builder: (context, bytes) => kind == 'video'
          ? BytesVideo(bytes: bytes, mime: contentMime(content))
          : Image.memory(
              bytes,
              fit: thumbnail ? BoxFit.cover : BoxFit.contain,
              width: double.infinity,
            ),
    );
  }
}

class BytesVideo extends StatefulWidget {
  final Uint8List bytes;
  final String mime;
  const BytesVideo({super.key, required this.bytes, this.mime = 'video/mp4'});

  @override
  State<BytesVideo> createState() => _BytesVideoState();
}

class _BytesVideoState extends State<BytesVideo> {
  VideoPlayerController? _controller;
  String? _url;
  Object? _error;

  @override
  void initState() {
    super.initState();
    final url = _url = bytesToObjectUrl(widget.bytes, widget.mime);
    if (url == null) {
      _error = 'Video playback is not supported on this platform';
      return;
    }
    _controller = VideoPlayerController.networkUrl(Uri.parse(url))
      ..initialize()
          .then((_) {
            if (mounted) setState(() {});
          })
          .catchError((Object e) {
            if (mounted) setState(() => _error = e);
          });
  }

  @override
  void dispose() {
    _controller?.dispose().whenComplete(() {
      if (_url != null) releaseObjectUrl(_url!);
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Text('Cannot play video: $_error');
    final c = _controller!;
    if (!c.value.isInitialized) {
      return const SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
        VideoProgressIndicator(c, allowScrubbing: true),
        ValueListenableBuilder(
          valueListenable: c,
          builder: (context, v, _) => IconButton(
            tooltip: v.isPlaying ? 'Pause' : 'Play',
            icon: Icon(v.isPlaying ? Icons.pause : Icons.play_arrow),
            onPressed: () => v.isPlaying ? c.pause() : c.play(),
          ),
        ),
      ],
    );
  }
}
