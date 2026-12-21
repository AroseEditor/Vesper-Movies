import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mtflute/mtflute.dart' hide Object;
import 'package:vyse_tv/data/telegram/telegram_models.dart';

void main() {
  final live = Platform.environment['VYSE_TG_LIVE'];

  MtpClient client(TgProxy? p, {int dc = 2}) {
    final c = MtpClient(
      appId: 1,
      appHash: '00000000000000000000000000000000',
      dcId: dc,
      timeout: const Duration(seconds: 12),
      mtproxy: p != null && p.kind == TgProxyKind.mtproto ? MtProxy(host: p.host, port: p.port, secret: p.secretBytes!) : null,
      proxy: p != null && p.kind == TgProxyKind.socks5 ? Proxy.socks5(p.host, p.port, username: p.user, password: p.pass) : null,
    );
    c.workerMode = true;
    c.autoReconnect = false;
    c.invokeRetryBudget = const Duration(seconds: 2);
    c.logger.level = LogLevel.off;
    return c;
  }

  Future<Object> ask(TgProxy? p, TlObject request) async {
    final c = client(p);
    try {
      return await c.invoke(request).timeout(const Duration(seconds: 25));
    } catch (e) {
      return e;
    } finally {
      unawaited(c.close().catchError((Object _) {}));
    }
  }

  test('a key is made with Telegram and an encrypted answer comes back', () async {
    final proxies = <TgProxy?>[];
    if (live == 'direct') {
      proxies.add(null);
    } else {
      for (final line in File(live!).readAsLinesSync()) {
        final p = TgProxy.parse(line);
        if (p != null) proxies.add(p);
      }
    }
    expect(proxies, isNotEmpty);
    final tried = <String>[];
    for (final p in proxies.take(40)) {
      final r = await ask(p, HelpGetNearestDcRequest());
      final what = r is TgError ? r.message : r.runtimeType.toString();
      tried.add('${p?.label ?? 'direct'}: $what');
      if (r is NearestDcObj || (r is TgError && r.message.contains('API_ID'))) {
        final qr = await ask(p, AuthExportLoginTokenRequest(apiId: 1, apiHash: '00000000000000000000000000000000', exceptIds: const []));
        final nearest = r is NearestDcObj ? 'data centre ${r.thisDc} (nearest ${r.nearestDc}, country ${r.country})' : (r as TgError).message;
        // ignore: avoid_print
        print('Reached Telegram through ${p?.label ?? 'a direct connection'}: getNearestDc -> $nearest; exportLoginToken -> ${qr is TgError ? qr.message : qr.runtimeType}');
        expect(qr, isA<TgError>().having((e) => e.message, 'message', contains('API_ID')), reason: 'Telegram refuses a made-up app key');
        return;
      }
    }
    fail('No way through to Telegram:\n${tried.join('\n')}');
  }, skip: live == null ? 'live: set VYSE_TG_LIVE' : false, timeout: const Timeout(Duration(minutes: 20)));
}
