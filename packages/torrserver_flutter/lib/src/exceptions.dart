abstract class TorrServerException implements Exception {
  final String message;
  final dynamic cause;

  const TorrServerException(this.message, [this.cause]);

  @override
  String toString() {
    if (cause != null) {
      return '$runtimeType: $message (Cause: $cause)';
    }
    return '$runtimeType: $message';
  }
}

class TorrServerStartException extends TorrServerException {
  const TorrServerStartException(super.message, [super.cause]);
}

class TorrServerStopException extends TorrServerException {
  const TorrServerStopException(super.message, [super.cause]);
}

class TorrServerPortException extends TorrServerException {
  final int? port;
  const TorrServerPortException(super.message, [this.port, super.cause]);
}

class TorrServerBinaryNotFoundException extends TorrServerException {
  final String? path;
  const TorrServerBinaryNotFoundException(super.message,
      [this.path, super.cause]);
}

class TorrServerProcessException extends TorrServerException {
  final int? exitCode;
  const TorrServerProcessException(super.message, [this.exitCode, super.cause]);
}

class TorrServerFfiException extends TorrServerException {
  const TorrServerFfiException(super.message, [super.cause]);
}

class TorrServerHttpException extends TorrServerException {
  final int statusCode;
  final String? responseBody;

  const TorrServerHttpException(super.message, this.statusCode,
      [this.responseBody]);

  @override
  String toString() =>
      'TorrServerHttpException: $message (Status: $statusCode, Response: $responseBody)';
}

class TorrServerInvalidTorrentException extends TorrServerException {
  const TorrServerInvalidTorrentException(super.message, [super.cause]);
}
