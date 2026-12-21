import 'package:package_info_plus/package_info_plus.dart';

import '../../../../core/logs/app_logger.dart';

enum SimklCatalogType { movies, tv, anime }

extension SimklCatalogTypeApi on SimklCatalogType {
  String get searchPath => this == SimklCatalogType.movies ? 'movie' : name;

  String get detailPath => this == SimklCatalogType.movies ? 'movies' : name;
}

class SimklConstants {
  SimklConstants._();

  static const String legacyClientId = 'ac97718a469c33eab948b63f92226106157e58fdcdd70c1b5857f1779b1d3a6a';

  static const String v2ClientId = 'ec68bc6a9d04b3c50af8cc495f9c9bf478c2371b979aed7e3385bdb771b9b18d';

  static const String apiBase = 'https://api.simkl.com';
  static const String dataBase = 'https://data.simkl.in';
  static const String appName = 'vysetv';

  static const String fallbackAppVersion = 'unknown';

  static const String deviceAuthorizationUrl = '$apiBase/oauth2/device';
  static const String tokenUrl = '$apiBase/oauth2/token';
  static const String revokeUrl = '$apiBase/oauth2/revoke';

  static const String deviceCodeGrantType = 'urn:ietf:params:oauth:grant-type:device_code';

  static const String scope = 'media:read media:write';
  static const String writeScope = 'media:write';

  static const Duration writeSpacing = Duration(seconds: 1);

  static const String _v2AccessTokenPrefix = 'simkl_at_';

  static bool isV2AccessToken(String token) => token.startsWith(_v2AccessTokenPrefix);

  static String clientIdFor(String? accessToken) =>
      accessToken == null || isV2AccessToken(accessToken) ? v2ClientId : legacyClientId;

  static String? _appVersion;
  static Future<String>? _appVersionLoad;

  static Future<String> appVersion() {
    final known = _appVersion;
    if (known != null) return Future.value(known);
    return _appVersionLoad ??= _loadAppVersion().then((version) => _appVersion = version);
  }

  static Future<String> _loadAppVersion() async {
    try {
      final version = (await PackageInfo.fromPlatform()).version.trim();
      if (version.isNotEmpty) return version;
    } catch (e) {
      appLogger.d('Simkl: app version unavailable, sending "$fallbackAppVersion"', error: e);
    }
    return fallbackAppVersion;
  }

  static String userAgent(String appVersion) => '$appName/$appVersion';

  static Map<String, String> queryParameters({
    required String clientId,
    required String appVersion,
    Map<String, String>? query,
  }) => {...?query, 'client_id': clientId, 'app-name': appName, 'app-version': appVersion};

  static Map<String, String> headers({required String clientId, required String appVersion, String? accessToken}) => {
    'Accept': 'application/json',
    'User-Agent': userAgent(appVersion),
    'simkl-api-key': clientId,
    if (accessToken != null) 'Authorization': 'Bearer $accessToken',
  };

  static Map<String, String> oauthHeaders({required String appVersion}) => {
    'Accept': 'application/json',
    'User-Agent': userAgent(appVersion),
  };
}
