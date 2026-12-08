import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:adlos/core/services/media_save_service.dart';
import 'package:adlos/core/utils/video_thumbnail_helper.dart';
import 'package:adlos/presentation/widgets/video_preview_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (MethodCall methodCall) async {
        return '/tmp';
      },
    );
  });

  group('VideoThumbnailHelper Tests', () {
    test('getThumbnailCacheFile computes consistent cache file path based on sha256', () async {
      final file1 = await VideoThumbnailHelper.getThumbnailCacheFile('https://your-pocketbase.example.com/api/files/test.mp4');
      final file2 = await VideoThumbnailHelper.getThumbnailCacheFile('https://your-pocketbase.example.com/api/files/test.mp4');
      final file3 = await VideoThumbnailHelper.getThumbnailCacheFile('https://your-pocketbase.example.com/api/files/other.mp4');

      expect(file1.path, equals(file2.path));
      expect(file1.path, isNot(equals(file3.path)));
      expect(file1.path.endsWith('.jpg'), isTrue);
    });

    test('getThumbnail returns null for empty path', () async {
      final thumb = await VideoThumbnailHelper.getThumbnail('');
      expect(thumb, isNull);
    });
  });

  group('MediaSaveService Tests', () {
    test('saveImage returns failure when all image sources are empty', () async {
      final result = await MediaSaveService.saveImage();
      expect(result.success, isFalse);
      expect(result.message, contains('Bilddaten konnten nicht geladen werden'));
    });

    test('saveVideo returns failure when video file does not exist', () async {
      final result = await MediaSaveService.saveVideo(
        localFilePath: '/non_existent_path/video.mp4',
      );
      expect(result.success, isFalse);
      expect(result.message, contains('Videodatei konnte nicht geladen werden'));
    });

    test('saveImage handles invalid file path gracefully', () async {
      final result = await MediaSaveService.saveImage(
        filePath: '/non_existent_path/image.jpg',
      );
      expect(result.success, isFalse);
    });
  });

  group('VideoPreviewWidget Widget Tests', () {
    testWidgets('renders fallback container and play icon when thumbnail is not loaded', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: VideoPreviewWidget(
              fileUrl: 'https://example.com/test.mp4',
              width: 200,
              height: 150,
            ),
          ),
        ),
      );

      // Verify the play icon and video badge exist
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      expect(find.text('Video'), findsOneWidget);
    });

    testWidgets('triggers onTap and onLongPress callbacks', (WidgetTester tester) async {
      bool tapped = false;
      bool longPressed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VideoPreviewWidget(
              fileUrl: 'https://example.com/test.mp4',
              width: 200,
              height: 150,
              onTap: () => tapped = true,
              onLongPress: () => longPressed = true,
            ),
          ),
        ),
      );

      await tester.tap(find.byType(VideoPreviewWidget));
      await tester.pump();
      expect(tapped, isTrue);

      await tester.longPress(find.byType(VideoPreviewWidget));
      await tester.pump();
      expect(longPressed, isTrue);
    });
  });
}
