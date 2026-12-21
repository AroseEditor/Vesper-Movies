import 'dart:async';

import '../../core/logs/app_logger.dart';

extension NamedTimeoutExtension<T> on Future<T> {
  Future<T> namedTimeout(Duration timeLimit, {required String operation}) {
    return timeout(
      timeLimit,
      onTimeout: () {
        throw TimeoutException('$operation timed out', timeLimit);
      },
    );
  }

  Future<T> timeoutReleasingLate(
    Duration timeLimit, {
    required String operation,
    required FutureOr<void> Function(T value) releaseLate,
  }) {
    return timeout(
      timeLimit,
      onTimeout: () {
        unawaited(
          then<void>(releaseLate).catchError((Object error, StackTrace stackTrace) {
            appLogger.d('$operation finished after its caller stopped waiting', error: error, stackTrace: stackTrace);
          }),
        );
        throw TimeoutException('$operation timed out', timeLimit);
      },
    );
  }
}
