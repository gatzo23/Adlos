import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../crypto/encryption_helper.dart';

class UserSession extends ChangeNotifier {
  static final UserSession instance = UserSession();

  String _myUsername = "";
  List<String> _myUsernameHistory = [];
  String _myContactId = "";
  String _serverUrl = "";

  String get username => _myUsername;
  List<String> get usernameHistory => List.unmodifiable(_myUsernameHistory);
  String get contactId => _myContactId;
  String get serverUrl => _serverUrl;
  bool get isAuthenticated => _myUsername.trim().isNotEmpty && _myContactId.trim().isNotEmpty;

  void setUsername(String value, {bool notify = true}) {
    if (_myUsername != value) {
      _myUsername = value;
      if (notify) notifyListeners();
    }
  }

  void setContactId(String value, {bool notify = true}) {
    if (_myContactId != value) {
      _myContactId = value;
      if (notify) notifyListeners();
    }
  }

  void setUsernameHistory(List<String> history, {bool notify = true}) {
    _myUsernameHistory = List.from(history);
    if (notify) notifyListeners();
  }

  void setServerUrl(String value, {bool notify = true}) {
    if (_serverUrl != value) {
      _serverUrl = value;
      if (notify) notifyListeners();
    }
  }

  /// Initialisiert die Session synchron oder asynchron aus den SharedPreferences
  Future<void> init(SharedPreferences prefs) async {
    _myUsername = prefs.getString('username') ?? "";
    _myUsernameHistory = prefs.getStringList('username_history') ?? [];
    _myContactId = prefs.getString('my_contact_id') ?? "";
    _serverUrl = prefs.getString('server_url') ?? "";
    notifyListeners();
  }

  /// Aktualisiert den Benutzernamen und speichert ihn persistent
  Future<void> updateUsername(String newName, [SharedPreferences? prefs]) async {
    final clean = newName.trim();
    final p = prefs ?? await SharedPreferences.getInstance();
    await p.setString('username', clean);
    _myUsername = clean;
    if (!_myUsernameHistory.contains(clean) && clean.isNotEmpty) {
      _myUsernameHistory.add(clean);
      await p.setStringList('username_history', _myUsernameHistory);
    }
    notifyListeners();
  }

  /// Setzt die Sitzungsdaten zurück (z. B. für Web-Neustart oder Logout)
  Future<void> clearSession([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    await p.remove('username');
    await p.remove('my_contact_id');
    await EncryptionHelper.clearAllRoomKeys();
    _myUsername = "";
    _myContactId = "";
    _myUsernameHistory.clear();
    notifyListeners();
  }

  String getSavedUsername(SharedPreferences prefs) {
    final u = prefs.getString('username');
    if (u != null && u.trim().isNotEmpty) return u.trim();
    final myU = prefs.getString('my_username');
    if (myU != null && myU.trim().isNotEmpty) return myU.trim();
    return _myUsername.trim();
  }

  bool isMeSender(String sender, [SharedPreferences? prefs]) {
    if (sender.isEmpty) return false;
    final s = sender.trim().toLowerCase();
    if (s == 'du') return true;
    if (_myUsername.isNotEmpty && s == _myUsername.trim().toLowerCase()) return true;
    if (_myContactId.isNotEmpty && s == _myContactId.trim().toLowerCase()) return true;
    if (_myUsernameHistory.any((h) => h.trim().toLowerCase() == s)) return true;
    if (prefs != null) {
      final curU = getSavedUsername(prefs).toLowerCase();
      if (curU.isNotEmpty && s == curU) return true;
      final curId = (prefs.getString('my_contact_id') ?? '').trim().toLowerCase();
      if (curId.isNotEmpty && s == curId) return true;
    }
    return false;
  }

  Future<String> getOrCreateDeviceSyncId([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    var id = p.getString('device_sync_id');
    if (id == null || id.isEmpty) {
      final rand = Random.secure();
      id = List.generate(16, (_) => rand.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await p.setString('device_sync_id', id);
    }
    return id;
  }

  // Abwärtskompatible statische Zugriffsmethoden
  static String get myUsername => instance._myUsername;
  static set myUsername(String val) => instance.setUsername(val);

  static List<String> get myUsernameHistory => instance._myUsernameHistory;
  static set myUsernameHistory(List<String> val) => instance.setUsernameHistory(val);

  static String get myContactId => instance._myContactId;
  static set myContactId(String val) => instance.setContactId(val);

  static String staticGetSavedUsername(SharedPreferences prefs) => instance.getSavedUsername(prefs);
  static bool staticIsMeSender(String sender, [SharedPreferences? prefs]) => instance.isMeSender(sender, prefs);
  static Future<String> staticGetOrCreateDeviceSyncId([SharedPreferences? prefs]) => instance.getOrCreateDeviceSyncId(prefs);
}

// Global accessor shortcuts for backwards compatibility
String get myUsername => UserSession.instance.username;
set myUsername(String val) => UserSession.instance.setUsername(val);

List<String> get myUsernameHistory => UserSession.instance.usernameHistory;
set myUsernameHistory(List<String> val) => UserSession.instance.setUsernameHistory(val);

String get myContactId => UserSession.instance.contactId;
set myContactId(String val) => UserSession.instance.setContactId(val);

String getSavedUsername(SharedPreferences prefs) => UserSession.instance.getSavedUsername(prefs);
bool isMeSender(String sender, [SharedPreferences? prefs]) => UserSession.instance.isMeSender(sender, prefs);
Future<String> getOrCreateDeviceSyncId([SharedPreferences? prefs]) => UserSession.instance.getOrCreateDeviceSyncId(prefs);
