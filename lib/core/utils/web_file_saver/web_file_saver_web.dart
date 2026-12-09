import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'web_file_saver.dart';

@JS('window')
external JSObject get _window;

@JS('document')
external JSObject get _document;

@JS('URL')
external JSObject get _urlObj;

@JS('Blob')
external JSFunction get _blobCtor;

Future<WebSaveOutcome> saveBytesInBrowserImpl({
  required Uint8List bytes,
  required String suggestedName,
  required String mimeType,
  required String description,
  required List<String> extensions,
}) async {
  // 1. Native File System Access API (Chrome/Edge/Opera unter HTTPS):
  //    Öffnet ein echtes „Speichern unter…“-Popup zur Wahl des Speicherorts.
  if (_window.has('showSaveFilePicker')) {
    try {
      final acceptMap = <String, Object>{
        mimeType: extensions,
      };
      final options = <String, Object>{
        'suggestedName': suggestedName,
        'types': [
          <String, Object>{
            'description': description,
            'accept': acceptMap,
          },
        ],
      }.jsify();

      final handlePromise = _window.callMethod<JSPromise<JSObject>>(
        'showSaveFilePicker'.toJS,
        options,
      );
      final fileHandle = await handlePromise.toDart;

      final writablePromise = fileHandle.callMethod<JSPromise<JSObject>>(
        'createWritable'.toJS,
      );
      final writable = await writablePromise.toDart;

      final writePromise = writable.callMethod<JSPromise<JSAny?>>(
        'write'.toJS,
        bytes.toJS,
      );
      await writePromise.toDart;

      final closePromise = writable.callMethod<JSPromise<JSAny?>>(
        'close'.toJS,
      );
      await closePromise.toDart;

      return WebSaveOutcome.savedWithPicker;
    } catch (e) {
      final errStr = e.toString();
      // Nutzer hat im „Speichern unter“-Dialog auf Abbrechen geklickt
      if (errStr.contains('AbortError')) {
        return WebSaveOutcome.cancelled;
      }
      // Andere Fehler (z. B. fehlende User-Gesture oder Browser-Einschränkung) -> Fallback unten
    }
  }

  // 2. Fallback: Blob + <a download="...">
  try {
    final blobOpts = <String, Object>{'type': mimeType}.jsify() as JSObject;
    final blob = _blobCtor.callAsConstructor<JSObject>(<JSAny>[bytes.toJS].toJS, blobOpts);
    final objectUrl = _urlObj.callMethod<JSString>('createObjectURL'.toJS, blob);

    final anchor = _document.callMethod<JSObject>('createElement'.toJS, 'a'.toJS);
    anchor.setProperty('href'.toJS, objectUrl);
    anchor.setProperty('download'.toJS, suggestedName.toJS);
    anchor.setProperty('style'.toJS, 'display:none'.toJS);

    final body = _document.getProperty<JSObject>('body'.toJS);
    body.callMethod<JSAny?>('appendChild'.toJS, anchor);
    anchor.callMethod<JSAny?>('click'.toJS);
    body.callMethod<JSAny?>('removeChild'.toJS, anchor);

    Future.delayed(const Duration(seconds: 5), () {
      try {
        _urlObj.callMethod<JSAny?>('revokeObjectURL'.toJS, objectUrl);
      } catch (_) {}
    });

    return WebSaveOutcome.downloadedFallback;
  } catch (_) {
    return WebSaveOutcome.unsupported;
  }
}
