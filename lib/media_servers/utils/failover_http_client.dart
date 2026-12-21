import '../../core/logs/app_logger.dart';
import 'media_server_http_client.dart';
import '../media/media_server_exceptions.dart';

class FailoverHttpClient extends MediaServerHttpClient {
  FailoverHttpClient({
    super.client,
    required super.baseUrl,
    required super.defaultHeaders,
    super.connectTimeout,
    super.responseTimeout,
    super.receiveTimeout,
    required this.logLabel,
    required List<String> prioritizedEndpoints,
    required this.onEndpointSwitch,
    this.onAllEndpointsExhausted,
    this.validateCandidate,
  }) : _endpointManager = prioritizedEndpoints.isNotEmpty ? EndpointFailoverManager(prioritizedEndpoints) : null;

  final String logLabel;
  final EndpointFailoverManager? _endpointManager;

  final Future<void> Function(String newBaseUrl, {required bool persist}) onEndpointSwitch;

  final Future<bool> Function(String candidateBaseUrl, AbortController? abort)? validateCandidate;

  final void Function()? onAllEndpointsExhausted;

  bool _failoverSwitching = false;

  List<String> get endpoints => _endpointManager?.endpoints ?? const [];

  void resetEndpoints(List<String> prioritizedEndpoints, {String? currentBaseUrl}) {
    _endpointManager?.reset(prioritizedEndpoints, currentBaseUrl: currentBaseUrl);
  }

  @override
  Future<MediaServerResponse> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    Duration? timeout,
    AbortController? abort,
    bool allowEndpointFailover = true,
    bool retryTimeoutInPlace = false,
  }) => _sendWithFailover(
    verb: 'GET',
    allowEndpointFailover: allowEndpointFailover,
    retryTimeoutInPlace: retryTimeoutInPlace,
    abort: abort,
    send: () => super.get(path, queryParameters: queryParameters, headers: headers, timeout: timeout, abort: abort),
  );

  @override
  Future<MediaServerResponse> post(
    String path, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    Object? body,
    Duration? timeout,
    AbortController? abort,
    bool allowEndpointFailover = false,
  }) => _sendWithFailover(
    verb: 'POST',
    allowEndpointFailover: allowEndpointFailover,
    abort: abort,
    send: () => super.post(
      path,
      queryParameters: queryParameters,
      headers: headers,
      body: body,
      timeout: timeout,
      abort: abort,
    ),
  );

  Future<MediaServerResponse> _sendWithFailover({
    required String verb,
    required bool allowEndpointFailover,
    required Future<MediaServerResponse> Function() send,
    bool retryTimeoutInPlace = false,
    AbortController? abort,
  }) async {
    final generation = _endpointManager?.generation;
    final MediaServerResponse response;
    try {
      response = await send();
    } on MediaServerHttpException catch (e) {
      if (!allowEndpointFailover || !_shouldAttemptFailover(exception: e) || !_canFailover(generation)) {
        rethrow;
      }
      final retried = await _failoverOnce(
        verb: verb,
        send: send,
        abort: abort,
        failure: e.type,
        retryTimeoutInPlace: retryTimeoutInPlace,
      );
      if (retried == null) rethrow;
      return retried;
    }
    if (!allowEndpointFailover ||
        !_shouldAttemptFailover(statusCode: response.statusCode) ||
        !_canFailover(generation)) {
      return response;
    }
    return await _failoverOnce(verb: verb, send: send, abort: abort) ?? response;
  }

  bool _canFailover(int? requestGeneration) {
    final manager = _endpointManager;
    return manager != null && !_failoverSwitching && requestGeneration == manager.generation;
  }

  bool _shouldAttemptFailover({MediaServerHttpException? exception, int? statusCode}) {
    if (exception != null) {
      if (exception.isTransient) return true;
      statusCode = exception.statusCode;
    }
    return statusCode != null && statusCode >= 500 && statusCode <= 599;
  }

  Future<MediaServerResponse?> _failoverOnce({
    required String verb,
    required Future<MediaServerResponse> Function() send,
    AbortController? abort,
    MediaServerHttpErrorType? failure,
    bool retryTimeoutInPlace = false,
  }) async {
    final manager = _endpointManager!;
    final generation = manager.generation;
    _failoverSwitching = true;
    try {
      if (failure == MediaServerHttpErrorType.connectionError) {
        final revived = await _retryOnCurrentEndpoint(manager, verb: verb, send: send, abort: abort);
        if (revived != null) return revived;
        if (manager.generation != generation) return null;
      } else if (failure == MediaServerHttpErrorType.connectionTimeout ||
          failure == MediaServerHttpErrorType.receiveTimeout) {
        if (await _currentEndpointAnswers(manager, abort)) {
          if (retryTimeoutInPlace) {
            return await _resendInPlace(
              manager,
              generation: generation,
              verb: verb,
              failure: 'timeout',
              send: send,
              abort: abort,
            );
          }
          appLogger.i('$logLabel endpoint still answers after $verb timeout, keeping it');
          return null;
        }
        if (manager.generation != generation) return null;
      }
      return await _cascade(manager, verb: verb, send: send, abort: abort);
    } finally {
      _failoverSwitching = false;
    }
  }

  Future<bool> _currentEndpointAnswers(EndpointFailoverManager manager, AbortController? abort) async {
    final validator = validateCandidate;
    if (validator == null) return false;
    try {
      return await validator(manager.current, abort);
    } catch (error) {
      if (error is MediaServerHttpException && error.isCancellation) rethrow;
      return false;
    }
  }

  Future<MediaServerResponse?> _retryOnCurrentEndpoint(
    EndpointFailoverManager manager, {
    required String verb,
    required Future<MediaServerResponse> Function() send,
    AbortController? abort,
  }) async {
    final generation = manager.generation;
    if (!await _currentEndpointAnswers(manager, abort)) return null;
    return _resendInPlace(
      manager,
      generation: generation,
      verb: verb,
      failure: 'connection error',
      send: send,
      abort: abort,
    );
  }

  Future<MediaServerResponse?> _resendInPlace(
    EndpointFailoverManager manager, {
    required int generation,
    required String verb,
    required String failure,
    required Future<MediaServerResponse> Function() send,
    AbortController? abort,
  }) async {
    abort?.throwIfAborted();
    if (manager.generation != generation) return null;

    appLogger.i('$logLabel endpoint still answers after $verb $failure, retrying in place');
    try {
      final response = await send();
      return _shouldAttemptFailover(statusCode: response.statusCode) ? null : response;
    } on MediaServerHttpException catch (e) {
      if (e.isCancellation || !_shouldAttemptFailover(exception: e)) rethrow;
      return null;
    }
  }

  Future<MediaServerResponse?> _cascade(
    EndpointFailoverManager manager, {
    required String verb,
    required Future<MediaServerResponse> Function() send,
    AbortController? abort,
  }) async {
    if (!manager.hasFallback) {
      await _resetToPreferred(manager);
      onAllEndpointsExhausted?.call();
      return null;
    }

    final endpoints = manager.endpoints;
    final currentIndex = endpoints.indexOf(manager.current);
    if (currentIndex < 0 || currentIndex >= endpoints.length - 1) return null;
    final candidateGeneration = manager.generation;

    try {
      final validator = validateCandidate;
      String? selectedBaseUrl;
      for (var candidateIndex = currentIndex + 1; candidateIndex < endpoints.length; candidateIndex++) {
        final candidateBaseUrl = endpoints[candidateIndex];
        var accepted = validator == null;
        if (validator != null) {
          try {
            accepted = await validator(candidateBaseUrl, abort);
          } catch (error) {
            if (error is MediaServerHttpException && error.isCancellation) rethrow;
            accepted = false;
          }
        }
        if (accepted) {
          selectedBaseUrl = candidateBaseUrl;
          break;
        }
      }
      if (selectedBaseUrl == null) {
        onAllEndpointsExhausted?.call();
        return null;
      }
      abort?.throwIfAborted();

      if (manager.generation != candidateGeneration || manager.current != endpoints[currentIndex]) {
        return null;
      }
      String? movedBaseUrl;
      do {
        movedBaseUrl = manager.moveToNext();
      } while (movedBaseUrl != null && movedBaseUrl != selectedBaseUrl);
      if (movedBaseUrl != selectedBaseUrl) return null;
      appLogger.i('Switching $logLabel endpoint after $verb failure');
      await onEndpointSwitch(selectedBaseUrl, persist: false);
      final response = await send();
      if (response.statusCode < 400) {
        appLogger.i('$logLabel endpoint failover retry succeeded');
        await onEndpointSwitch(selectedBaseUrl, persist: true);
        return response;
      }
      await _resetToPreferred(manager);
      onAllEndpointsExhausted?.call();
      return response;
    } catch (error) {
      await _resetToPreferred(manager);
      if (error is! MediaServerHttpException || !error.isCancellation) {
        onAllEndpointsExhausted?.call();
      }
      rethrow;
    }
  }

  Future<void> _resetToPreferred(EndpointFailoverManager manager) async {
    final resetBaseUrl = manager.resetToFirst();
    if (resetBaseUrl != null) {
      await onEndpointSwitch(resetBaseUrl, persist: false);
    }
  }
}

