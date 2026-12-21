import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/sync/sync_source.dart' show SyncSource;
import 'package:vyse_tv/data/audiobooks/audiobook_player.dart';
import 'package:vyse_tv/data/lan_sync/lan_bubble_sync.dart';
import 'package:vyse_tv/data/lan_sync/lan_sync_models.dart';
import 'package:vyse_tv/data/live_tv/live_favorites.dart';
import 'package:vyse_tv/data/manga/sites/site_list.dart';
import 'package:vyse_tv/data/music/music_library.dart';
import 'package:vyse_tv/data/novel/novel_library.dart';
import 'package:vyse_tv/data/playback/watch_progress.dart';
import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/data/radio/radio_library.dart';
import 'package:vyse_tv/models/iptv/iptv_models.dart';
import 'package:vyse_tv/models/iptv/m3u_models.dart';
import 'package:vyse_tv/models/music/music_track.dart';
import 'package:vyse_tv/models/radio/radio_station.dart';
import 'package:vyse_tv/screens/profile/lan_sync_settings.dart';
import 'package:vyse_tv/services/iptv/iptv_controller.dart';
import 'package:vyse_tv/services/iptv/iptv_settings.dart';
import 'package:vyse_tv/services/iptv/iptv_storage.dart';
import 'package:vyse_tv/services/iptv/m3u_store.dart';
import 'package:vyse_tv/widgets/common.dart';

class _TestHttpOverrides extends HttpOverrides {}

class _MemStore {
  _MemStore()
    : listRevision = ValueNotifier(0),
      progressRevision = ValueNotifier(0);

  final ValueNotifier<int> listRevision;
  final ValueNotifier<int> progressRevision;
  final Map<String, Map<String, dynamic>> mylist = {};
  final Map<String, Map<String, dynamic>> progress = {};

  List<SyncSource> sources() => [
    SyncSource(
      kind: 'mylist',
      snapshot: () async => {for (final e in mylist.entries) e.key: Map<String, dynamic>.from(e.value)},
      apply: (k, d) async {
        if (d == null) {
          mylist.remove(k);
        } else {
          mylist[k] = Map<String, dynamic>.from(d);
        }
        listRevision.value++;
      },
      changes: listRevision,
      timeOf: (d) => (d['a'] as num?)?.toInt(),
    ),
    SyncSource(
      kind: 'progress',
      snapshot: () async => {for (final e in progress.entries) e.key: Map<String, dynamic>.from(e.value)},
      apply: (k, d) async {
        if (d == null) {
          progress.remove(k);
        } else {
          progress[k] = Map<String, dynamic>.from(d);
        }
        progressRevision.value++;
      },
      changes: progressRevision,
      timeOf: (d) => (d['u'] as num?)?.toInt(),
      merge: WatchProgress.syncMerge,
    ),
  ];

  void bumpList() => listRevision.value++;
  void bumpProgress() => progressRevision.value++;
}

