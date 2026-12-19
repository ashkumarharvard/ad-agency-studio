import 'dart:io';
import 'dart:typed_data';

/// Desktop: media players need a file, so the bytes go to a temp file.
String? bytesToObjectUrl(Uint8List bytes, String mime) {
  final ext = mime.split('/').last;
  final f = File(
    '${Directory.systemTemp.path}/ad_agency_${Object.hashAll(bytes.take(4096))}_${bytes.length}.$ext',
  );
  if (!f.existsSync() || f.lengthSync() != bytes.length) {
    f.writeAsBytesSync(bytes, flush: true);
  }
  return f.uri.toString();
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
