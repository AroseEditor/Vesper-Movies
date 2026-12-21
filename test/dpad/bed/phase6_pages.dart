import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/widgets/common.dart';

import '../harness.dart';

typedef Opener = Future<void> Function(WidgetTester t);

Future<void> pressOn(WidgetTester t, Finder control) async {
  await Bed.dpadMode(t);
  await Bed.focus(t, control);
  await Bed.ok(t);
  await Bed.settle(t, rounds: 4);
}

Future<void> _section(WidgetTester t, String id) async {
  await Bed.pumpShell(t);
  await Bed.openSection(t, id);
  await Bed.settle(t, rounds: 5);
}

Future<void> _liveTab(WidgetTester t, String tab) async {
  await _section(t, 'live');
  await pressOn(t, find.widgetWithText(Pressable, tab).first);
}

void takeKnownChannelPageError(WidgetTester t) {
  final e = t.takeException();
  if (e != null && !'$e'.contains('called during build')) throw e as Object;
}

final Map<String, Opener> phase6Pages = {
  'Anime': (t) => _section(t, 'anime'),
  'Anime, the filters': (t) async {
    await _section(t, 'anime');
    await pressOn(t, find.widgetWithText(Pressable, 'Filters'));
  },
  'Live TV, Matches': (t) => _liveTab(t, 'Matches'),
  'Live TV, Channels': (t) => _liveTab(t, 'Channels'),
  'Live TV, Portals': (t) => _liveTab(t, 'Portals'),
  'Live TV, Playlists': (t) => _liveTab(t, 'Playlists'),
  'Live TV, a channel’s page': (t) async {
    await _liveTab(t, 'Channels');
    for (var i = 0; i < 6 && !Bed.focused().contains('ChannelTile'); i++) {
      await Bed.down(t);
    }
    expect(Bed.focused(), contains('ChannelTile'));
    await Bed.ok(t);
    await Bed.settle(t, rounds: 5);
    takeKnownChannelPageError(t);
  },
  'Live TV, adding a portal': (t) async {
    await _liveTab(t, 'Portals');
    await pressOn(t, find.widgetWithText(Pressable, 'Add portal'));
  },
  'Downloads': (t) => _section(t, 'downloads'),
  'Servers': (t) => _section(t, 'servers'),
  'Servers, signing in to Jellyfin': (t) async {
    await _section(t, 'servers');
    await pressOn(t, find.widgetWithText(Pressable, 'Jellyfin').first);
    await Bed.realIo(t, until: () => Bed.lookedForServers);
  },
};
