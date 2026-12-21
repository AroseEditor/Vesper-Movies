import 'dart:async';
import 'dart:io';

import 'package:http/http.dart';

sealed class MediaServerException implements Exception {
  final String message;
  final String? display;
  const MediaServerException(this.message, {this.display});

  @override
  String toString() => '$runtimeType: $message';
}

class MediaServerUrlException extends MediaServerException {
  const MediaServerUrlException(super.message, {super.display});
}

class MediaServerAuthException extends MediaServerException {
  final int? statusCode;
  const MediaServerAuthException(super.message, {this.statusCode, super.display});
}

class MediaServerPinExpiredException extends MediaServerAuthException {
  const MediaServerPinExpiredException({super.display}) : super('PIN expired before sign-in');
}

enum MediaServerHttpErrorType { connectionTimeout, receiveTimeout, connectionError, cancelled, unknown }

class MediaServerHttpException extends MediaServerException {
  final MediaServerHttpErrorType type;
  final int? statusCode;
  final dynamic responseData;
  final Uri? requestUri;

  MediaServerHttpException({
    required this.type,
    String? message,
    super.display,
    this.statusCode,
    this.responseData,
    this.requestUri,
  }) : super(message ?? '');

  factory MediaServerHttpException.from(Object error, {Uri? uri}) {
    return switch (error) {
      MediaServerHttpException() => error,
      RequestAbortedException(:final message, uri: final errorUri) => MediaServerHttpException(
        type: MediaServerHttpErrorType.cancelled,
        message: message,
        requestUri: errorUri ?? uri,
      ),
      TimeoutException(:final message) => MediaServerHttpException(
        type: MediaServerHttpErrorType.connectionTimeout,
        message: message,
        requestUri: uri,
      ),
      SocketException(:final message) => MediaServerHttpException(
        type: MediaServerHttpErrorType.connectionError,
        message: message,
        requestUri: uri,
      ),
      HttpException(:final message) => MediaServerHttpException(
        type: MediaServerHttpErrorType.connectionError,
        message: message,
        requestUri: uri,
      ),
      ClientException(:final message, uri: final errorUri) => MediaServerHttpException(
        type: MediaServerHttpErrorType.connectionError,
        message: message,
        requestUri: errorUri ?? uri,
      ),
      _ => MediaServerHttpException(type: MediaServerHttpErrorType.unknown, message: error.toString(), requestUri: uri),
    };
  }

  bool get isTransient =>
      type == MediaServerHttpErrorType.connectionTimeout ||
      type == MediaServerHttpErrorType.connectionError ||
      type == MediaServerHttpErrorType.receiveTimeout;

  bool get isCancellation => type == MediaServerHttpErrorType.cancelled;

  @override
  String toString() {
    final parts = <String>[type.name];
    if (statusCode != null) parts.add('HTTP $statusCode');
    if (message.isNotEmpty) parts.add(message);
    final uri = requestUri;
    if (uri != null) parts.add('${uri.host}${uri.path}');
    return 'MediaServerHttpException(${parts.join(': ')})';
  }
}

class RecordingConflictException extends MediaServerException {
  const RecordingConflictException(super.message, {super.display});
}

class PlaybackSessionTerminatedException extends MediaServerException {
  final int code;

  final String? reason;

  PlaybackSessionTerminatedException({required this.code, this.reason})
    : super('Server terminated playback session (code $code)${reason == null ? '' : ': $reason'}');
}
