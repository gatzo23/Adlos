import 'http_factory_stub.dart'
    if (dart.library.io) 'http_factory_io.dart';

dynamic getHttpClientFactory() => createHttpClientFactory();
