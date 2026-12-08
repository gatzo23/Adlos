/// Standard-Konfiguration für WebRTC TURN/STUN Relay-Server.
///
/// Für eigene Release-Builds können die Werte per `--dart-define-from-file=secrets.json`
/// injiziert werden (siehe `secrets.example.json`). Ohne hinterlegte Werte nutzt
/// Adlos standardmäßig STUN bzw. den in den App-Einstellungen konfigurierten TURN-Server.
class DefaultTurnConfig {
  /// Standard-Host des TURN-Servers (z. B. eigene Domain oder IP-Adresse)
  static const String defaultTurnHost =
      String.fromEnvironment('ADLOS_TURN_HOST', defaultValue: '');

  /// Standard-Benutzername für Coturn / TURN
  static const String defaultTurnUser =
      String.fromEnvironment('ADLOS_TURN_USER', defaultValue: '');

  /// Standard-Passwort / Shared Secret für Coturn / TURN
  static const String defaultTurnSecret =
      String.fromEnvironment('ADLOS_TURN_SECRET', defaultValue: '');

  /// Prüft, ob ein Standard-TURN-Server zur Build-Zeit konfiguriert wurde.
  static bool get hasDefaultTurn =>
      defaultTurnHost.isNotEmpty &&
      defaultTurnUser.isNotEmpty &&
      defaultTurnSecret.isNotEmpty;
}
