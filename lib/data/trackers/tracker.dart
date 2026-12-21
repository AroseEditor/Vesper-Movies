enum TrackerId {
  anilist('AniList'),
  simkl('Simkl'),
  trakt('Trakt');

  const TrackerId(this.label);
  final String label;
}

class DeviceCode {
  const DeviceCode({required this.deviceCode, required this.userCode, required this.url, required this.expiresAt, required this.interval});
  final String deviceCode;
  final String userCode;
  final Uri url;
  final DateTime expiresAt;
  final Duration interval;

  String get site => '${url.host.replaceFirst('www.', '')}${url.path == '/' ? '' : url.path}';
}

class TrackerState {
  const TrackerState({
    this.configured = false,
    this.connected = false,
    this.userName = '',
    this.reconnect = false,
    this.pending = 0,
    this.unmatched = 0,
    this.lastSync,
    this.note,
    this.expiresSoon = false,
    this.problem,
  });

  final bool configured;
  final bool connected;
  final String userName;
  final bool reconnect;
  final int pending;
  final int unmatched;
  final DateTime? lastSync;
  final String? note;
  final bool expiresSoon;

  final String? problem;

  TrackerState copyWith({
    bool? configured,
    bool? connected,
    String? userName,
    bool? reconnect,
    int? pending,
    int? unmatched,
    DateTime? lastSync,
    String? note,
    bool clearNote = false,
    bool? expiresSoon,
    String? problem,
    bool clearProblem = false,
  }) => TrackerState(
    configured: configured ?? this.configured,
    connected: connected ?? this.connected,
    userName: userName ?? this.userName,
    reconnect: reconnect ?? this.reconnect,
    pending: pending ?? this.pending,
    unmatched: unmatched ?? this.unmatched,
    lastSync: lastSync ?? this.lastSync,
    note: clearNote ? null : (note ?? this.note),
    expiresSoon: expiresSoon ?? this.expiresSoon,
    problem: clearProblem ? null : (problem ?? this.problem),
  );
}

class TrackerAuthException implements Exception {
  const TrackerAuthException([this.message = 'Sign-in expired']);
  final String message;
  @override
  String toString() => message;
}

class TrackerRetryException implements Exception {
  const TrackerRetryException(this.message, {this.after});
  final String message;
  final Duration? after;
  @override
  String toString() => message;
}

class TrackerSkipException implements Exception {
  const TrackerSkipException(this.message, {this.unmatched = false});
  final String message;
  final bool unmatched;
  @override
  String toString() => message;
}
