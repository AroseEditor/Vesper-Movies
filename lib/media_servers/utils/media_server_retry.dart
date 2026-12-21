import '../media/media_server_exceptions.dart';
import '../../core/logs/app_logger.dart';
import 'media_server_http_client.dart';

typedef MediaServerRetryCall<T> = Future<T> Function(Duration timeout, AbortController abort);

Future<T> retryTransientMediaServerCall<T>({
  required String operation,
  required Duration deadline,
  required MediaServerRetryCall<T> call,
  int maxConnectionRetries = 2,
}) {
  if (deadline <= Duration.zero) {
    throw ArgumentError.value(deadline, 'deadline', 'must be positive');
  }

  AbortController? inFlight;

  Future<T> attempts() async {
    for (var attempt = 0; ; attempt++) {
      final abort = AbortController();
      inFlight = abort;
      try {
        return await call(deadline, abort);
      } on MediaServerHttpException catch (e, st) {
        abort.abort();
        if (e.type != MediaServerHttpErrorType.connectionError || attempt >= maxConnectionRetries) {
          Error.throwWithStackTrace(e, st);
        }
        appLogger.w(
          'Retrying $operation after a connection error',
          error: {'attempt': attempt + 1, 'maxAttempts': maxConnectionRetries + 1, 'type': e.type.name},
        );
      } catch (e, st) {
        abort.abort();
        Error.throwWithStackTrace(e, st);
      }
    }
  }

  return attempts().timeout(
    deadline,
    onTimeout: () {
      inFlight?.abort();
      throw MediaServerHttpException(
        type: MediaServerHttpErrorType.connectionTimeout,
        message: '$operation exceeded its ${deadline.inSeconds}s budget',
      );
    },
  );
}
