import 'dart:typed_data';
import 'web_file_saver.dart';

Future<WebSaveOutcome> saveBytesInBrowserImpl({
  required Uint8List bytes,
  required String suggestedName,
  required String mimeType,
  required String description,
  required List<String> extensions,
}) async {
  return WebSaveOutcome.unsupported;
}
