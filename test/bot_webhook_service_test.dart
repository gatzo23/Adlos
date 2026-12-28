import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adlos/data/services/bot_webhook_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BotWebhookService (generic connector-agnostic helpers)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('extractTextFromJson and extractMediaFromJson parse nested webhook JSON', () {
      final payload1 = {
        'id': 'bot_123',
        'message': 'Bewegung erkannt!',
        'image': 'https://example.com/snapshot.jpg',
      };
      expect(BotWebhookService.extractTextFromJson(payload1), 'Bewegung erkannt!');
      expect(BotWebhookService.extractMediaFromJson(payload1), 'https://example.com/snapshot.jpg');

      final payload2 = {
        'data': {
          'text': 'Garten Kamera',
          'attachment': {'url': 'data:image/jpeg;base64,/9j/4AAQ'},
        },
      };
      expect(BotWebhookService.extractTextFromJson(payload2), 'Garten Kamera');
      expect(BotWebhookService.extractMediaFromJson(payload2), 'data:image/jpeg;base64,/9j/4AAQ');
    });

    test('matchesLocalRecipient handles broadcasts and targeted recipients', () {
      expect(BotWebhookService.matchesLocalRecipient({'text': 'Broadcast'}, 'u1', 'Kai'), isTrue);
      expect(BotWebhookService.matchesLocalRecipient({'target': 'all'}, 'u1', 'Kai'), isTrue);
      expect(BotWebhookService.matchesLocalRecipient({'to': 'u1'}, 'u1', 'Kai'), isTrue);
      expect(BotWebhookService.matchesLocalRecipient({'recipient': 'Kai'}, 'u1', 'Kai'), isTrue);
      expect(BotWebhookService.matchesLocalRecipient({'to': 'u2'}, 'u1', 'Kai'), isFalse);
    });

    test('isMediaOrUriString distinguishes media paths from plain text', () {
      expect(BotWebhookService.isMediaOrUriString('data:image/png;base64,abc'), isTrue);
      expect(BotWebhookService.isMediaOrUriString('clip.mp4'), isTrue);
      expect(BotWebhookService.isMediaOrUriString('Hallo Welt!'), isFalse);
    });
  });
}
