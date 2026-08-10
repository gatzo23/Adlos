import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';

class EncryptionHelper {
  /// Berechnet eine deterministische 15-stellige PocketBase-kompatible Room-ID für zwei Kontakte
  static String deriveRoomId(String idA, String idB) {
    final sorted = [idA, idB]..sort();
    final combined = sorted.join('_');
    final bytes = utf8.encode(combined);
    final hash = sha256.convert(bytes).toString();
    // Gibt die ersten 15 Hex-Zeichen zurück (garantiert kleingeschrieben und alphanumerisch)
    return hash.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase().substring(0, 15);
  }

  /// Generiert einen zufälligen 32-Byte-Schlüssel und codiert ihn als Base64Url
  static String generateRandomKey() {
    final random = Random.secure();
    final values = List<int>.generate(32, (i) => random.nextInt(256));
    return base64Url.encode(values);
  }

  /// Generiert einen deterministischen E2EE-Schlüssel für einen Raum als Fallback
  static String deriveDeterministicRoomKey(String roomId) {
    final bytes = utf8.encode('adlos_e2ee_secret_v1_$roomId');
    final hash = sha256.convert(bytes);
    return base64Url.encode(hash.bytes);
  }

  /// Holt den Verschlüsselungsschlüssel für einen Raum (Direkt-Chats nutzen immer den deterministischen E2EE-Schlüssel)
  static Future<String> getRoomKey(String roomId) async {
    if (!roomId.startsWith('g_')) {
      return deriveDeterministicRoomKey(roomId);
    }
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getString('room_key_$roomId');
    if (key != null && key.trim().isNotEmpty) {
      return key.trim();
    }
    return deriveDeterministicRoomKey(roomId);
  }

  static Uint8List _decodeKeyBytes(String keyStr) {
    String normalized = keyStr.trim();
    try {
      return Uint8List.fromList(base64Url.decode(normalized));
    } catch (_) {
      try {
        normalized = normalized.replaceAll('-', '+').replaceAll('_', '/');
        while (normalized.length % 4 != 0) {
          normalized += '=';
        }
        return Uint8List.fromList(base64.decode(normalized));
      } catch (_) {
        final bytes = utf8.encode(keyStr.padRight(32, '0').substring(0, 32));
        return Uint8List.fromList(bytes);
      }
    }
  }

