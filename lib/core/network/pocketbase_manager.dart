import 'package:pocketbase/pocketbase.dart';
import '../config/relay_config.dart';
import 'http_factory/http_factory.dart';

class PocketBaseManager {
  static final PocketBaseManager instance = PocketBaseManager();

  String _baseServerUrl = DefaultRelayConfig.defaultRelayUrl;
  final Map<String, PocketBase> _clients = {};
  PocketBase? _defaultClient;

  PocketBaseManager({String? initialServerUrl}) {
    if (initialServerUrl != null && initialServerUrl.trim().isNotEmpty) {
      _baseServerUrl = initialServerUrl.trim();
    }
    _defaultClient = _createClient(_baseServerUrl);
  }

  String get baseServerUrl => _baseServerUrl;

  PocketBase get defaultClient => _defaultClient ??= _createClient(_baseServerUrl);

  PocketBase _createClient(String url) {
    return PocketBase(
      url,
      httpClientFactory: getHttpClientFactory(),
    );
  }

  void updateBaseServerUrl(String newUrl) {
    final clean = newUrl.trim();
    if (clean.isNotEmpty && clean != _baseServerUrl) {
      _baseServerUrl = clean;
      _defaultClient = _createClient(clean);
      _clients[clean] = _defaultClient!;
    }
  }

  PocketBase getClientForUrl([String? url]) {
    if (url == null || url.trim().isEmpty || url.trim() == _baseServerUrl) {
      return defaultClient;
    }
    final clean = url.trim();
    return _clients.putIfAbsent(clean, () => _createClient(clean));
  }

  void clearCache() {
    _clients.clear();
    _defaultClient = null;
  }

  // Statische Delegations-Methoden für Abwärtskompatibilität
  static PocketBase getClient(String url) => instance.getClientForUrl(url);
}

// Global accessor shortcuts for backwards compatibility
String get serverUrl => PocketBaseManager.instance.baseServerUrl;
set serverUrl(String val) => PocketBaseManager.instance.updateBaseServerUrl(val);

PocketBase get pb => PocketBaseManager.instance.defaultClient;
set pb(PocketBase val) {
  PocketBaseManager.instance.updateBaseServerUrl(val.baseURL);
}
