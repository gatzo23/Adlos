import 'dart:convert';
import 'dart:math';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';

class EncryptionHelper {
  /// Generiert einen zufälligen 32-Byte-Schlüssel und codiert ihn als Base64Url
  static String generateRandomKey() {
    final random = Random.secure();
    final values = List<int>.generate(32, (i) => random.nextInt(256));
    return base64Url.encode(values);
  }

  /// Holt den Verschlüsselungsschlüssel für einen Raum aus den SharedPreferences
  static Future<String?> getRoomKey(String roomId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('room_key_$roomId');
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
      // Base64Url-Schlüssel in Key-Objekt konvertieren
      final decodedKey = base64Url.decode(keyBase64);
      final key = enc.Key(Uint8List.fromList(decodedKey));
      
      final iv = enc.IV.fromSecureRandom(16);
      final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
      
      final encrypted = encrypter.encrypt(plainText, iv: iv);
      return "${iv.base64}:${encrypted.base64}";
    } catch (e) {
      debugPrint("Verschlüsselungsfehler: $e");
      return plainText;
    }
  }

  /// Entschlüsselt einen Text mit dem übergebenen Base64-Schlüssel
  /// Falls der Text nicht verschlüsselt ist, wird er im Klartext zurückgegeben.
  static String decryptText(String encryptedText, String keyBase64) {
    if (encryptedText.isEmpty) return encryptedText;
    
    // Einfache Überprüfung auf unser Format (iv:ciphertext)
    final parts = encryptedText.split(':');
    if (parts.length != 2) {
      // Nicht in unserem Verschlüsselungsformat (z.B. alte Klartext-Nachricht)
      return encryptedText;
    }

    try {
      final iv = enc.IV.fromBase64(parts[0]);
      final ciphertext = parts[1];

      final decodedKey = base64Url.decode(keyBase64);
      final key = enc.Key(Uint8List.fromList(decodedKey));
      
      final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
      return encrypter.decrypt64(ciphertext, iv: iv);
    } catch (e) {
      debugPrint("Entschlüsselungsfehler: $e");
      return "[Entschlüsselung fehlgeschlagen]";
    }
  }
}
