import 'package:adlos/core/theme/app_theme.dart';
import 'package:adlos/presentation/screens/chat/widgets/chat_message_bubble.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocketbase/pocketbase.dart';

void main() {
  testWidgets('renders Markdown [Headline](URL) and raw URLs as clickable spans', (
    WidgetTester tester,
  ) async {
    const sample =
        '🗞️ Technik\n• [Home Assistant 2027.1 erschienen](https://www.heise.de/news/1)\n• Direktlink: https://example.com/test';

    final msg = RecordModel({
      'id': 'msg_1',
      'room': 'room_1',
      'sender': 'Home Assistant',
      'text': sample,
      'type': 'text',
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(AppThemeMode.ocean),
        home: Scaffold(
          body: ChatMessageBubble(
            message: msg,
            text: sample,
            type: 'text',
            sender: 'Home Assistant',
            isMe: false,
            timeText: '11:30',
            roomKey: null,
            roomId: 'room_1',
            serverUrl: 'https://pb.example.test',
            isHomeAssistantRoom: true,
            pb: PocketBase('https://pb.example.test'),
          ),
        ),
      ),
    );

    final richTexts = tester.widgetList<RichText>(find.byType(RichText));
    final matching = richTexts.where((rt) {
      final plain = rt.text.toPlainText();
      return plain.contains('Home Assistant 2027.1 erschienen');
    }).toList();

    expect(matching, isNotEmpty);
    final rootSpan = matching.first.text as TextSpan;
    final plainText = rootSpan.toPlainText();

    // Markdown syntax must not leak into visible text
    expect(plainText, contains('Home Assistant 2027.1 erschienen'));
    expect(plainText, isNot(contains('[Home Assistant')));
    expect(plainText, isNot(contains('https://www.heise.de/news/1')));
    // Raw URL remains visible and clickable
    expect(plainText, contains('https://example.com/test'));

    final clickableSpans = <TextSpan>[];
    rootSpan.visitChildren((span) {
      if (span is TextSpan && span.recognizer is TapGestureRecognizer) {
        clickableSpans.add(span);
      }
      return true;
    });

    expect(clickableSpans.length, 2);
    expect(clickableSpans[0].text, 'Home Assistant 2027.1 erschienen');
    expect(clickableSpans[1].text, 'https://example.com/test');
  });
}