Map<String, dynamic> _showProgress({
  required int s,
  required int e,
  required int posMs,
  required int updatedMs,
  required Map<String, double> episodes,
  required Map<String, int> marks,
}) => {
  'media': {
    'id': 1396,
    'title': 'Breaking Bad',
    'tv': true,
    'overview': '',
    'date': '2008-01-20',
  },
  's': s,
  'e': e,
  'p': posMs,
  'd': 2700000,
  'u': updatedMs,
  'x': episodes,
  'w': marks,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LanSyncCrypto & LanPairingToken', () {
    test('pairing tokens roundtrip URI and JSON formats cleanly', () {
      final secret = LanSyncCrypto.generateSecretHex();
      final id = LanSyncCrypto.deriveBubbleId(secret);
      final token = LanPairingToken(
        bubbleId: id,
        secretHex: secret,
        host: '192.168.1.44',
        port: 47832,
        deviceName: 'Living Room TV',
      );
      final encoded = token.encode();
      final decoded = LanPairingToken.parse(encoded)!;
      expect(decoded.bubbleId, id);
      expect(decoded.secretHex, secret);
      expect(decoded.host, '192.168.1.44');
      expect(decoded.port, 47832);
      expect(decoded.deviceName, 'Living Room TV');

      final jsonParsed = LanPairingToken.parse(json.encode({'id': id, 'k': secret, 'h': '10.0.0.5', 'p': 47832}))!;
      expect(jsonParsed.bubbleId, id);
      expect(jsonParsed.host, '10.0.0.5');
    });

    test('HMAC request verification enforces body integrity and timestamp replay window', () {
      final secret = LanSyncCrypto.generateSecretHex();
      final body = utf8.encode('{"hello":1}');
      final now = 1700000000000;
      final sig = LanSyncCrypto.signRequest(
        secretHex: secret,
        method: 'POST',
        path: '/v1/sync/exchange',
        tsMs: now,
        nonce: 'nonce123456',
        bodyBytes: body,
      );
      expect(
        LanSyncCrypto.verifyRequest(
          secretHex: secret,
          method: 'POST',
          path: '/v1/sync/exchange',
          tsMs: now,
          nonce: 'nonce123456',
          bodyBytes: body,
          signatureHex: sig,
          nowMs: now + 5000,
        ),
        isTrue,
      );
      expect(
        LanSyncCrypto.verifyRequest(
          secretHex: secret,
          method: 'POST',
          path: '/v1/sync/exchange',
          tsMs: now,
          nonce: 'nonce123456',
          bodyBytes: utf8.encode('{"hello":2}'),
          signatureHex: sig,
          nowMs: now + 5000,
        ),
        isFalse,
      );
      expect(
        LanSyncCrypto.verifyRequest(
          secretHex: secret,
          method: 'POST',
          path: '/v1/sync/exchange',
          tsMs: now - 900000,
          nonce: 'nonce123456',
          bodyBytes: body,
          signatureHex: sig,
          nowMs: now,
        ),
        isFalse,
      );
    });
  });

  group('LanBubbleNode leave/rejoin bubble & concurrent merges', () {
    test('converges offline small-bubble deletions, additions, and concurrent episode watches without server', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
      SharedPreferences.setMockInitialValues({});
      final prefsA = await SharedPreferences.getInstance();
      final storeA = _MemStore();
      final storeB = _MemStore();

      final nodeA = LanBubbleNode(
        prefs: prefsA,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
        activeProfileProvider: () => 'default',
        initialIdentity: const LanDeviceIdentity(deviceId: 'devA', deviceName: 'Desktop', platform: 'windows'),
      );
      await nodeA.initialize(storeA.sources(), overridePort: 0);

      SharedPreferences.setMockInitialValues({});
      final prefsB = await SharedPreferences.getInstance();
      final isolatedB = LanBubbleNode(
        prefs: prefsB,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
        activeProfileProvider: () => 'default',
        initialIdentity: const LanDeviceIdentity(deviceId: 'devB', deviceName: 'Phone', platform: 'android'),
      );
      await isolatedB.initialize(storeB.sources(), overridePort: 0);

      try {
        storeA.mylist['movie_keep'] = {'a': 1000, 'm': {'id': 10, 'title': 'Keep Me'}};
        storeA.mylist['movie_drop'] = {'a': 1000, 'm': {'id': 11, 'title': 'Drop Later'}};
        final token = await nodeA.createBubble();
        await isolatedB.joinBubble(token);
        await isolatedB.syncAllPeers();

        expect(storeB.mylist.keys, containsAll(['movie_keep', 'movie_drop']));

        await isolatedB.setEnabled(false);

        storeA.mylist.remove('movie_drop');
        storeA.bumpList();
        storeA.progress['tv/1396'] = _showProgress(
          s: 1,
          e: 2,
          posMs: 1200000,
          updatedMs: 2000,
          episodes: {'S1E1': 1.0, 'S1E2': 1.0},
          marks: {'S1E2': 2000},
        );
        storeA.bumpProgress();
        await Future<void>.delayed(const Duration(milliseconds: 450));

        storeB.mylist['movie_road'] = {'a': 2500, 'm': {'id': 12, 'title': 'Watched Offline'}};
        storeB.progress['tv/1396'] = _showProgress(
          s: 1,
          e: 3,
          posMs: 900000,
          updatedMs: 3000,
          episodes: {'S1E1': 1.0, 'S1E3': 1.0},
          marks: {'S1E3': 3000},
        );

        await isolatedB.setEnabled(true);
        await isolatedB.syncAllPeers();
        await nodeA.syncAllPeers();

        expect(storeA.mylist.containsKey('movie_drop'), isFalse);
        expect(storeB.mylist.containsKey('movie_drop'), isFalse);
        expect(storeA.mylist.containsKey('movie_road'), isTrue);
        expect(storeB.mylist.containsKey('movie_keep'), isTrue);

        final epsA = Map<String, dynamic>.from(storeA.progress['tv/1396']!['x'] as Map);
        final epsB = Map<String, dynamic>.from(storeB.progress['tv/1396']!['x'] as Map);
        expect(epsA.keys, containsAll(['S1E1', 'S1E2', 'S1E3']));
        expect(epsB.keys, containsAll(['S1E1', 'S1E2', 'S1E3']));
        expect(nodeA.deviceCursorsFor('tv/1396').keys, contains('devB'));
      } finally {
        await nodeA.dispose();
        await isolatedB.dispose();
      }
      }, _TestHttpOverrides());
    });

    test('keeps concurrent profiles isolated and rejects unauthenticated requests with 401', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
      SharedPreferences.setMockInitialValues({});
      final prefsA = await SharedPreferences.getInstance();
      final storeA = _MemStore();
      var profileA = 'p1';
      final nodeA = LanBubbleNode(
        prefs: prefsA,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
        activeProfileProvider: () => profileA,
        initialIdentity: const LanDeviceIdentity(deviceId: 'devA', deviceName: 'TV', platform: 'android'),
      );
      await nodeA.initialize(storeA.sources(), overridePort: 0);

      SharedPreferences.setMockInitialValues({});
      final prefsB = await SharedPreferences.getInstance();
      final storeB = _MemStore();
      final nodeB = LanBubbleNode(
        prefs: prefsB,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
        activeProfileProvider: () => 'p2',
        initialIdentity: const LanDeviceIdentity(deviceId: 'devB', deviceName: 'Phone', platform: 'ios'),
      );
      await nodeB.initialize(storeB.sources(), overridePort: 0);

      final rawHttp = HttpClient();
      try {
        final token = await nodeA.createBubble();
        storeA.mylist['p1_only'] = {'a': 1000, 'm': {'id': 1, 'title': 'User 1'}};
        storeB.mylist['p2_only'] = {'a': 1500, 'm': {'id': 2, 'title': 'User 2'}};

        final badReq = await rawHttp.postUrl(Uri.parse('http://127.0.0.1:${nodeA.httpPort}/v1/sync/exchange'));
        badReq.write('{}');
        final badRes = await badReq.close();
        expect(badRes.statusCode, HttpStatus.unauthorized);
        await badRes.drain<void>();

        await nodeB.joinBubble(token);
        await nodeB.syncAllPeers();

        expect(storeA.mylist.containsKey('p2_only'), isFalse);
        expect(storeA.mylist.containsKey('p1_only'), isTrue);

        nodeA.pause();
        storeA.mylist.clear();
        profileA = 'p2';
        await nodeA.resume();
        expect(storeA.mylist.containsKey('p2_only'), isTrue);
      } finally {
        rawHttp.close(force: true);
        await nodeA.dispose();
        await nodeB.dispose();
      }
      }, _TestHttpOverrides());
    });

    test('Profiles.mine preserves device.lan.* keys across profile swaps', () {
      expect(Profiles.mine('device.lan.identity'), isFalse);
      expect(Profiles.mine('device.lan.bubble'), isFalse);
      expect(Profiles.mine('device.lan.ledger'), isFalse);
    });
  });

  group('LAN Sync Settings UI viewport smoke test', () {
    testWidgets('LanSyncSettingsView renders cleanly at phone (390x844) and TV (960x540) with Pressable controls', (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final node = LanBubbleNode(
        prefs: prefs,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      await t.runAsync(() => node.initialize(const [], overridePort: 0));
      final errors = <FlutterErrorDetails>[];
      final prev = FlutterError.onError;
      FlutterError.onError = errors.add;
      try {
        for (final size in const [Size(390, 844), Size(960, 540)]) {
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1.0;
          addTearDown(t.view.reset);
          await t.pumpWidget(const SizedBox.shrink());
          await t.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: LanSyncSettingsView(node: node),
                ),
              ),
            ),
          );
          await t.pump(const Duration(milliseconds: 50));
          expect(find.text('LAN Bubble Sync'), findsOneWidget);
          expect(find.byType(Pressable), findsWidgets);
        }
        expect(errors, isEmpty);
      } finally {
        FlutterError.onError = prev;
        await t.runAsync(node.dispose);
      }
    });

    test('zero-typing TV pairing works via 6-digit PIN (with brute-force lockout), 1-tap offer, and QR web bridge', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        final prefsA = await SharedPreferences.getInstance();
        final storeA = _MemStore();
        final nodeA = LanBubbleNode(
          prefs: prefsA,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'dev_pc', deviceName: 'Desktop PC', platform: 'windows'),
        );

        SharedPreferences.setMockInitialValues({});
        final prefsB = await SharedPreferences.getInstance();
        final storeB = _MemStore();
        final nodeB = LanBubbleNode(
          prefs: prefsB,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'dev_tv', deviceName: 'Living Room TV', platform: 'android'),
        );

        try {
          await nodeA.initialize(storeA.sources(), overridePort: 0);
          await nodeB.initialize(storeB.sources(), overridePort: 0);
          await nodeB.setEnabled(true);
          expect(nodeB.isListening, isTrue);
          expect(nodeB.httpPort, greaterThan(0));

          final tokenA = await nodeA.createBubble(preferredPort: 0);
          storeA.mylist['item1'] = {'id': 1, 'title': 'Blade Runner', 'a': 5000};
          storeA.bumpList();

          final pinSess = await nodeA.openPairPinWindow();
          final wrongPin = pinSess.pin == '000000' ? '111111' : '000000';
          for (var i = 0; i < 5; i++) {
            await expectLater(
              nodeB.joinWithPin(host: '127.0.0.1', port: nodeA.httpPort, pin: wrongPin),
              throwsA(isA<HttpException>()),
            );
          }
          expect(nodeA.activePairPin.value, isNull);

          final freshPin = await nodeA.openPairPinWindow();
          await nodeB.joinWithPin(host: '127.0.0.1', port: nodeA.httpPort, pin: freshPin.pin);
          await nodeB.syncAllPeers();
          expect(nodeB.config.value.bubbleId, tokenA.bubbleId);
          expect(storeB.mylist['item1']?['title'], 'Blade Runner');

          await nodeB.leaveBubble();
          await nodeB.setEnabled(true);
          final targetDev = UnpairedLanDevice(
            deviceId: 'dev_tv',
            deviceName: 'Living Room TV',
            platform: 'android',
            host: '127.0.0.1',
            port: nodeB.httpPort,
          );
          final confirmCode = await nodeA.sendPairOfferToDevice(targetDev);
          final offer = nodeB.pendingPairOffer.value;
          expect(offer, isNotNull);
          expect(offer!.confirmCode, confirmCode);
          expect(offer.senderDeviceName, 'Desktop PC');
          expect(await nodeB.acceptPendingPairOffer(), isTrue);
          expect(nodeB.config.value.bubbleId, tokenA.bubbleId);

          await nodeB.leaveBubble();
          await nodeB.setEnabled(true);
          final webSess = await nodeB.openWebPairSession();
          final client = HttpClient();
          try {
            final getReq = await client.getUrl(Uri.parse(webSess.url));
            final getRes = await getReq.close();
            expect(getRes.statusCode, 200);
            final html = await utf8.decoder.bind(getRes).join();
            expect(html, contains('Add Living Room TV to Bubble'));

            final inviteUri = (await nodeA.buildInviteToken())!.encode();
            final postReq = await client.postUrl(Uri.parse('http://127.0.0.1:${nodeB.httpPort}/pair'));
            postReq.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
            postReq.write(Uri(queryParameters: {'c': webSess.code, 'token': inviteUri}).query);
            final postRes = await postReq.close();
            expect(postRes.statusCode, 200);
            await postRes.drain<void>();
          } finally {
            client.close(force: true);
          }
          for (var i = 0; i < 20 && !nodeB.config.value.paired; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
          expect(nodeB.config.value.bubbleId, tokenA.bubbleId);

          expect(
            LanBubbleNode.pickBestLanIPv4(const [
              (name: 'Ethernet 3', address: '192.168.56.1'),
              (name: 'vEthernet (WSL)', address: '172.22.0.1'),
              (name: 'Tailscale', address: '100.100.10.1'),
              (name: 'Wi-Fi', address: '192.168.254.101'),
            ]),
            '192.168.254.101',
          );

          await nodeB.leaveBubble();
          await nodeB.setEnabled(true);
          final joinPin = await nodeA.openPairPinWindow();
          final joinClient = HttpClient();
          try {
            final badJoinReq = await joinClient.getUrl(
              Uri.parse('http://127.0.0.1:${nodeA.httpPort}/join?c=${joinPin.pin == "000000" ? "111111" : "000000"}'),
            );
            final badJoinRes = await badJoinReq.close();
            expect(badJoinRes.statusCode, HttpStatus.forbidden);
            await badJoinRes.drain<void>();

            final okJoinReq = await joinClient.getUrl(
              Uri.parse('http://127.0.0.1:${nodeA.httpPort}/join?c=${joinPin.pin}'),
            );
            final okJoinRes = await okJoinReq.close();
            expect(okJoinRes.statusCode, 200);
            final joinHtml = await utf8.decoder.bind(okJoinRes).join();
            expect(joinHtml, contains('vysetv://bubble?'));
            expect(joinHtml, contains('Open in Vesper Movies'));

            final joinedId = await nodeB.handleDeepLinkUri(joinPin.token.encode());
            expect(joinedId, tokenA.bubbleId);
            expect(nodeB.config.value.bubbleId, tokenA.bubbleId);

            await nodeB.leaveBubble();
            await nodeB.setEnabled(true);
            final joinMsg = await nodeB.pairFromScannedQr('http://127.0.0.1:${nodeA.httpPort}/join?c=${joinPin.pin}');
            expect(joinMsg, contains(tokenA.bubbleId));
            expect(nodeB.config.value.bubbleId, tokenA.bubbleId);

            await nodeB.leaveBubble();
            await nodeB.setEnabled(true);
            final tvWeb = await nodeB.openWebPairSession();
            final pushMsg = await nodeA.pairFromScannedQr(tvWeb.url);
            expect(pushMsg, contains(tokenA.bubbleId));
            for (var i = 0; i < 20 && !nodeB.config.value.paired; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 25));
            }
            expect(nodeB.config.value.bubbleId, tokenA.bubbleId);

            final musicARev = ValueNotifier(0);
            final musicBRev = ValueNotifier(0);
            final musicA = <String, Map<String, dynamic>>{'song_1': {'t': 'Track One', 'u': 1000}};
            final musicB = <String, Map<String, dynamic>>{};
            nodeA.attachSources([
              SyncSource(
                kind: 'music_like',
                snapshot: () async => {for (final e in musicA.entries) e.key: Map<String, dynamic>.from(e.value)},
                apply: (k, d) async {
                  if (d == null) {
                    musicA.remove(k);
                  } else {
                    musicA[k] = Map<String, dynamic>.from(d);
                  }
                  musicARev.value++;
                },
                changes: musicARev,
              ),
            ]);
            nodeB.attachSources([
              SyncSource(
                kind: 'music_like',
                snapshot: () async => {for (final e in musicB.entries) e.key: Map<String, dynamic>.from(e.value)},
                apply: (k, d) async {
                  if (d == null) {
                    musicB.remove(k);
                  } else {
                    musicB[k] = Map<String, dynamic>.from(d);
                  }
                  musicBRev.value++;
                },
                changes: musicBRev,
              ),
            ]);

            await nodeB.setCategoryEnabled(LanSyncCategories.music, false);
            await nodeB.syncAllPeers();
            expect(musicB.containsKey('song_1'), isFalse);
            expect(musicA.containsKey('song_1'), isTrue);

            await nodeB.setCategoryEnabled(LanSyncCategories.music, true);
            await nodeB.syncAllPeers();
            expect(musicB['song_1']?['t'], 'Track One');
          } finally {
            joinClient.close(force: true);
          }
        } finally {
          await nodeA.dispose();
          await nodeB.dispose();
        }
      }, _TestHttpOverrides());
    });

    testWidgets('QR & 6-digit PIN pairing dialogs fit phone (390x844) and TV (960x540) cleanly', (t) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final node = LanBubbleNode(
        prefs: prefs,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      await t.runAsync(() async {
        await node.initialize(const [], overridePort: 0);
        await node.setEnabled(true);
      });
      final errors = <String>[];
      final prev = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.exceptionAsString());
      try {
        for (final size in const [Size(390, 844), Size(960, 540)]) {
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1.0;
          addTearDown(t.view.reset);
          await t.pumpWidget(
            MaterialApp(
              theme: ThemeData.dark(),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: LanSyncSettingsView(node: node),
                ),
              ),
            ),
          );
          await t.pump(const Duration(milliseconds: 50));
          expect(find.text('Phone QR'), findsOneWidget);

          await t.ensureVisible(find.text('Phone QR'));
          await t.pumpAndSettle();
          await t.tap(find.text('Phone QR'));
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await t.pumpAndSettle();
          expect(find.text('Scan with Phone Camera'), findsOneWidget);
          await t.ensureVisible(find.text('Close'));
          await t.pumpAndSettle();
          await t.tap(find.text('Close'));
          await t.pumpAndSettle();

          await t.ensureVisible(find.text('6-Digit Code'));
          await t.pumpAndSettle();
          await t.tap(find.text('6-Digit Code'));
          await t.pumpAndSettle();
          expect(find.text('Pair with 6-Digit Code'), findsOneWidget);
          await t.ensureVisible(find.text('Cancel'));
          await t.pumpAndSettle();
          await t.tap(find.text('Cancel'));
          await t.pumpAndSettle();
        }
        await t.pumpWidget(const SizedBox.shrink());
        expect(errors, isEmpty);
      } finally {
        FlutterError.onError = prev;
        await t.runAsync(node.dispose);
      }
    });

    test('all media domain adapters roundtrip cleanly over LAN Bubble HTTP and honor tombstones', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final captured = <String, Map<String, Map<String, dynamic>>>{};
        final captureRevs = <String, ValueNotifier<int>>{};
        final allKinds = [
          'manga_sites',
          'novel_prefs',
          'live_fav',
          'iptv_settings',
          'iptv_portals',
          'iptv_m3u',
          'radio_fav',
          'radio_custom',
          'radio_recents',
          'audiobooks',
          for (final s in MusicLibrary.syncSources) s.kind,
        ];

        List<SyncSource> sourcesB() => [
          for (final kind in allKinds)
            SyncSource(
              kind: kind,
              snapshot: () async => {
                for (final e in (captured[kind] ?? const {}).entries) e.key: Map<String, dynamic>.from(e.value),
              },
              apply: (k, d) async {
                final bucket = captured.putIfAbsent(kind, () => {});
                if (d == null) {
                  bucket.remove(k);
                } else {
                  bucket[k] = Map<String, dynamic>.from(d);
                }
                (captureRevs.putIfAbsent(kind, () => ValueNotifier(0))).value++;
              },
              changes: captureRevs.putIfAbsent(kind, () => ValueNotifier(0)),
            ),
        ];

        SharedPreferences.setMockInitialValues({});
        final prefsB = await SharedPreferences.getInstance();
        final isolatedB = LanBubbleNode(
          prefs: prefsB,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'devB', deviceName: 'Android TV', platform: 'android'),
        );
        await isolatedB.initialize(sourcesB(), overridePort: 0);

        SharedPreferences.setMockInitialValues({});
        final prefsA = await SharedPreferences.getInstance();
        MangaSites.debugReset();
        LiveFavorites.debugReset();
        await MangaSites.reload();
        await NovelSourcesPrefs.reload();
        await LiveFavorites.reload();
        await IptvSettings.initialize();
        await RadioLibrary.reload();
        await MusicLibrary.reload();

        final firstSite = MangaSites.all.first;
        await MangaSites.togglePin(firstSite);
        await MangaSites.setAdult(true);

        await NovelSourcesPrefs.togglePin('novelupdates');
        await NovelSourcesPrefs.setLang('ja');

        const favCh1 = FavoriteChannel(
          key: 'p1|101',
          title: 'Sports HD',
          url: 'http://example.invalid/101.ts',
          logo: 'http://example.invalid/101.png',
          from: 'Portal One',
        );
        const favCh2 = FavoriteChannel(
          key: 'm3u|http://example.invalid/news.m3u8',
          title: 'News 24',
          url: 'http://example.invalid/news.m3u8',
          from: 'News Pack',
        );
        LiveFavorites.toggleChannel(favCh1);
        LiveFavorites.toggleChannel(favCh2);

        await IptvSettings.setEnableSpotlight(false);
        await IptvSettings.setBrowserGridColumns(6);
        await IptvSettings.setHeroStyle(HeroStyle.minimalist);

        final portal = VerifiedPortal(
          portal: const IptvPortal(
            url: 'http://portal.invalid:8080',
            username: 'alice',
            password: 'secret',
            source: 'Manual',
          ),
          name: 'Living Room Portal',
          expiry: '2027-01-01',
          maxConnections: '2',
          activeConnections: '0',
        );
        await IptvStore.save([portal]);
        await IptvStore.saveFavorites({portal.key});

        final smallM3u = M3uPlaylist(
          id: 'small_1',
          name: 'Local Channels',
          sourceUrl: 'http://127.0.0.1:1/small.m3u',
          addedAt: 1000,
          updatedAt: 2000,
          channels: const [
            M3uChannel(name: 'Ch A', url: 'http://127.0.0.1:1/a.ts', group: 'News'),
          ],
        );
        final hugeM3u = M3uPlaylist(
          id: 'huge_1',
          name: 'World Pack',
          sourceUrl: 'http://127.0.0.1:1/huge.m3u',
          addedAt: 1500,
          updatedAt: 2500,
          channels: List.generate(
            1600,
            (i) => M3uChannel(name: 'C$i', url: 'http://127.0.0.1:1/$i.ts'),
          ),
        );
        await M3uStore.saveAll([smallM3u, hugeM3u]);

        final rFav = RadioStation.custom(name: 'LoFi', streamUrl: 'http://127.0.0.1:1/lofi');
        final rCustom = RadioStation.custom(name: 'My Stream', streamUrl: 'http://127.0.0.1:1/mine', genre: 'Chill');
        await RadioLibrary.setFavorite(rFav, true);
        await RadioLibrary.addCustom(rCustom);
        await RadioLibrary.recordRecent(rCustom);

        await prefsA.setString(
          'audiobooks.recents',
          json.encode([
            {
              'book': {'uuid': 'book-uuid-1', 'title': 'Dune', 'author': 'Frank Herbert'},
              'chapter': 3,
              'ms': 42000,
              'chapterTitle': 'Chapter 3',
            },
          ]),
        );

        final track = MusicTrack.fromJson(const {
          'id': 'trk_1',
          'title': 'Night Drive',
          'artist': 'Synth',
          'album': 'Single',
          'coverUrl': '',
          'durationSeconds': 210,
        });
        MusicLibrary.toggleLike(track);
        MusicLibrary.recordPlay(track);

        List<SyncSource> sourcesA() => [
          SyncSource(kind: 'manga_sites', snapshot: MangaSites.syncSnapshot, apply: MangaSites.syncApply, changes: MangaSites.changes, remoteWinsFirst: true),
          SyncSource(kind: 'novel_prefs', snapshot: NovelSourcesPrefs.syncSnapshot, apply: NovelSourcesPrefs.syncApply, changes: NovelSourcesPrefs.changes, remoteWinsFirst: true),
          SyncSource(kind: 'live_fav', snapshot: LiveFavorites.syncSnapshot, apply: LiveFavorites.syncApply, changes: LiveFavorites.changes),
          SyncSource(kind: 'iptv_settings', snapshot: IptvSettings.syncSnapshot, apply: IptvSettings.syncApply, changes: IptvSettings.changeNotifier, remoteWinsFirst: true),
          SyncSource(kind: 'iptv_portals', snapshot: IptvStore.syncSnapshot, apply: IptvStore.syncApply, changes: IptvStore.changes),
          SyncSource(kind: 'iptv_m3u', snapshot: M3uStore.syncSnapshot, apply: M3uStore.syncApply, changes: M3uStore.changes),
          SyncSource(kind: 'radio_fav', snapshot: RadioLibrary.syncSnapshot, apply: RadioLibrary.syncApply, changes: RadioLibrary.favorites),
          SyncSource(kind: 'radio_custom', snapshot: RadioLibrary.syncCustomSnapshot, apply: RadioLibrary.syncCustomApply, changes: RadioLibrary.custom),
          SyncSource(kind: 'radio_recents', snapshot: RadioLibrary.syncRecentsSnapshot, apply: RadioLibrary.syncRecentsApply, changes: RadioLibrary.recents),
          SyncSource(kind: 'audiobooks', snapshot: AudiobookPlayer.syncSnapshot, apply: AudiobookPlayer.syncApply, changes: AudiobookPlayer.syncRevision),
          ...MusicLibrary.syncSources,
        ];

        final nodeA = LanBubbleNode(
          prefs: prefsA,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'devA', deviceName: 'Desktop PC', platform: 'windows'),
        );
        await nodeA.initialize(sourcesA(), overridePort: 0);

        try {
          final token = await nodeA.createBubble();
          await isolatedB.joinBubble(token);
          await isolatedB.syncAllPeers();

          expect(captured['iptv_m3u']?['small_1']?['channels'], hasLength(1));
          expect(captured['iptv_m3u']?['huge_1']?['lazy'], isTrue);
          expect(captured['iptv_m3u']?['huge_1']?['channels'], isEmpty);

          SharedPreferences.setMockInitialValues({});
          MangaSites.debugReset();
          LiveFavorites.debugReset();
          await NovelSourcesPrefs.reload();
          await IptvSettings.initialize();
          await RadioLibrary.reload();
          await MusicLibrary.reload();
          await IptvController.instance.reloadFromStorage();

          for (final e in (captured['manga_sites'] ?? {}).entries) {
            await MangaSites.syncApply(e.key, e.value);
          }
          for (final e in (captured['novel_prefs'] ?? {}).entries) {
            await NovelSourcesPrefs.syncApply(e.key, e.value);
          }
          for (final e in (captured['live_fav'] ?? {}).entries) {
            await LiveFavorites.syncApply(e.key, e.value);
          }
          for (final e in (captured['iptv_settings'] ?? {}).entries) {
            await IptvSettings.syncApply(e.key, e.value);
          }
          for (final e in (captured['iptv_portals'] ?? {}).entries) {
            await IptvStore.syncApply(e.key, e.value);
          }
          for (final e in (captured['iptv_m3u'] ?? {}).entries) {
            await M3uStore.syncApply(e.key, e.value);
          }
          for (final e in (captured['radio_fav'] ?? {}).entries) {
            await RadioLibrary.syncApply(e.key, e.value);
          }
          for (final e in (captured['radio_custom'] ?? {}).entries) {
            await RadioLibrary.syncCustomApply(e.key, e.value);
          }
          for (final e in (captured['radio_recents'] ?? {}).entries) {
            await RadioLibrary.syncRecentsApply(e.key, e.value);
          }
          for (final e in (captured['audiobooks'] ?? {}).entries) {
            await AudiobookPlayer.syncApply(e.key, e.value);
          }
          for (final s in MusicLibrary.syncSources) {
            for (final e in (captured[s.kind] ?? {}).entries) {
              await s.apply(e.key, e.value);
            }
          }
          await IptvController.instance.reloadFromStorage();

          expect(MangaSites.adult.value, isTrue);
          expect(MangaSites.pinned.value.contains(firstSite.id), isFalse);
          expect(NovelSourcesPrefs.pinned.value, contains('novelupdates'));
          expect(NovelSourcesPrefs.selectedLang.value, 'ja');
          expect(LiveFavorites.ids.value, containsAll([favCh1.key, favCh2.key]));
          expect(IptvSettings.enableSpotlight.value, isFalse);
          expect(IptvSettings.browserGridColumns.value, 6);
          expect(IptvSettings.heroStyle.value, HeroStyle.minimalist);
          expect(IptvController.instance.verified.map((v) => v.credKey), contains(portal.credKey));
          expect(IptvController.instance.isFavoritePortal(portal.key), isTrue);
          expect(IptvController.instance.m3uPlaylists.map((p) => p.id), containsAll(['small_1', 'huge_1']));
          expect(RadioLibrary.favorites.value.map((s) => s.id), contains(rFav.id));
          expect(RadioLibrary.custom.value.map((s) => s.id), contains(rCustom.id));
          expect(RadioLibrary.recents.value.map((s) => s.id), contains(rCustom.id));
          expect((await AudiobookPlayer.syncSnapshot()).containsKey('book-uuid-1'), isTrue);
          expect(MusicLibrary.isLiked('trk_1'), isTrue);
          expect(MusicLibrary.history.value.map((h) => h.track.id), contains('trk_1'));

          await LiveFavorites.syncApply(favCh1.key, null);
          await IptvStore.syncApply('p:${portal.credKey}', null);
          await M3uStore.syncApply('small_1', null);
          await RadioLibrary.syncCustomApply(rCustom.id, null);
          await RadioLibrary.syncRecentsApply(rCustom.id, null);
          await AudiobookPlayer.syncApply('book-uuid-1', null);
          await MusicLibrary.syncSources.last.apply('trk_1', null);
          await IptvController.instance.reloadFromStorage();

          expect(LiveFavorites.ids.value.contains(favCh1.key), isFalse);
          expect(IptvController.instance.verified, isEmpty);
          expect(IptvController.instance.isFavoritePortal(portal.key), isFalse);
          expect(IptvController.instance.m3uPlaylists.map((p) => p.id), ['huge_1']);
          expect(RadioLibrary.custom.value, isEmpty);
          expect(RadioLibrary.recents.value, isEmpty);
          expect(await AudiobookPlayer.syncSnapshot(), isEmpty);
          expect(MusicLibrary.history.value, isEmpty);
        } finally {
          await nodeA.dispose();
          await isolatedB.dispose();
        }
      }, _TestHttpOverrides());
    });

    test('default enabled=true & 3-device peer gossip automatically connects every bubble device via one join', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final storeA = _MemStore();
        final storeB = _MemStore();
        final storeC = _MemStore();
        SharedPreferences.setMockInitialValues({});
        final nodeA = LanBubbleNode(
          prefs: await SharedPreferences.getInstance(),
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'devA', deviceName: 'PC', platform: 'windows'),
        );
        await nodeA.initialize(storeA.sources(), overridePort: 0);

        SharedPreferences.setMockInitialValues({});
        final nodeB = LanBubbleNode(
          prefs: await SharedPreferences.getInstance(),
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'devB', deviceName: 'Phone 1', platform: 'android'),
        );
        await nodeB.initialize(storeB.sources(), overridePort: 0);

        SharedPreferences.setMockInitialValues({});
        final nodeC = LanBubbleNode(
          prefs: await SharedPreferences.getInstance(),
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'devC', deviceName: 'Phone 2', platform: 'android'),
        );
        await nodeC.initialize(storeC.sources(), overridePort: 0);

        try {
          expect(nodeC.config.value.enabled, isTrue);
          expect(nodeC.isListening, isTrue);

          storeA.mylist['movie_from_a'] = {'a': 1000, 'm': {'id': 77, 'title': 'From PC'}};
          final tokenA = await nodeA.createBubble();
          await nodeB.joinBubble(tokenA);
          await nodeB.syncAllPeers();

          final pinB = await nodeB.openPairPinWindow();
          await nodeC.joinWithPin(host: '127.0.0.1', port: nodeB.httpPort, pin: pinB.pin);
          for (var i = 0; i < 40 && !storeC.mylist.containsKey('movie_from_a'); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          expect(nodeC.peers.value.map((p) => p.deviceId), containsAll(['devA', 'devB']));
          expect(storeC.mylist.containsKey('movie_from_a'), isTrue);
        } finally {
          await nodeA.dispose();
          await nodeB.dispose();
          await nodeC.dispose();
        }
      }, _TestHttpOverrides());
    });

    test('Video + Shorts category covers progress and mylist without Reels sources', () {
      final videoCat = LanSyncCategories.all.firstWhere((c) => c.id == LanSyncCategories.video);
      expect(videoCat.title, contains('Shorts'));
      expect(LanSyncCategories.categoryForKind('progress'), LanSyncCategories.video);
      expect(LanSyncCategories.categoryForKind('mylist'), LanSyncCategories.video);
      expect(LanSyncCategories.isKindEnabled('progress', const {LanSyncCategories.video}), isFalse);
      expect(LanSyncCategories.isKindEnabled('mylist', const {LanSyncCategories.video}), isFalse);
      expect(LanSyncCategories.isKindEnabled('settings', const {LanSyncCategories.video}), isTrue);
    });
  });
}
