import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pocketbase/pocketbase.dart';
import 'core/crypto/encryption_helper.dart';
import 'data/datasources/local/database_helper.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:app_links/app_links.dart';
import 'package:local_auth/local_auth.dart';
import 'core/webrtc/webrtc_call_manager.dart';
import 'presentation/screens/call/call_screen.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:zxing_lib/zxing.dart';
import 'package:zxing_lib/common.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:open_filex/open_filex.dart';
import 'package:video_compress/video_compress.dart';
import 'core/network/http_factory/http_factory.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_background_service_android/flutter_background_service_android.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'dart:ui';
import 'dart:convert';
import 'dart:async';
import 'package:http_parser/http_parser.dart';
import 'package:flutter/gestures.dart';
import 'dart:math';

import 'domain/models/contact.dart';
import 'domain/models/bot_scan_result.dart';
import 'core/network/pocketbase_manager.dart';
import 'core/notifications/notification_constants.dart';
import 'core/notifications/notification_service.dart';
import 'core/events/app_events.dart';
import 'core/session/user_session.dart';
import 'data/services/home_assistant_service.dart';
import 'data/services/sync_service.dart';
import 'presentation/dialogs/my_qr_dialog.dart';
import 'presentation/dialogs/export_account_dialog.dart';
import 'presentation/dialogs/task_dialogs.dart';
import 'presentation/screens/auth/app_lock_screen.dart';
import 'presentation/screens/scanner/qr_scanner_screen.dart';
import 'core/navigation/navigation_service.dart';
import 'core/services/background_message_service.dart';
import 'presentation/dialogs/bot_setup_dialog.dart';
import 'presentation/screens/auth/username_screen.dart';
import 'presentation/screens/home/home_screen.dart';
import 'presentation/screens/home/adaptive_main_screen.dart';
import 'presentation/screens/chat/chat_room_screen.dart';
import 'data/repositories/contact_repository.dart';
import 'core/theme/color_utils.dart';
import 'presentation/widgets/adlos_logo.dart';
import 'presentation/widgets/audio_bubble.dart';
import 'presentation/widgets/encrypted_image.dart';
import 'presentation/widgets/cards/task_card_widget.dart';
import 'presentation/widgets/cards/group_invite_card_widget.dart';
import 'presentation/screens/media/media_gallery_screen.dart';
import 'core/l10n/app_localizations.dart';

export 'domain/models/contact.dart';
export 'domain/models/bot_scan_result.dart';
export 'core/network/pocketbase_manager.dart';
export 'core/notifications/notification_constants.dart';
export 'core/notifications/notification_service.dart';
export 'core/events/app_events.dart';
export 'core/session/user_session.dart';
export 'data/services/home_assistant_service.dart';
export 'data/services/sync_service.dart';
export 'presentation/dialogs/my_qr_dialog.dart';
export 'presentation/dialogs/export_account_dialog.dart';
export 'presentation/dialogs/task_dialogs.dart';
export 'presentation/screens/auth/app_lock_screen.dart';
export 'presentation/screens/scanner/qr_scanner_screen.dart';
export 'core/navigation/navigation_service.dart';
export 'core/services/background_message_service.dart';
export 'presentation/dialogs/bot_setup_dialog.dart';
export 'presentation/screens/auth/username_screen.dart';
export 'presentation/screens/home/home_screen.dart';
export 'presentation/screens/home/adaptive_main_screen.dart';
export 'presentation/screens/chat/chat_room_screen.dart';
export 'data/repositories/contact_repository.dart';
export 'core/theme/color_utils.dart';
export 'presentation/widgets/adlos_logo.dart';
export 'presentation/widgets/audio_bubble.dart';
export 'presentation/widgets/encrypted_image.dart';
export 'presentation/widgets/cards/task_card_widget.dart';
export 'presentation/widgets/cards/group_invite_card_widget.dart';
export 'presentation/screens/media/media_gallery_screen.dart';
export 'core/l10n/app_localizations.dart';


