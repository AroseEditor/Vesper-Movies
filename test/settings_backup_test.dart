import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/sync/sync_source.dart' show SyncSource;
import 'package:vyse_tv/data/backup/settings_backup.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/lan_sync/lan_bubble_sync.dart';
import 'package:vyse_tv/data/lan_sync/lan_sync_models.dart';
import 'package:vyse_tv/data/translation/translation_settings.dart';
import 'package:vyse_tv/data/usenet/usenet_sources.dart';
import 'package:vyse_tv/models/translation/translation_models.dart';
import 'package:vyse_tv/screens/profile/backup_settings.dart';

class _TestHttpOverrides extends HttpOverrides {}

class _MemStore {
  final settings = <String, Map<String, dynamic>>{'themeId': {'v': 'vyse'}, 'autoNext': {'v': true}};
  final mylist = <String, Map<String, dynamic>>{};
  final mangaFav = <String, Map<String, dynamic>>{};
  final rev = ValueNotifier(0);

  List<SyncSource> sources() => [
    SyncSource(
      kind: 'settings',
      remoteWinsFirst: true,
      snapshot: () async => {for (final e in settings.entries) e.key: Map<String, dynamic>.from(e.value)},
      apply: (k, d) async {
        if (d == null) {
          settings.remove(k);
        } else {
          settings[k] = Map<String, dynamic>.from(d);
        }
        rev.value++;
      },
      changes: rev,
    ),
    SyncSource(
      kind: 'mylist',
      snapshot: () async => {for (final e in mylist.entries) e.key: Map<String, dynamic>.from(e.value)},
      apply: (k, d) async {
        if (d == null) {
          mylist.remove(k);
        } else {
          mylist[k] = Map<String, dynamic>.from(d);
        }
        rev.value++;
      },
      changes: rev,
    ),
    SyncSource(
      kind: 'manga_fav',
      snapshot: () async => {for (final e in mangaFav.entries) e.key: Map<String, dynamic>.from(e.value)},
      apply: (k, d) async {
        if (d == null) {
          mangaFav.remove(k);
        } else {
          mangaFav[k] = Map<String, dynamic>.from(d);
        }
        rev.value++;
      },
      changes: rev,
    ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VesperBackupService & VesperBackupDocument', () {
    late Directory tempDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings.initialize();
      await AiTranslationSettings.reload();
      UsenetSourcesStore.debugSet(const UsenetSources());
      tempDir = await Directory.systemTemp.createTemp('vysetv_backup_test_');
      VesperBackupService.instance.useFolder(tempDir);
    });

