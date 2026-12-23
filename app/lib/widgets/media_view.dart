import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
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

class BytesVideo extends StatelessWidget {
  final Uint8List bytes;
  final String mime;
  const BytesVideo({super.key, required this.bytes, this.mime = 'video/mp4'});

  @override
  Widget build(BuildContext context) => useMediaKit
      ? _MediaKitVideo(bytes: bytes, mime: mime)
      : _PluginVideo(bytes: bytes, mime: mime);
}

/// Linux plays through libmpv directly: package:video_player treats any mpv error as fatal,
/// including a failed hardware decoder that mpv recovers from by decoding in software.
bool get useMediaKit =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

class _MediaKitVideo extends StatefulWidget {
  final Uint8List bytes;
  final String mime;
  const _MediaKitVideo({required this.bytes, required this.mime});

  @override
  State<_MediaKitVideo> createState() => _MediaKitVideoState();
}

class _MediaKitVideoState extends State<_MediaKitVideo> {
  final _player = Player();
  late final VideoController _controller;
  StreamSubscription<String>? _errors;
  String? _url;
  String? _lastError;
  Object? _error;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    // Created before opening so mpv gets its video output and reports the frame size.
    _controller = VideoController(_player);
    _errors = _player.stream.error.listen((e) => _lastError = e);
    _open();
  }

  static bool _hasFrame(int? width) => (width ?? 0) > 0;

  // Besides real tracks, mpv always lists 'auto' and 'no'.
  static bool _audioOnly(Tracks t) => t.video.length == 2 && t.audio.length > 2;

  Future<void> _open() async {
    final url = _url = bytesToObjectUrl(widget.bytes, widget.mime);
    try {
      if (url == null) throw 'Video playback is not supported on this platform';
      await _player.open(Media(url), play: false);
      if (!_hasFrame(_player.state.width) &&
          !_audioOnly(_player.state.tracks)) {
        await Future.any([
          _player.stream.width.firstWhere(_hasFrame),
          _player.stream.tracks.firstWhere(_audioOnly),
        ]).timeout(const Duration(seconds: 20));
      }
      if (mounted) setState(() => _ready = true);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is TimeoutException ? _lastError ?? 'timed out' : e,
        );
      }
    }
  }

  @override
  void dispose() {
    _errors?.cancel();
    _player.dispose().whenComplete(() {
      if (_url != null) releaseObjectUrl(_url!);
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Text('Cannot play video: $_error');
    if (!_ready) {
      return const SizedBox(
        height: 200,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final w = _player.state.width ?? 0, h = _player.state.height ?? 0;
    // Wider videos are letterboxed so the player stays tall enough for its controls.
    return AspectRatio(
      aspectRatio: w > 0 && h > 0 ? min(w / h, 16 / 9) : 16 / 9,
      child: Video(controller: _controller),
    );
  }
}

class _PluginVideo extends StatefulWidget {
  final Uint8List bytes;
  final String mime;
  const _PluginVideo({required this.bytes, required this.mime});

  @override
  State<_PluginVideo> createState() => _PluginVideoState();
}

class _PluginVideoState extends State<_PluginVideo> {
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
    return ValueListenableBuilder(
      valueListenable: c,
      builder: (context, v, _) {
        if (v.hasError) return Text('Cannot play video: ${v.errorDescription}');
        if (!v.isInitialized) {
          return const SizedBox(
            height: 200,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(c)),
            VideoProgressIndicator(c, allowScrubbing: true),
            IconButton(
              tooltip: v.isPlaying ? 'Pause' : 'Play',
              icon: Icon(v.isPlaying ? Icons.pause : Icons.play_arrow),
              onPressed: () => v.isPlaying ? c.pause() : c.play(),
            ),
          ],
        );
      },
    );
  }
}