class EndpointFailoverManager {
  EndpointFailoverManager(List<String> urls) {
    _setEndpoints(urls);
  }

  late List<String> _endpoints;
  int _currentIndex = 0;

  int _generation = 0;
  int get generation => _generation;

  List<String> get endpoints => List.unmodifiable(_endpoints);

  String get current => _endpoints[_currentIndex];

  bool get hasFallback => _currentIndex < _endpoints.length - 1;

  String? moveToNext() {
    if (!hasFallback) return null;
    _currentIndex++;
    _generation++;
    return _endpoints[_currentIndex];
  }

  String? resetToFirst() {
    if (_currentIndex != 0) {
      _currentIndex = 0;
      _generation++;
      appLogger.d('Failover endpoint list reset to first candidate');
      return _endpoints[_currentIndex];
    }
    return null;
  }

  void reset(List<String> urls, {String? currentBaseUrl}) {
    _setEndpoints(urls);
    if (currentBaseUrl != null) {
      final index = _endpoints.indexOf(currentBaseUrl);
      _currentIndex = index >= 0 ? index : 0;
    } else {
      _currentIndex = 0;
    }
    _generation++;
  }

  void _setEndpoints(List<String> urls) {
    final sanitized = <String>[];
    final seen = <String>{};
    for (final url in urls) {
      if (url.isEmpty || seen.contains(url)) continue;
      seen.add(url);
      sanitized.add(url);
    }
    if (sanitized.isEmpty) {
      throw ArgumentError('At least one endpoint is required');
    }
    _endpoints = sanitized;
    _currentIndex = _currentIndex.clamp(0, _endpoints.length - 1);
  }
}
