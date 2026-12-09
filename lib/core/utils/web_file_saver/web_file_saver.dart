import 'dart:typed_data';
import 'web_file_saver_stub.dart'
    if (dart.library.js_interop) 'web_file_saver_web.dart';

enum WebSaveOutcome {
  savedWithPicker,
  downloadedFallback,
  cancelled,
  unsupported,
}

Future<WebSaveOutcome> saveBytesInBrowser({
  required Uint8List bytes,
  required String suggestedName,
  required String mimeType,
  required String description,
  required List<String> extensions,
}) {
  return saveBytesInBrowserImpl(
    bytes: bytes,
    suggestedName: suggestedName,
    mimeType: mimeType,
    description: description,
    extensions: extensions,
  );
}