    tearDown(() async {
      VesperBackupService.instance.useFolder(null);
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('exports selected scopes, preserves credentials privacy by default, and roundtrips merge vs replace', () async {
      final storeA = _MemStore();
      storeA.mylist['movie_1'] = {'title': 'Dune'};
      storeA.mangaFav['site:m1'] = {'title': 'Manga One'};
      AppSettings.displayName.set('Alex');
      await AiTranslationSettings.setProvider(TranslationProvider.openRouter);
      await AiTranslationSettings.setTargetLanguage('ja');
      await AiTranslationSettings.setModel(TranslationProvider.openRouter, 'qwen/qwen-2.5-72b');
      await AiTranslationSettings.setBaseUrl(TranslationProvider.openRouter, 'https://openrouter.ai/api/v1');
      await AiTranslationSettings.addGlossaryEntry('nakama', 'comrade');
      await AiTranslationSettings.setApiKey(TranslationProvider.openRouter, 'secret-openrouter-key');

      final prefsA = await SharedPreferences.getInstance();
      final nodeA = LanBubbleNode(
        prefs: prefsA,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
        initialIdentity: const LanDeviceIdentity(deviceId: 'devA', deviceName: 'Living Room PC', platform: 'windows'),
      );
      await nodeA.initialize(storeA.sources(), overridePort: 0);
      await nodeA.setCategoryEnabled(LanSyncCategories.radio, false);
      await nodeA.addManualPeer('192.168.1.55:47832');

      try {
        final noCredsDoc = await VesperBackupService.instance.exportDocument(
          scopes: VesperBackupScopes.fullNoCredentialsPreset,
          sources: storeA.sources(),
          lanNode: nodeA,
        );
        expect(noCredsDoc.containsCredentials, isFalse);
        final parsed = VesperBackupDocument.parseJsonOrThrow(noCredsDoc.encode());
        final p = parsed.preview();
        expect(p.containsCredentials, isFalse);
        expect(p.availableScopes, containsAll(['settings', 'video', 'manga', 'ai_translation', 'lan_prefs', 'profile_identity']));
        expect(p.scopeCounts['video'], 1);
        expect(p.scopeCounts['manga'], 1);

        UsenetSourcesStore.debugSet(
          UsenetSources(
            providers: [
              UsenetProvider(id: 'p1', name: 'Eweka', host: 'news.eweka.nl', port: 563, tls: true, username: 'u', password: 'pw', connections: 20),
            ],
          ),
        );
        final withCredsDoc = await VesperBackupService.instance.exportDocument(
          scopes: VesperBackupScopes.completeWithCredentialsPreset,
          sources: storeA.sources(),
          lanNode: nodeA,
        );
        expect(withCredsDoc.containsCredentials, isTrue);
        expect(withCredsDoc.credentials?['aiTranslationKeys']?['openrouter'], 'secret-openrouter-key');
        expect((withCredsDoc.credentials?['usenet']?['providers'] as List).length, 1);

        SharedPreferences.setMockInitialValues({});
        await AppSettings.initialize();
        await AiTranslationSettings.reload();
        UsenetSourcesStore.debugSet(const UsenetSources());
        AppSettings.displayName.set('Guest TV');

        final storeB = _MemStore();
        storeB.mylist['movie_local_only'] = {'title': 'Local Movie'};
        final prefsB = await SharedPreferences.getInstance();
        final nodeB = LanBubbleNode(
          prefs: prefsB,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'devB', deviceName: 'Bedroom TV', platform: 'android'),
        );
        await nodeB.initialize(storeB.sources(), overridePort: 0);
        try {
          final mergeRes = await VesperBackupService.instance.applyDocument(
            VesperBackupDocument.parseJsonOrThrow(withCredsDoc.encode()),
            scopes: VesperBackupScopes.completeWithCredentialsPreset,
            replaceExisting: false,
            createSafetySnapshot: true,
            sources: storeB.sources(),
            lanNode: nodeB,
          );
          expect(mergeRes.safetyBackupPath, isNotNull);
          expect(File(mergeRes.safetyBackupPath!).existsSync(), isTrue);
          expect(storeB.mylist.keys, containsAll(['movie_1', 'movie_local_only']));
          expect(storeB.mangaFav.keys, contains('site:m1'));
          expect(AppSettings.displayName.value, 'Alex');
          expect(AiTranslationSettings.provider.value, TranslationProvider.openRouter);
          expect(AiTranslationSettings.apiKeyFor(TranslationProvider.openRouter), 'secret-openrouter-key');
          expect(nodeB.config.value.disabledCategories, contains(LanSyncCategories.radio));
          expect(nodeB.config.value.manualPeers, contains('192.168.1.55:47832'));
          expect(nodeB.identity.value.deviceId, 'devB');

          final replaceRes = await VesperBackupService.instance.applyDocument(
            parsed,
            scopes: {LanSyncCategories.video, LanSyncCategories.settings},
            replaceExisting: true,
            createSafetySnapshot: false,
            sources: storeB.sources(),
            lanNode: nodeB,
          );
          expect(replaceRes.removedItems, 1);
          expect(storeB.mylist.containsKey('movie_local_only'), isFalse);
          expect(storeB.mylist.containsKey('movie_1'), isTrue);
          expect(storeB.settings['themeId']?['v'], 'vyse');
        } finally {
          await nodeB.dispose();
        }
      } finally {
        await nodeA.dispose();
      }
    });

    test('saves, lists, and deletes local backup files & transfers over BackupWebBridge HTTP', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final store = _MemStore()..mylist['m1'] = {'title': 'Blade Runner'};
        final prefs = await SharedPreferences.getInstance();
        final node = LanBubbleNode(
          prefs: prefs,
          enableUdp: false,
          bindAddress: InternetAddress.loopbackIPv4,
          initialIdentity: const LanDeviceIdentity(deviceId: 'devW', deviceName: 'Bridge Host', platform: 'windows'),
        );
        await node.initialize(store.sources(), overridePort: 0);

        final doc = await VesperBackupService.instance.exportDocument(
          scopes: VesperBackupScopes.fullNoCredentialsPreset,
          sources: store.sources(),
          lanNode: node,
        );
        final saved = await VesperBackupService.instance.saveToFile(doc);
        var files = await VesperBackupService.instance.listLocalBackups();
        expect(files.length, 1);
        expect(files.first.file.path, saved.path);

        VesperBackupDocument? receivedUpload;
        final bridge = BackupWebBridge(
          buildDocument: () => doc,
          onUploaded: (d) async {
            receivedUpload = d;
          },
        );
        final session = await bridge.start(bindAddress: InternetAddress.loopbackIPv4, overrideHost: '127.0.0.1');

        final client = HttpClient();
        try {
          final badReq = await client.getUrl(Uri.parse('http://127.0.0.1:${session.port}/download?t=wrong'));
          final badRes = await badReq.close();
          expect(badRes.statusCode, HttpStatus.forbidden);
          await badRes.drain<void>();

          final dlReq = await client.getUrl(Uri.parse('http://127.0.0.1:${session.port}/download?t=${session.token}'));
          final dlRes = await dlReq.close();
          expect(dlRes.statusCode, HttpStatus.ok);
          final body = await utf8.decodeStream(dlRes);
          final downloadedDoc = VesperBackupDocument.parseJsonOrThrow(body);
          expect(downloadedDoc.categories['video']?['mylist']?.containsKey('m1'), isTrue);

          final upReq = await client.postUrl(Uri.parse('http://127.0.0.1:${session.port}/upload?t=${session.token}'));
          upReq.headers.contentType = ContentType.json;
          upReq.write(doc.encode());
          final upRes = await upReq.close();
          expect(upRes.statusCode, HttpStatus.ok);
          await upRes.drain<void>();
          expect(receivedUpload, isNotNull);
          expect(receivedUpload!.deviceName, 'Bridge Host');
        } finally {
          client.close(force: true);
          await bridge.stop();
          await VesperBackupService.instance.deleteBackupFile(saved);
          files = await VesperBackupService.instance.listLocalBackups();
          expect(files, isEmpty);
          await node.dispose();
        }
      }, _TestHttpOverrides());
    });

    testWidgets('BackupSettingsView renders cleanly on Phone & TV and saves + restores backups via preview dialog', (t) async {
      final store = _MemStore()..mylist['m42'] = {'title': 'Spirited Away'};
      final prefs = await SharedPreferences.getInstance();
      final node = LanBubbleNode(
        prefs: prefs,
        enableUdp: false,
        bindAddress: InternetAddress.loopbackIPv4,
        initialIdentity: const LanDeviceIdentity(deviceId: 'devUI', deviceName: 'UI Phone', platform: 'android'),
      );
      await node.initialize(store.sources(), overridePort: 0);

      final errors = <FlutterErrorDetails>[];
      final prev = FlutterError.onError;
      FlutterError.onError = errors.add;
      try {
        for (final size in const [Size(390, 844), Size(960, 540)]) {
          t.view.physicalSize = size;
          t.view.devicePixelRatio = 1.0;
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: BackupSettingsView(
                    service: VesperBackupService.instance,
                    lanNode: node,
                    sources: store.sources(),
                  ),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await t.pumpAndSettle();
          expect(find.text('Export Backup'), findsOneWidget);
          expect(find.text('Import & Restore'), findsOneWidget);
          expect(find.text('Save Backup'), findsOneWidget);
        }

        await t.ensureVisible(find.text('Save Backup'));
        await t.pumpAndSettle();
        await t.tap(find.text('Save Backup'));
        for (var i = 0; i < 30 && find.text('Restore...').evaluate().isEmpty; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
          await t.pump();
        }
        await t.pumpAndSettle();
        expect(find.text('Restore...'), findsOneWidget);

        store.mylist.clear();
        await t.ensureVisible(find.text('Restore...'));
        await t.pumpAndSettle();
        await t.tap(find.text('Restore...'));
        for (var i = 0; i < 30 && find.text('Review Backup Before Restoring').evaluate().isEmpty; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
          await t.pump();
        }
        await t.pumpAndSettle();
        expect(find.text('Review Backup Before Restoring'), findsOneWidget);

        await t.tap(find.textContaining('Restore ('));
        for (var i = 0; i < 30 && !store.mylist.containsKey('m42'); i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
          await t.pump();
        }
        await t.pumpAndSettle();
        expect(store.mylist.containsKey('m42'), isTrue);

        await t.pumpWidget(const SizedBox.shrink());
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        expect(errors, isEmpty);
      } finally {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
        FlutterError.onError = prev;
        await t.runAsync(node.dispose);
      }
    });
  });
}
