import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

const _channelName = 'CfProxyChannel';

bool _looksLikeChallenge(String title) {
  final lower = title.toLowerCase();
  return lower.isEmpty ||
      lower.contains('just a moment') ||
      lower.contains('attention required') ||
      lower.contains('checking your browser') ||
      lower.contains('verify you are human');
}

String _unwrapJsString(Object raw) {
  final text = raw.toString();
  if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is String) return decoded;
    } on Object {
      // fall through to raw text
    }
  }
  return text;
}

class CfBrowserProxy {
  CfBrowserProxy._();

  static final CfBrowserProxy instance = CfBrowserProxy._();

  WebViewController? _controller;
  String? _readyOrigin;
  Future<bool>? _readyFuture;
  final Map<String, Completer<String?>> _pending = {};
  var _counter = 0;

  String? _cachedCookieHeader;
  DateTime? _cookieExpiresAt;

  // Every caller shares the one hidden webview, so serialize whoever
  // navigates/evaluates on it -- otherwise two callers racing would stomp on
  // each other's page load.
  Future<void> _queue = Future.value();

  Future<T> _exclusive<T>(Future<T> Function() task) {
    final previous = _queue;
    final completer = Completer<void>();
    _queue = completer.future;
    return previous.then((_) async {
      try {
        return await task();
      } finally {
        completer.complete();
      }
    });
  }

  Future<void> attach(WebViewController controller) async {
    _controller = controller;
    try {
      await controller.addJavaScriptChannel(
        _channelName,
        onMessageReceived: (message) {
          try {
            final decoded = jsonDecode(message.message) as Map<String, dynamic>;
            final completer = _pending.remove(decoded['id']);
            if (completer == null || completer.isCompleted) return;
            completer.complete(decoded['ok'] == true ? decoded['body'] as String? : null);
          } on Object {
            return;
          }
        },
      );
    } on Object {
      return;
    }
  }

  Future<bool> _ensureReady(String origin) async {
    if (_readyOrigin == origin && _readyFuture != null) return _readyFuture!;
    _readyOrigin = origin;
    final future = _warm(origin);
    _readyFuture = future;
    final ready = await future;
    if (!ready && _readyOrigin == origin) {
      // Don't let a stuck/broken warm-up for this origin wedge every future
      // attempt — let the next caller retry instead of reusing a dead future.
      _readyOrigin = null;
      _readyFuture = null;
    }
    return ready;
  }

  Future<bool> _warm(String origin) async {
    final controller = _controller;
    if (controller == null) return false;
    try {
      return await _warmNow(
        controller,
        origin,
      ).timeout(const Duration(seconds: 8), onTimeout: () => false);
    } on Object {
      return false;
    }
  }

  Future<bool> _warmNow(WebViewController controller, String origin) async {
    await controller.loadRequest(Uri.parse(origin));
    // Many Cloudflare "managed challenge" setups never render a visible
    // interstitial at all — the real page shows immediately while the
    // clearance check still runs invisibly in the background for a
    // couple of seconds. Always give that a moment before trusting it.
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    for (var attempt = 0; attempt < 8; attempt++) {
      final title = await _title(controller);
      if (!_looksLikeChallenge(title)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return true;
  }

  Future<String> _title(WebViewController controller) async {
    try {
      final raw = await controller.runJavaScriptReturningResult('document.title');
      return _unwrapJsString(raw);
    } on Object {
      return '';
    }
  }

  Future<String?> clearanceCookieHeader(String origin, String cookieDomain) async {
    final cached = _cachedCookieHeader;
    final expiresAt = _cookieExpiresAt;
    if (cached != null && expiresAt != null && DateTime.now().isBefore(expiresAt)) {
      return cached;
    }
    if (!await _ensureReady(origin)) return null;
    try {
      final cookies = await WebViewCookieManager().getCookies(
        domain: Uri.parse('https://$cookieDomain'),
      );
      if (cookies.isEmpty || !cookies.any((c) => c.name == 'cf_clearance')) return null;
      final header = cookies.map((c) => '${c.name}=${c.value}').join('; ');
      _cachedCookieHeader = header;
      _cookieExpiresAt = DateTime.now().add(const Duration(minutes: 20));
      return header;
    } on Object {
      return null;
    }
  }

  Future<String?> fetchText(String origin, String url) async {
    final controller = _controller;
    if (controller == null) return null;
    if (!await _ensureReady(origin)) return null;

    final requestId = 'r${_counter++}';
    final completer = Completer<String?>();
    _pending[requestId] = completer;

    final script =
        '''
      fetch(${jsonEncode(url)}).then(function(r) {
        if (!r.ok) { throw new Error('status ' + r.status); }
        return r.text();
      }).then(function(t) {
        window.$_channelName.postMessage(JSON.stringify({id: '$requestId', ok: true, body: t}));
      }).catch(function(e) {
        window.$_channelName.postMessage(JSON.stringify({id: '$requestId', ok: false, error: String(e)}));
      });
    ''';

    try {
      await controller.runJavaScript(script);
    } on Object {
      _pending.remove(requestId);
      return null;
    }

    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _pending.remove(requestId);
        return null;
      },
    );
  }

  // Loads a page in the shared hidden webview, lets its own scripts run for
  // a bit, then evaluates an arbitrary JS expression and returns its string
  // result. For sites whose real stream URL only exists after their own
  // player script decodes/mutates it client-side -- there's no way to get
  // that value from the raw HTML without actually running their JS.
  Future<String?> evaluateOnPage(
    String url,
    String expression, {
    Duration settle = const Duration(seconds: 4),
  }) {
    return _exclusive(() async {
      final controller = _controller;
      if (controller == null) return null;
      try {
        await controller.loadRequest(Uri.parse(url));
        await Future<void>.delayed(settle);
        final raw = await controller.runJavaScriptReturningResult(expression);
        return _unwrapJsString(raw);
      } on Object {
        return null;
      }
    });
  }
}

class CfBrowserProxyHost extends StatefulWidget {
  const CfBrowserProxyHost({super.key});

  @override
  State<CfBrowserProxyHost> createState() => _CfBrowserProxyHostState();
}

class _CfBrowserProxyHostState extends State<CfBrowserProxyHost> {
  @override
  void initState() {
    super.initState();
    try {
      final controller = WebViewController()..setJavaScriptMode(JavaScriptMode.unrestricted);
      unawaited(CfBrowserProxy.instance.attach(controller));
    } on Object {
      // No working webview backend on this platform/build — the proxy stays
      // unattached and every caller already treats that as "no clearance
      // available" rather than failing.
    }
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox(width: 1, height: 1, child: ClipRect(child: SizedBox.shrink()));
  }
}
