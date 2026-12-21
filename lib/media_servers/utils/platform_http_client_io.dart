import 'dart:io' show HttpClient, Platform;

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../core/logs/app_logger.dart';
import 'happy_eyeballs.dart';
import 'managed_http_client.dart';
import 'media_server_timeouts.dart';

final Set<String> _loggedPlatformClients = <String>{};

void _logPlatformClient(String platform, String client) {
  if (!_loggedPlatformClients.add(client)) return;
  appLogger.i('Platform HTTP client', error: {'platform': platform, 'client': client});
}

ManagedHttpClient _createIoClient(String debugLabel, Duration connectTimeout) {
  final httpClient = HttpClient()
    ..connectionTimeout = connectTimeout
    ..maxConnectionsPerHost = 12
    ..idleTimeout = const Duration(seconds: 15)
    ..connectionFactory = happyEyeballsConnectionFactory;
  return ManagedHttpClient(IOClient(httpClient), debugLabel: debugLabel, forceCloseOnDrainTimeout: true);
}

http.Client createPlatformClient({Duration connectTimeout = MediaServerTimeouts.connect}) {
  _logPlatformClient(Platform.operatingSystem, 'IOClient');
  return _createIoClient('IOClient', connectTimeout);
}
