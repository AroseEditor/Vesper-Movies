import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyse_tv/data/profiles/profiles.dart';

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vyse_profiles');
    Profiles.debugDir = dir;
  });
  tearDown(() async {
    Profiles.debugDir = null;
    await dir.delete(recursive: true);
  });

  File fileOf(String id) => File('${dir.path}${Platform.pathSeparator}profiles${Platform.pathSeparator}$id.json');

  test("what is a profile's own, and what is the device's", () {
    for (final k in ['play.quality', 'look.theme', 'watch.progress', 'watch.upNext', 'mylist.items', 'music.music_like', 'manga.favorites', 'vyse.auth', 'sync.known.u1', 'trackers.trakt.plays', 'audiobooks.recents', 'live_tv_favorite_list']) {
      expect(Profiles.mine(k), isTrue, reason: k);
    }
    for (final k in ['device.brightness', 'device.lastSources', 'vyse.profiles.list', 'badges.cache', 'iptv_whatever', 'tmdb.key']) {
      expect(Profiles.mine(k), isFalse, reason: k);
    }
  });

  test('a second profile starts with the settings in use and none of the history; switching swaps their own data and leaves the device\'s', () async {
    SharedPreferences.setMockInitialValues({
      'play.quality': 'best',
      'look.theme': 'ocean',
      'watch.progress': '[{"id":1}]',
      'mylist.items': '[42]',
      'device.brightness': 120,
      'some.service.setting': 'shared',
    });
    await Profiles.prepare();
    expect(Profiles.list.value, isEmpty, reason: 'no profiles until a second one is made');
    expect(Profiles.askNow, isFalse);

    final kid = await Profiles.add('Kid', color: 2, settingKeys: {'play.quality', 'look.theme'}, youName: 'Ayman');
    expect(kid, isNotNull);
    expect([for (final p in Profiles.list.value) p.name], ['Ayman', 'Kid'], reason: "what's here became the first profile");
    final me = Profiles.list.value.first.id;
    expect(Profiles.active.value, me);

    await Profiles.swapTo(kid!.id);
    final prefs = await SharedPreferences.getInstance();
    expect(Profiles.active.value, kid.id);
    expect(prefs.getString('play.quality'), 'best', reason: 'settings copied');
    expect(prefs.getString('look.theme'), 'ocean');
    expect(prefs.getString('watch.progress'), isNull, reason: 'none of the history');
    expect(prefs.getString('mylist.items'), isNull);
    expect(prefs.getInt('device.brightness'), 120, reason: "the device's own settings stay");
    expect(prefs.getString('some.service.setting'), 'shared', reason: "and what isn't a profile's own stays too");

    await prefs.setString('look.theme', 'rose');
    await prefs.setString('watch.progress', '[{"id":7}]');
    await prefs.setString('some.service.setting', 'changed by Kid');
    await Profiles.swapTo(me);
    expect(Profiles.active.value, me);
    expect(prefs.getString('look.theme'), 'ocean');
    expect(prefs.getString('watch.progress'), '[{"id":1}]');
    expect(prefs.getString('mylist.items'), '[42]');
    expect(prefs.getString('some.service.setting'), 'changed by Kid', reason: 'shared: one for everyone');

    final saved = json.decode(await fileOf(kid.id).readAsString()) as Map;
    expect((saved['prefs'] as Map)['look.theme'], 'rose');
    expect((saved['prefs'] as Map)['watch.progress'], '[{"id":7}]');

    await Profiles.prepare();
    expect(Profiles.askNow, isTrue);
  });

  test("a profile 1.0.8 set aside with everything: what is the device's comes back where it went missing", () async {
    SharedPreferences.setMockInitialValues({
      'vyse.profiles.list': json.encode([
        {'id': 'a', 'name': 'Ayman', 'color': 0},
        {'id': 'b', 'name': 'Kid', 'color': 1},
      ]),
      'vyse.profiles.active': 'b',
      'look.theme': 'kid',
    });
    await Directory('${dir.path}${Platform.pathSeparator}profiles').create(recursive: true);
    await fileOf('a').writeAsString(json.encode({
      'prefs': {'look.theme': 'ocean', 'iptv.portals': 'my portal', 'watch.progress': '[{"id":1}]'},
      'tokens': {},
      'outbox': null,
    }));
    await Profiles.prepare();
    await Profiles.swapTo('a');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('look.theme'), 'ocean');
    expect(prefs.getString('watch.progress'), '[{"id":1}]');
    expect(prefs.getString('iptv.portals'), 'my portal', reason: '1.0.8 had taken it away with the profile');
  });

  test('five at most; the one in use stays; removing all but one leaves plain VyseTV', () async {
    SharedPreferences.setMockInitialValues({});
    await Profiles.prepare();
    for (var i = 0; i < 4; i++) {
      expect(await Profiles.add('P$i', copySettings: false), isNotNull);
    }
    expect(Profiles.list.value.length, Profiles.most);
    expect(await Profiles.add('Too many'), isNull);
    expect(await Profiles.remove(Profiles.active.value!), isFalse, reason: 'the profile in use is switched away from first');
    for (final p in [...Profiles.list.value]) {
      if (p.id != Profiles.active.value) await Profiles.remove(p.id);
    }
    expect(Profiles.list.value, isEmpty);
  });
}
