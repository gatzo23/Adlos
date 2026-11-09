import 'package:flutter/material.dart';
import '../../../core/l10n/app_localizations.dart';
import '../../widgets/adlos_logo.dart';
import '../chat/chat_room_screen.dart';
import 'home_screen.dart';

class SelectedChatRoom {
  final String roomId;
  final String roomName;
  final String serverUrl;
  final bool isGroup;
  final bool isSelf;

  const SelectedChatRoom({
    required this.roomId,
    required this.roomName,
    required this.serverUrl,
    this.isGroup = false,
    this.isSelf = false,
  });
}

typedef SidebarWidgetBuilder = Widget Function(
  BuildContext context,
  void Function(String roomId, String roomName, String chatServerUrl, {bool isGroup, bool isSelf}) onSelectRoom,
  String? selectedRoomId,
);

typedef DetailWidgetBuilder = Widget Function(
  BuildContext context,
  SelectedChatRoom room,
);

/// Adaptive Hauptansicht für Adlos:
/// - Auf Mobilgeräten (Breite < 768): Klassisches Single-Column Navigationsmodell (HomeScreen -> ChatRoomScreen via Push)
/// - Auf Web und Desktop (Breite >= 768): Modernes 2-Spalten Split-View / Master-Detail Layout
///   (Chatliste links, aktive Konversation rechts)
class AdaptiveMainScreen extends StatefulWidget {
  final SidebarWidgetBuilder? sidebarBuilder;
  final DetailWidgetBuilder? detailBuilder;

  const AdaptiveMainScreen({
    super.key,
    this.sidebarBuilder,
    this.detailBuilder,
  });

  static const double largeScreenMinWidth = 768.0;

  @override
  State<AdaptiveMainScreen> createState() => _AdaptiveMainScreenState();
}

class _AdaptiveMainScreenState extends State<AdaptiveMainScreen> {
  SelectedChatRoom? _selectedRoom;

  void _onSelectRoom(
    String roomId,
    String roomName,
    String chatServerUrl, {
    bool isGroup = false,
    bool isSelf = false,
  }) {
    setState(() {
      _selectedRoom = SelectedChatRoom(
        roomId: roomId,
        roomName: roomName,
        serverUrl: chatServerUrl,
        isGroup: isGroup,
        isSelf: isSelf,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isLargeScreen = constraints.maxWidth >= AdaptiveMainScreen.largeScreenMinWidth;

        if (!isLargeScreen) {
          // Mobilansicht (Smartphone / schmale Ansicht)
          if (widget.sidebarBuilder != null) {
            return widget.sidebarBuilder!(context, _onSelectRoom, _selectedRoom?.roomId);
          }
          return const HomeScreen();
        }

        // Desktop- / Web-Ansicht (Breitbild Split-View)
        // Dynamische Sidebar-Breite: 360px bis maximal 420px oder 35% der Fensterbreite
        final sidebarWidth = (constraints.maxWidth * 0.35).clamp(360.0, 420.0);

        return Scaffold(
          backgroundColor: const Color(0xFF0B131B),
          body: Row(
            children: [
              // Linke Spalte (Master): Chat- & Kontaktliste
              SizedBox(
                width: sidebarWidth,
                child: widget.sidebarBuilder != null
                    ? widget.sidebarBuilder!(context, _onSelectRoom, _selectedRoom?.roomId)
                    : HomeScreen(
                        onSelectRoom: _onSelectRoom,
                        selectedRoomId: _selectedRoom?.roomId,
                      ),
              ),

              // Vertikaler Trenner
              const VerticalDivider(
                width: 1,
                thickness: 1,
                color: Color(0xFF1E293B),
              ),

              // Rechte Spalte (Detail): Konversationsansicht
              Expanded(
                child: _selectedRoom != null
                    ? (widget.detailBuilder != null
                        ? widget.detailBuilder!(context, _selectedRoom!)
                        : ChatRoomScreen(
                            key: ValueKey(_selectedRoom!.roomId),
                            roomId: _selectedRoom!.roomId,
                            roomName: _selectedRoom!.roomName,
                            serverUrl: _selectedRoom!.serverUrl,
                            isGroup: _selectedRoom!.isGroup,
                            isSelf: _selectedRoom!.isSelf,
                            showBackButton: false,
                          ))
                    : _buildPlaceholderView(),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPlaceholderView() {
    return Container(
      color: const Color(0xFF0D1822),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: const Color(0xFF162736),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF00B4D8).withValues(alpha: 0.3),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF00B4D8).withValues(alpha: 0.15),
                      blurRadius: 30,
                      spreadRadius: 5,
                    ),
                  ],
                ),
                child: const AdlosLogo(fontSize: 48),
              ),
              const SizedBox(height: 24),
              const Text(
                'Adlos Desktop & Web',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                tr(
                  'Wähle eine Konversation aus der linken Leiste aus,\num Nachrichten zu lesen und zu senden.',
                  'Select a conversation from the left sidebar\nto read and send messages.',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  color: Colors.white60,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 28),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  _buildFeatureBadge(
                    icon: Icons.lock_outline,
                    label: tr('Ende-zu-Ende verschlüsselt', 'End-to-end encrypted'),
                    color: const Color(0xFF10B981),
                  ),
                  _buildFeatureBadge(
                    icon: Icons.shield_outlined,
                    label: tr('Kein Cloud-Zwang', 'No cloud lock-in'),
                    color: const Color(0xFF00E5FF),
                  ),
                  _buildFeatureBadge(
                    icon: Icons.sync_outlined,
                    label: tr('Echtzeit-Synchronisation', 'Real-time synchronization'),
                    color: const Color(0xFF38BDF8),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeatureBadge({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF12202C),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: color.withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: Colors.white.withValues(alpha: 0.85),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
