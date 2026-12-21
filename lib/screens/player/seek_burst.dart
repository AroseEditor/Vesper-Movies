import 'dart:async';

class SeekBurst {
  SeekBurst(this._send, {this.quiet = const Duration(milliseconds: 500), this.settleCap = const Duration(seconds: 3)});

  final void Function(Duration to) _send;

  final Duration quiet;

  final Duration settleCap;

  Duration? _pending;
  Duration? _sent;
  bool _inFlight = false;
  Timer? _pressing;
  Timer? _landing;

  Duration? get pending => _pending;

  bool get inFlight => _inFlight;

  void request(Duration to) {
    final calm = !_inFlight && _pending == null && _pressing == null;
    _pressing?.cancel();
    _pressing = Timer(quiet, () {
      _pressing = null;
      _check();
    });
    if (calm) return _go(to);
    _pending = to;
  }

  void landed() {
    if (!_inFlight) return;
    _inFlight = false;
    _landing?.cancel();
    _landing = null;
    _check();
  }

  void cancel() {
    _pressing?.cancel();
    _landing?.cancel();
    _pressing = _landing = null;
    _pending = _sent = null;
    _inFlight = false;
  }

  void _check() {
    final to = _pending;
    if (to == null || _pressing != null || _inFlight) return;
    _pending = null;
    if (to == _sent) return;
    _go(to);
  }

  void _go(Duration to) {
    _inFlight = true;
    _sent = to;
    _landing?.cancel();
    _landing = Timer(settleCap, () {
      _landing = null;
      _inFlight = false;
      _check();
    });
    _send(to);
  }
}

class FrozenPictureWatch {
  FrozenPictureWatch({
    required this.stuckNow,
    required this.reseek,
    required this.reopen,
    this.after = const Duration(seconds: 5),
    this.tick = const Duration(seconds: 1),
    this.limit = const Duration(seconds: 60),
  });

  final bool Function(Duration to) stuckNow;

  final void Function(Duration at) reseek;

  final void Function(Duration at) reopen;

  final Duration after;
  final Duration tick;

  final Duration limit;

  static const nudge = Duration(milliseconds: 250);

  Duration? _to;
  int _tries = 0;
  Duration _stuck = Duration.zero;
  Duration _age = Duration.zero;
  Timer? _timer;
  bool _recovering = false;

  int get tries => _tries;

  bool get watching => _to != null;

  void sent(Duration to) {
    _to = to;
    _stuck = Duration.zero;
    _age = Duration.zero;
    if (!_recovering) _tries = 0;
    _timer ??= Timer.periodic(tick, (_) => _check());
  }

  void frame() => stop();

  void stop() {
    _timer?.cancel();
    _timer = null;
    _to = null;
    _tries = 0;
    _stuck = Duration.zero;
    _age = Duration.zero;
  }

  void _check() {
    final to = _to;
    if (to == null) return stop();
    _age += tick;
    if (_age > limit) return stop();
    if (!stuckNow(to)) return;
    _stuck += tick;
    if (_stuck < after) return;
    _stuck = Duration.zero;
    _tries++;
    _recovering = true;
    try {
      if (_tries == 1) {
        reseek(to > nudge ? to - nudge : Duration.zero);
      } else if (_tries == 2) {
        reopen(to);
      } else {
        stop();
      }
    } finally {
      _recovering = false;
    }
  }
}
