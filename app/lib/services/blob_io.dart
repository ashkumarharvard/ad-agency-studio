import 'dart:io';
import 'dart:typed_data';

Directory? _mediaDir;
var _mediaSeq = 0;

/// Desktop: media players need a file. Each call writes a new file in a private (0700) temp
/// directory; [releaseObjectUrl] deletes it.
String? bytesToObjectUrl(Uint8List bytes, String mime) {
  final dir = _mediaDir ??= Directory.systemTemp.createTempSync('ad_agency_');
  final f = File('${dir.path}/${_mediaSeq++}.${mime.split('/').last}');
  f.writeAsBytesSync(bytes, flush: true);
  return f.uri.toString();
}

void releaseObjectUrl(String url) {
  try {
    File.fromUri(Uri.parse(url)).deleteSync();
  } catch (_) {}
}

/// Saves into ~/Downloads (or the home directory) and returns the path.
Future<String?> downloadBytes(
  Uint8List bytes,
  String filename,
  String mime,
) async {
  final home = Platform.environment['HOME'] ?? Directory.current.path;
  final downloads = Directory('$home/Downloads');
  final dir = downloads.existsSync() ? downloads : Directory(home);
  filename = safeFilename(filename);
  var f = File('${dir.path}/$filename');
  for (var i = 1; f.existsSync(); i++) {
    final dot = filename.lastIndexOf('.');
    final name = dot < 0
        ? '$filename ($i)'
        : '${filename.substring(0, dot)} ($i)${filename.substring(dot)}';
    f = File('${dir.path}/$name');
  }
  await f.writeAsBytes(bytes, flush: true);
  return f.path;
}

/// Keeps only the last path segment, so a shared filename can't leave the target folder.
String safeFilename(String name) {
  final base = name
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'[\x00-\x1f]'), '')
      .replaceFirst(RegExp(r'^\.+'), '')
      .trim();
  return base.isEmpty ? 'download' : base;
}
