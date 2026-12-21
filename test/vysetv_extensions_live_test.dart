import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/sources/plugins/js_plugins.dart';

const _base = 'https://raw.githubusercontent.com/WizardOfXerox/VyseTV-Extensions/main/';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final live = Platform.environment['VYSE_EXT_LIVE'] != null;
  setUpAll(() {
    if (!live) return;
    HttpOverrides.global = null;
    PluginRepos.debugDir = Directory.systemTemp.createTempSync('vyse_ext_');
  });

  for (final bundle in const ['sfw.json', 'shorts.json', 'manifest.json']) {
    test('$bundle installs, and its plugins answer their first catalog', () async {
      final url = '$_base$bundle';
      final info = await PluginRepos.install(url);
      expect(info.plugins, isNotEmpty, reason: 'it reads as a list of plugins');
      final answers = <String>[];
      for (final p in info.plugins) {
        final c = p.catalogs.firstOrNull;
        if (c == null) {
          answers.add('${p.name}: no catalog');
          continue;
        }
        try {
          final r = await PluginRepos.ask(url, p.id, '__scraperCatalog', {'catalogId': c.id, 'type': c.type, 'page': 1, 'skip': 0});
          final n = r is Map && r['metas'] is List ? (r['metas'] as List).length : 0;
          answers.add('${p.name}: $n titles');
        } catch (e) {
          answers.add('${p.name}: failed (${'$e'.split('\n').first})');
        }
      }
      // ignore: avoid_print
      print('$bundle: ${answers.join(' | ')}');
      expect(answers.where((a) => RegExp(r': [1-9]\d* titles').hasMatch(a)), isNotEmpty, reason: answers.join(' | '));
    }, timeout: const Timeout(Duration(minutes: 4)), skip: live ? false : 'set VYSE_EXT_LIVE (needs the network and the engine)');
  }
}