void _handleNotificationTap(String payload) async {
  try {
    final data = jsonDecode(payload);
    final roomId = data['roomId'];
    final roomName = data['roomName'];
    if (roomId != null && roomName != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final bgMyId = prefs.getString('my_contact_id') ?? myContactId;
      if (bgMyId.isNotEmpty) {
        myContactId = bgMyId;
      }
      final list = await getContacts();
      final contact = list.firstWhere(
        (c) => (c.id == 'homeassistant_bot' || c.isGroup)
            ? (c.id == roomId || EncryptionHelper.deriveRoomId(bgMyId, c.id) == roomId || EncryptionHelper.deriveRoomIdAlt(bgMyId, c.id) == roomId)
            : (EncryptionHelper.deriveRoomId(bgMyId, c.id) == roomId || EncryptionHelper.deriveRoomIdAlt(bgMyId, c.id) == roomId),
        orElse: () => Contact(id: '', name: '', serverUrl: ''),
      );
      final roomServerUrl = contact.serverUrl.isEmpty ? serverUrl : contact.serverUrl;

      // Füge den Kontakt/Raum zu active_chats hinzu, damit er beim Zurückgehen im Chat-Tab erscheint
      if (contact.id.isNotEmpty) {
        final activeIds = prefs.getStringList('active_chats') ?? [];
        if (!activeIds.contains(contact.id)) {
          activeIds.add(contact.id);
          await prefs.setStringList('active_chats', activeIds);
        }
      }

      navigatorKey.currentState?.push(
        MaterialPageRoute(
            builder: (context) =>
                ChatRoomScreen(roomId: roomId, roomName: roomName, serverUrl: roomServerUrl)),
      );
    }
  } catch (e) {
    debugPrint("Notification Tap Error: $e");
  }
}


void _handleCallAcceptFromNotification(String? payload) async {
  flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
  if (payload == null || payload.isEmpty) return;
  try {
    final data = jsonDecode(payload);
    final isVideo = data['isVideo'] == true;
    final callerName = data['callerName']?.toString() ?? 'Anrufer';
    final sdp = data['sdp']?.toString() ?? '';
    navigatorKey.currentState?.push(
      MaterialPageRoute(
        builder: (context) => CallScreen(
          isCaller: false,
          isVideo: isVideo,
          peerName: callerName,
          sdpOffer: sdp,
        ),
      ),
    );
  } catch (e) {
    debugPrint("Error handling call accept from notification: $e");
  }
}

