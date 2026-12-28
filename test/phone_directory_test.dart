import 'package:flutter_test/flutter_test.dart';
import 'package:adlos/core/crypto/encryption_helper.dart';
import 'package:adlos/core/services/phone_directory_service.dart';

void main() {
  group('PhoneDirectoryService', () {
    test('normalizes German and international numbers to E.164', () {
      expect(PhoneDirectoryService.normalizePhoneNumber('0170 / 123 45 67'), '+491701234567');
      expect(PhoneDirectoryService.normalizePhoneNumber('+49 (0) 170-1234567'), '+491701234567');
      expect(PhoneDirectoryService.normalizePhoneNumber('0049 170 1234567'), '+491701234567');
      expect(PhoneDirectoryService.normalizePhoneNumber('+90 532 123 45 67'), '+905321234567');
      expect(PhoneDirectoryService.normalizePhoneNumber('123'), '');
    });

    test('derives deterministic opaque directory room and AES-256 key', () {
      final r1 = PhoneDirectoryService.deriveDirectoryRoom('+491701234567');
      final r2 = PhoneDirectoryService.deriveDirectoryRoom('+491701234567');
      final r3 = PhoneDirectoryService.deriveDirectoryRoom('+491709999999');

      expect(r1, startsWith('pdir_'));
      expect(r1.length, 21);
      expect(r1, r2);
      expect(r1, isNot(r3));
      expect(r1.contains('1701234567'), isFalse);

      final key = PhoneDirectoryService.deriveDirectoryKey('+491701234567');
      final enc = EncryptionHelper.encryptText('{"contact_id":"abc","name":"Max"}', key);
      final dec = EncryptionHelper.decryptText(enc, key);
      expect(dec, '{"contact_id":"abc","name":"Max"}');
    });
  });
}
