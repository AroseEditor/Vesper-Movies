import 'package:http/http.dart' as http;

http.Client createPlatformClient({Duration connectTimeout = Duration.zero}) =>
    throw UnsupportedError('No platform HTTP client available');