void _handleCallRejectFromNotification(String? payload) async {
  flutterLocalNotificationsPlugin.cancel(CALL_NOTIFICATION_ID);
  WebRTCCallManager().rejectCall();
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  if (!kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  final prefs = await SharedPreferences.getInstance();
  await initAppLanguage(prefs);
  serverUrl = prefs.getString('server_url') ?? 'https://pb.adlos.de';
  pb = PocketBase(
    serverUrl,
    httpClientFactory: getHttpClientFactory(),
  );

  final isAndroid = !kIsWeb && Platform.isAndroid;
  String? initialRoutePayload;

  if (isAndroid) {
    try {
      var status = await Permission.notification.status;
      if (!status.isGranted) {
        await Permission.notification.request();
      }
      var batteryStatus = await Permission.ignoreBatteryOptimizations.status;
      if (!batteryStatus.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
      }
    } catch (e) {
      debugPrint("Rechte-Abfrage Fehler: $e");
    }

    try {
      const AndroidInitializationSettings initializationSettingsAndroid =
          AndroidInitializationSettings('@mipmap/launcher_icon');
      const InitializationSettings initializationSettings = InitializationSettings(
        android: initializationSettingsAndroid,
      );
      await flutterLocalNotificationsPlugin.initialize(
        initializationSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          final payload = response.payload;
          final actionId = response.actionId;
          if (actionId == 'action_call_accept') {
            _handleCallAcceptFromNotification(payload);
          } else if (actionId == 'action_call_reject') {
            _handleCallRejectFromNotification(payload);
          } else if (payload != null && payload.isNotEmpty) {
            _handleNotificationTap(payload);
          }
        },
      );

      final NotificationAppLaunchDetails? notificationAppLaunchDetails =
          await flutterLocalNotificationsPlugin.getNotificationAppLaunchDetails();
          
      if (notificationAppLaunchDetails?.didNotificationLaunchApp ?? false) {
        initialRoutePayload = notificationAppLaunchDetails?.notificationResponse?.payload;
      }

      final AndroidNotificationChannel chatChannel = AndroidNotificationChannel(
        'adlos_chat_notifications_v5',
        'Adlos Benachrichtigungen',
        description: 'Benachrichtigungen mit Ton & Vibration für neue Chat-Nachrichten und Termine',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 500, 250, 500]),
        audioAttributesUsage: AudioAttributesUsage.notification,
      );

      final AndroidNotificationChannel callChannel = AndroidNotificationChannel(
        'adlos_calls_channel_v2',
        'Adlos Anrufe',
        description: 'Eingehende Sprach- und Videoanrufe mit Klingelton & Vibration',
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 1000, 1000, 1000, 1000, 1000]),
        audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
      );

      const AndroidNotificationChannel foregroundChannel = AndroidNotificationChannel(
        'adlos_foreground_service',
        'Adlos Hintergrunddienst',
        description: 'Hintergrund-Synchronisation für neue Nachrichten',
        importance: Importance.low,
        playSound: false,
        enableVibration: false,
      );

      final AndroidFlutterLocalNotificationsPlugin? androidImplementation =
          flutterLocalNotificationsPlugin.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      
      if (androidImplementation != null) {
        try {
          await androidImplementation.deleteNotificationChannel('adlos_chat_notifications');
          await androidImplementation.deleteNotificationChannel('adlos_chat_notifications_v3');
        } catch (_) {}
        await androidImplementation.createNotificationChannel(chatChannel);
        await androidImplementation.createNotificationChannel(callChannel);
        await androidImplementation.createNotificationChannel(foregroundChannel);
        await androidImplementation.requestNotificationsPermission();
      }
    } catch (e) {
      debugPrint("Benachrichtigungen Fehler: $e");
    }
  }

  final isDesktop = !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);
  if (kIsWeb || isDesktop) {
    // Web & Desktop session policy: Closing/restarting application clears session and requires fresh QR pairing
    final savedServerUrl = prefs.getString('server_url');
    final savedAppLang = prefs.getString('app_language');
    await prefs.clear();
    if (savedServerUrl != null && savedServerUrl.isNotEmpty) {
      await prefs.setString('server_url', savedServerUrl);
    }
    if (savedAppLang != null && savedAppLang.isNotEmpty) {
      await prefs.setString('app_language', savedAppLang);
    }
    myUsername = "";
    myContactId = "";
    myUsernameHistory = [];
    try {
      await ChatDatabaseHelper.instance.clearAllData();
    } catch (e) {
      debugPrint("Fehler beim Bereinigen der Datenbank: $e");
    }
  } else {
    myUsername = prefs.getString('username') ?? "";
    myUsernameHistory = prefs.getStringList('username_history') ?? [];
    myContactId = prefs.getString('my_contact_id') ?? "";

    if (myUsername.isNotEmpty && myContactId.isEmpty) {
      final random = Random.secure();
      const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
      myContactId = List.generate(15, (index) => chars[random.nextInt(chars.length)]).join();
      await prefs.setString('my_contact_id', myContactId);
    }
  }

  if (isAndroid) {
    try {
      await initializeBackgroundService();
    } catch (e) {
      debugPrint("Service Start Fehler: $e");
    }

    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        debugPrint("DEBUG_FCM: Foreground message empfangen: ${message.data}");
      });
      syncFcmTopics();
    } catch (e) {
      debugPrint("Firebase Init Fehler: $e");
    }
  }

  ContactRepository.broadcastSyncFn = broadcastSyncData;
  ContactRepository.onContactsChangedFn = () async {
    if (!kIsWeb && Platform.isAndroid) {
      FlutterBackgroundService().invoke('reloadListeners');
      syncFcmTopics();
    }
  };

  runApp(FamilyChatApp(initialRoutePayload: initialRoutePayload));
}

