import 'dart:io';
import 'package:http/io_client.dart';

dynamic createHttpClientFactory() {
  return () {
    final innerClient = HttpClient()
      ..badCertificateCallback = (X509Certificate cert, String host, int port) => true;
    return IOClient(innerClient);
  };
}
