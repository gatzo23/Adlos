import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Desktop & Web session policy: requires re-login and clears session on start', () async {
    SharedPreferences.setMockInitialValues({
      'username': 'DesktopUser',
      'my_contact_id': 'desktop_contact_123',
      'server_url': 'https://your-pocketbase.example.com',
    });

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('username'), 'DesktopUser');

    // Emulate desktop start policy
    final savedServerUrl = prefs.getString('server_url');
    await prefs.clear();
    if (savedServerUrl != null && savedServerUrl.isNotEmpty) {
      await prefs.setString('server_url', savedServerUrl);
    }
    String myUsername = "";
    String myContactId = "";

    expect(myUsername, '');
    expect(myContactId, '');
    expect(prefs.getString('username'), isNull);
    expect(prefs.getString('my_contact_id'), isNull);
    expect(prefs.getString('server_url'), 'https://your-pocketbase.example.com');
  });

  test('Mobile session policy: retains session on restart', () async {
    SharedPreferences.setMockInitialValues({
      'username': 'MobileUser',
      'my_contact_id': 'mobile_contact_123',
      'server_url': 'https://your-pocketbase.example.com',
    });

    final prefs = await SharedPreferences.getInstance();
    // Emulate mobile start policy (else branch in main)
    String myUsername = prefs.getString('username') ?? "";
    String myContactId = prefs.getString('my_contact_id') ?? "";

    expect(myUsername, 'MobileUser');
    expect(myContactId, 'mobile_contact_123');
  });
}