Future<void> _showBotSetupModal(
  BuildContext context,
  BotScanResult scanResult, {
  Function(String url)? onComplete,
}) => showBotSetupModal(context, scanResult, onComplete: onComplete);

Future<void> _showHomeAssistantSetupModal(
  BuildContext context,
  BotScanResult scanResult, {
  Function(String url)? onComplete,
}) => showHomeAssistantSetupModal(context, scanResult, onComplete: onComplete);

Future<String?> _pickAvatarAsBase64({ImageSource source = ImageSource.gallery}) =>
    ContactRepository.pickAvatarAsBase64(source: source);

bool _isGenericHaPingResponse(String str) =>
    HomeAssistantService.isGenericHaPingResponse(str);

bool _isMediaOrCrypticString(String s) =>
    HomeAssistantService.isMediaOrCrypticString(s);

bool _matchesLocalRecipient(dynamic payload, String myId, String myName) =>
    HomeAssistantService.matchesLocalRecipient(payload, myId, myName);

String _extractTextFromHaJson(dynamic item) =>
    HomeAssistantService.extractTextFromHaJson(item);

String _extractMediaFromHaJson(dynamic item) =>
    HomeAssistantService.extractMediaFromHaJson(item);

Future<String> _downloadAndSaveMediaFile(
  String rawMedia, {
  String? roomId,
  String? recordId,
  String? roomKey,
}) =>
    HomeAssistantService.downloadAndSaveMediaFile(
      rawMedia,
      roomId: roomId,
      recordId: recordId,
      roomKey: roomKey,
    );


class FamilyChatApp extends StatefulWidget {
  final String? initialRoutePayload;
  const FamilyChatApp({super.key, this.initialRoutePayload});

  @override
  State<FamilyChatApp> createState() => _FamilyChatAppState();
}