  /// Speichert den Verschlüsselungsschlüssel für einen Raum in den SharedPreferences
  static Future<void> saveRoomKey(String roomId, String keyBase64) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('room_key_$roomId', keyBase64);
  }

  /// Verschlüsselt einen Klartext mit dem übergebenen Base64-Schlüssel (AES-256-CBC mit zufälligem IV)
  /// Das Ergebnis hat das Format: iv_base64:ciphertext_base64
  static String encryptText(String plainText, String keyBase64) {
    if (plainText.isEmpty) return plainText;
    try {
      final keyBytes = _decodeKeyBytes(keyBase64);
      final key = enc.Key(Uint8List.fromList(keyBytes));
      
      final iv = enc.IV.fromSecureRandom(16);
      final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
      
      final encrypted = encrypter.encrypt(plainText, iv: iv);
      return "${iv.base64}:${encrypted.base64}";
    } catch (e) {
      debugPrint("Verschlüsselungsfehler: $e");
      return plainText;
    }
  }

  /// Entschlüsselt einen Text mit dem übergebenen Base64-Schlüssel (mit Fallback)
  static String decryptText(String encryptedText, String keyBase64, {String? roomId}) {
    if (encryptedText.isEmpty) return encryptedText;
    
    final parts = encryptedText.split(':');
    if (parts.length != 2) {
      return encryptedText;
    }

    try {
      final iv = enc.IV.fromBase64(parts[0]);
      final ciphertext = parts[1];

      final keyBytes = _decodeKeyBytes(keyBase64);
      final key = enc.Key(Uint8List.fromList(keyBytes));
      
      final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
      return encrypter.decrypt64(ciphertext, iv: iv);
    } catch (e) {
      if (roomId != null && roomId.isNotEmpty) {
        try {
          final detKey = deriveDeterministicRoomKey(roomId);
          if (detKey != keyBase64) {
            final iv = enc.IV.fromBase64(parts[0]);
            final ciphertext = parts[1];
            final keyBytes = _decodeKeyBytes(detKey);
            final key = enc.Key(Uint8List.fromList(keyBytes));
            final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
            return encrypter.decrypt64(ciphertext, iv: iv);
          }
        } catch (_) {}
      }
      debugPrint("Entschlüsselungsfehler: $e");
      return "[Entschlüsselung fehlgeschlagen]";
    }
  }

  /// Verschlüsselt Daten mit einem Passwort (Schlüssel wird durch Padding auf 32 Bytes erzeugt)
  static String encryptWithPassword(String plainText, String password) {
    final keyString = password.padRight(32, 'X').substring(0, 32);
    final keyBytes = utf8.encode(keyString);
    final key = enc.Key(Uint8List.fromList(keyBytes));
    
    final iv = enc.IV.fromSecureRandom(16);
    final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
    
    final encrypted = encrypter.encrypt(plainText, iv: iv);
    return "${iv.base64}:${encrypted.base64}";
  }

  /// Entschlüsselt Daten mit einem Passwort
  static String? decryptWithPassword(String encryptedText, String password) {
    try {
      final parts = encryptedText.split(':');
      if (parts.length != 2) return null;

      final keyString = password.padRight(32, 'X').substring(0, 32);
      final keyBytes = utf8.encode(keyString);
      final key = enc.Key(Uint8List.fromList(keyBytes));

      final iv = enc.IV.fromBase64(parts[0]);
      final ciphertext = parts[1];

      final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
      return encrypter.decrypt64(ciphertext, iv: iv);
    } catch (e) {
      debugPrint("Fehler bei Passwort-Entschlüsselung: $e");
      return null;
    }
  }

  /// Verschlüsselt eine Datei (Bytes) mit dem übergebenen Base64-Schlüssel.
  /// Das Ergebnis enthält die ersten 16 Bytes als IV gefolgt von den verschlüsselten Daten.
  static Uint8List encryptBytes(Uint8List fileBytes, String keyBase64) {
    try {
      final decodedKey = base64Url.decode(keyBase64);
      final key = enc.Key(Uint8List.fromList(decodedKey));
      final iv = enc.IV.fromSecureRandom(16);
      final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
      
      final encrypted = encrypter.encryptBytes(fileBytes, iv: iv);
      
      final builder = BytesBuilder();
      builder.add(iv.bytes);
      builder.add(encrypted.bytes);
      return builder.toBytes();
    } catch (e) {
      debugPrint("Fehler bei der Dateiverschlüsselung: $e");
      return fileBytes;
    }
  }

  /// Entschlüsselt eine Datei (Bytes) mit dem übergebenen Base64-Schlüssel.
  /// Erwartet, dass die ersten 16 Bytes der IV entsprechen.
  static Uint8List decryptBytes(Uint8List encryptedFileBytes, String keyBase64) {
    if (encryptedFileBytes.length <= 16) return encryptedFileBytes;
    try {
      final ivBytes = encryptedFileBytes.sublist(0, 16);
      final cipherBytes = encryptedFileBytes.sublist(16);
      
      final iv = enc.IV(ivBytes);
      final decodedKey = base64Url.decode(keyBase64);
      final key = enc.Key(Uint8List.fromList(decodedKey));
      final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
      
      final decrypted = encrypter.decryptBytes(enc.Encrypted(cipherBytes), iv: iv);
      return Uint8List.fromList(decrypted);
    } catch (e) {
      debugPrint("Fehler bei der Dateientschlüsselung: $e");
      return encryptedFileBytes;
    }
  }
}
