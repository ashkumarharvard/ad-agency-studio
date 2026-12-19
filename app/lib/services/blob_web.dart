import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

String? bytesToObjectUrl(Uint8List bytes, String mime) =>
    web.URL.createObjectURL(
      web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mime)),
    );

Future<String?> downloadBytes(
  Uint8List bytes,
  String filename,
  String mime,
) async {
  final url = bytesToObjectUrl(bytes, mime)!;
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = filename;
  a.click();
  web.URL.revokeObjectURL(url);
  return null;
}
