/// Standard-Konfiguration für WebRTC TURN/STUN Relay-Server.
///
/// ============================================================================
/// HINWEIS FÜR OPEN-SOURCE BEREITSTELLUNG:
/// Vor der Veröffentlichung des Quellcodes als Open-Source-Projekt MÜSSEN
/// diese drei Konstanten (defaultTurnHost, defaultTurnUser, defaultTurnSecret)
/// geleert werden (z. B. auf leere Strings `""` gesetzt werden), damit die
/// private Server-Adresse und Zugangsdaten nicht öffentlich einsehbar sind.
///
/// Ist kein Standard-TURN hinterlegt und hat der Nutzer in den App-Einstellungen
/// keinen eigenen TURN-Server hinterlegt, nutzt Adlos ausschließlich STUN.
/// ============================================================================
class DefaultTurnConfig {
  /// Standard-Host des TURN-Servers (z. B. eigene Domain oder IP-Adresse)
  static const String defaultTurnHost = '217.154.224.6';

  /// Standard-Benutzername für Coturn / TURN
  static const String defaultTurnUser = 'adlos';

  /// Standard-Passwort / Shared Secret für Coturn / TURN
  static const String defaultTurnSecret = 'adlos_turn_secret_2026';

  /// Prüft, ob ein Standard-TURN-Server im Quellcode konfiguriert ist.
  static bool get hasDefaultTurn =>
      defaultTurnHost.isNotEmpty &&
      defaultTurnUser.isNotEmpty &&
      defaultTurnSecret.isNotEmpty;
}