class _FamilyChatAppState extends State<FamilyChatApp> with WidgetsBindingObserver {
  late final AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;
  bool _isAppLockEnabled = false;
  bool _isAppLocked = false;
  bool _isAuthenticating = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appLinks = AppLinks();
    _initDeepLinks();
    _initShareIntentListener();
    _initAppLock();
    appLockStateNotifier.addListener(_onAppLockPreferenceChanged);
    if (widget.initialRoutePayload != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (myUsername.isNotEmpty) {
          _handleNotificationTap(widget.initialRoutePayload!);
        }
      });
    }
  }

  void _initShareIntentListener() {
    if (kIsWeb || !Platform.isAndroid) return;
    ContactRepository.interlockingChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedMediaAvailable') {
        _checkAndConsumeSharedMedia();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkAndConsumeSharedMedia();
    });
  }

  bool _isCheckingSharedMedia = false;

  Future<void> _checkAndConsumeSharedMedia() async {
    if (kIsWeb || !Platform.isAndroid) return;
    if (_isAppLocked || myUsername.isEmpty || _isCheckingSharedMedia) return;
    _isCheckingSharedMedia = true;
    try {
      final dynamic rawResult = await ContactRepository.interlockingChannel.invokeMethod('consumeSharedMedia');
      if (rawResult is List && rawResult.isNotEmpty) {
        final List<File> sharedFiles = [];
        String? sharedText;
        bool hasVideo = false;

        for (final item in rawResult) {
          if (item is Map) {
            final pathStr = item['path']?.toString() ?? '';
            final mimeStr = (item['mimeType']?.toString() ?? '').toLowerCase();
            final textStr = item['text']?.toString();
            if (textStr != null && textStr.trim().isNotEmpty) {
              sharedText = textStr.trim();
            }
            if (pathStr.isNotEmpty) {
              final f = File(pathStr);
              if (await f.exists()) {
                sharedFiles.add(f);
                if (mimeStr.startsWith('video/') ||
                    pathStr.toLowerCase().endsWith('.mp4') ||
                    pathStr.toLowerCase().endsWith('.mov')) {
                  hasVideo = true;
                }
              }
            }
          }
        }

        if (sharedFiles.isNotEmpty || (sharedText != null && sharedText.isNotEmpty)) {
          _openIncomingShareModal(
            sharedFiles: sharedFiles,
            initialText: sharedText,
            isVideo: hasVideo,
          );
        }
      }
    } catch (e) {
      debugPrint("Share Intent Check Error: $e");
    } finally {
      _isCheckingSharedMedia = false;
    }
  }

  void _openIncomingShareModal({
    required List<File> sharedFiles,
    String? initialText,
    bool isVideo = false,
  }) {
    final navContext = navigatorKey.currentContext;
    if (navContext != null) {
      showSharePhotoModal(
        navContext,
        sharedFiles: sharedFiles.isNotEmpty ? sharedFiles : null,
        imageFile: sharedFiles.length == 1 ? sharedFiles.first : null,
        initialText: initialText,
        isVideo: isVideo,
      );
    } else {
      Future.delayed(const Duration(milliseconds: 500), () {
        final retryContext = navigatorKey.currentContext;
        if (retryContext != null) {
          showSharePhotoModal(
            retryContext,
            sharedFiles: sharedFiles.isNotEmpty ? sharedFiles : null,
            imageFile: sharedFiles.length == 1 ? sharedFiles.first : null,
            initialText: initialText,
            isVideo: isVideo,
          );
        }
      });
    }
  }

  void _onAppLockPreferenceChanged() {
    setState(() {
      _isAppLockEnabled = appLockStateNotifier.value;
      if (!_isAppLockEnabled) {
        _isAppLocked = false;
      }
    });
  }

  void _initAppLock() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool('app_lock_biometric_enabled') ?? false;
    appLockStateNotifier.value = enabled;
    if (enabled && myUsername.isNotEmpty) {
      setState(() {
        _isAppLockEnabled = true;
        _isAppLocked = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _authenticateBiometric();
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _checkAndConsumeSharedMedia();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      if (!kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
        SharedPreferences.getInstance().then((p) async {
          final sUrl = p.getString('server_url');
          final sLang = p.getString('app_language');
          await p.clear();
          if (sUrl != null && sUrl.isNotEmpty) {
            await p.setString('server_url', sUrl);
          }
          if (sLang != null && sLang.isNotEmpty) {
            await p.setString('app_language', sLang);
          }
        });
        try {
          ChatDatabaseHelper.instance.clearAllData();
        } catch (_) {}
      }
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (_isAppLockEnabled && myUsername.isNotEmpty) {
        setState(() {
          _isAppLocked = true;
        });
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_isAppLockEnabled && _isAppLocked && myUsername.isNotEmpty && !_isAuthenticating) {
        _authenticateBiometric();
      } else {
        _checkAndConsumeSharedMedia();
      }
    }
  }

  Future<void> _authenticateBiometric() async {
    if (_isAuthenticating || !_isAppLocked) return;
    _isAuthenticating = true;
    try {
      final success = await BiometricLockHelper.authenticate();
      if (success && mounted) {
        setState(() {
          _isAppLocked = false;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _checkAndConsumeSharedMedia();
        });
      }
    } finally {
      _isAuthenticating = false;
    }
  }

  void _initDeepLinks() async {
    try {
      final initialUri = await _appLinks.getInitialLink();
      if (initialUri != null) {
        _processIncomingDeepLink(initialUri);
      }
    } catch (e) {
      debugPrint("Initial DeepLink Error: $e");
    }

    _linkSubscription = _appLinks.uriLinkStream.listen(
      (Uri uri) {
        _processIncomingDeepLink(uri);
      },
      onError: (err) {
        debugPrint("DeepLink Stream Error: $err");
      },
    );
  }

  void _processIncomingDeepLink(Uri uri) {
    debugPrint("DeepLink empfangen: $uri");
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();

    if (scheme == 'adlos' && (host == 'add_task' || path.contains('add_task'))) {
      try {
        HapticFeedback.heavyImpact();
      } catch (_) {}
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showIncomingTaskDialog(uri);
      });
    }
  }

  bool _isTaskDialogShowing = false;

  void _showIncomingTaskDialog(Uri uri) {
    if (_isTaskDialogShowing) return;
    final navContext = navigatorKey.currentContext;
    if (navContext != null) {
      _isTaskDialogShowing = true;
      showDialog(
        context: navContext,
        barrierDismissible: false,
        builder: (ctx) => IncomingTaskDialog(data: IncomingTaskData.fromUri(uri)),
      ).whenComplete(() {
        _isTaskDialogShowing = false;
      });
    } else {
      Future.delayed(const Duration(milliseconds: 500), () {
        if (_isTaskDialogShowing) return;
        final retryContext = navigatorKey.currentContext;
        if (retryContext != null) {
          _isTaskDialogShowing = true;
          showDialog(
            context: retryContext,
            barrierDismissible: false,
            builder: (ctx) => IncomingTaskDialog(data: IncomingTaskData.fromUri(uri)),
          ).whenComplete(() {
            _isTaskDialogShowing = false;
          });
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    appLockStateNotifier.removeListener(_onAppLockPreferenceChanged);
    _linkSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: appLanguageNotifier,
      builder: (context, currentLang, _) {
        return MaterialApp(
          navigatorKey: navigatorKey,
          title: 'Adlos',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF00B4D8),
              brightness: Brightness.dark,
              primary: const Color(0xFF00B4D8),
              onPrimary: Colors.white,
              secondary: const Color(0xFF10B981),
              onSecondary: Colors.white,
              tertiary: const Color(0xFF38BDF8),
              surface: const Color(0xFF12202C),
              surfaceContainer: const Color(0xFF162736),
              surfaceContainerHigh: const Color(0xFF1A2F40),
              onSurface: const Color(0xFFF1F5F9),
            ),
            scaffoldBackgroundColor: const Color(0xFF0B131B),
            cardColor: const Color(0xFF162736),
            dialogBackgroundColor: const Color(0xFF12202C),
            dividerColor: const Color(0xFF00B4D8).withValues(alpha: 0.12),
            appBarTheme: const AppBarTheme(
              backgroundColor: Colors.transparent,
              elevation: 0,
              foregroundColor: Color(0xFFF1F5F9),
            ),
            bottomNavigationBarTheme: const BottomNavigationBarThemeData(
              backgroundColor: Color(0xFF0A1219),
              selectedItemColor: Color(0xFF00E5FF),
              unselectedItemColor: Color(0xFF64748B),
              type: BottomNavigationBarType.fixed,
            ),
            elevatedButtonTheme: ElevatedButtonThemeData(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00B4D8),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF00B4D8),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF00E5FF),
                side: const BorderSide(color: Color(0xFF00B4D8)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: const Color(0xFF0F1B24),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: const Color(0xFF00B4D8).withValues(alpha: 0.2)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFF00E5FF), width: 1.5),
              ),
            ),
            textSelectionTheme: TextSelectionThemeData(
              cursorColor: const Color(0xFF00E5FF),
              selectionColor: const Color(0xFF00B4D8).withValues(alpha: 0.35),
              selectionHandleColor: const Color(0xFF00E5FF),
            ),
            progressIndicatorTheme: const ProgressIndicatorThemeData(
              color: Color(0xFF00E5FF),
            ),
          ),
          builder: (context, child) {
            if (_isAppLockEnabled && _isAppLocked && myUsername.isNotEmpty) {
              return AppLockScreen(
                onUnlock: _authenticateBiometric,
              );
            }
            return child ?? const SizedBox();
          },
          onUnknownRoute: (settings) {
            return MaterialPageRoute(
              builder: (context) => myUsername.isEmpty ? const UsernameScreen() : const AdaptiveMainScreen(),
            );
          },
          home: myUsername.isEmpty ? const UsernameScreen() : const AdaptiveMainScreen(),
        );
      },
    );
  }
}


void _showSharePhotoModal(BuildContext context, {String? imageUrl, File? imageFile, Uint8List? imageBytes, String? roomKey}) =>
    showSharePhotoModal(context, imageUrl: imageUrl, imageFile: imageFile, imageBytes: imageBytes, roomKey: roomKey);

