/// Standard-Konfiguration für das PocketBase-Relay.
///
/// Für eigene Release-Builds kann die Standard-Relay-URL per
/// `--dart-define-from-file=secrets.json` injiziert werden (siehe `secrets.example.json`).
/// Im Open-Source-Quellcode bleibt dieser Wert leer (`""`).
class DefaultRelayConfig {
  /// Standard-Relay-URL (wird zur Build-Zeit injiziert; leer im Open-Source-Code)
  static const String defaultRelayUrl =
      String.fromEnvironment('ADLOS_RELAY_URL', defaultValue: '');

  /// Prüft, ob ein Standard-Relay zur Build-Zeit konfiguriert wurde.
  static bool get hasDefaultRelay => defaultRelayUrl.isNotEmpty;

  /// Prüft, ob die angegebene URL dem eingebauten Standard-Relay entspricht.
  static bool isDefaultRelay(String url) =>
      hasDefaultRelay && url.trim() == defaultRelayUrl.trim();
}
