import 'dart:typed_data';

/// Triggers a browser file download on Web. No-op on non-web platforms.
bool triggerWebDownload(Uint8List bytes, String fileName, String mimeType) {
  return false;
}
