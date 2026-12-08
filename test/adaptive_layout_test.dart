import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:adlos/presentation/screens/home/adaptive_main_screen.dart';

void main() {
  testWidgets('AdaptiveMainScreen renders single screen on narrow mobile screens (< 768)', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: AdaptiveMainScreen(
          sidebarBuilder: (context, onSelect, selectedId) => const Scaffold(
            body: Center(child: Text('Mobile Sidebar')),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Mobile Sidebar'), findsOneWidget);
    // Split view VerticalDivider should NOT be present on mobile
    expect(find.byType(VerticalDivider), findsNothing);
  });

  testWidgets('AdaptiveMainScreen renders 2-pane Master-Detail layout on wide screens (>= 768)', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: AdaptiveMainScreen(
          sidebarBuilder: (context, onSelect, selectedId) => const Scaffold(
            body: Center(child: Text('Desktop Sidebar')),
          ),
          detailBuilder: (context, room) => Scaffold(
            body: Center(child: Text('Active Room: ${room.roomName}')),
          ),
        ),
      ),
    );
    await tester.pump();

    // On wide screens, we expect both the sidebar and the placeholder (since no room selected yet)
    expect(find.text('Desktop Sidebar'), findsOneWidget);
    expect(find.byType(VerticalDivider), findsOneWidget);
    expect(find.text('Adlos Desktop & Web'), findsOneWidget);
  });

  testWidgets('AdaptiveMainScreen updates detail pane when a room is selected', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    late void Function(String, String, String, {bool isGroup, bool isSelf}) triggerSelect;

    await tester.pumpWidget(
      MaterialApp(
        home: AdaptiveMainScreen(
          sidebarBuilder: (context, onSelect, selectedId) {
            triggerSelect = onSelect;
            return Scaffold(
              body: ElevatedButton(
                onPressed: () => onSelect('room_1', 'General', 'https://test.server', isGroup: true, isSelf: false),
                child: const Text('Select General'),
              ),
            );
          },
          detailBuilder: (context, room) => Scaffold(
            body: Center(child: Text('Active Room: ${room.roomName}')),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Adlos Desktop & Web'), findsOneWidget);

    // Tap button to select room
    await tester.tap(find.text('Select General'));
    await tester.pump();

    // Now detail pane displays the selected room!
    expect(find.text('Active Room: General'), findsOneWidget);
    expect(find.text('Adlos Desktop & Web'), findsNothing);
  });

  test('SelectedChatRoom model initializes correctly', () {
    const room = SelectedChatRoom(
      roomId: 'room123',
      roomName: 'Family Group',
      serverUrl: 'https://your-pocketbase.example.com',
      isGroup: true,
      isSelf: false,
    );

    expect(room.roomId, 'room123');
    expect(room.roomName, 'Family Group');
    expect(room.serverUrl, 'https://your-pocketbase.example.com');
    expect(room.isGroup, true);
    expect(room.isSelf, false);
  });
}
