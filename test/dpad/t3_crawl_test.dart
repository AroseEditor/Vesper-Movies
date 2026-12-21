import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/dpad/dpad_traversal.dart';

import 'bed/phase7_pages.dart' show quiet;
import 'bed/walker.dart';
import 'harness.dart';

const _sections = ['home', 'discover', 'search', 'movies', 'tv', 'top', 'list', 'history', 'anime', 'live', 'downloads', 'servers', 'manga', 'music', 'audiobooks'];

String _kind(String label) => label.replaceAll(RegExp(r" '[^']*'"), '').replaceAll(RegExp(r' under "[^"]*"'), '');

String? _notPressed(String label) {
  if (RegExp(r'_RailItem|_RailProfile|_BottomItem').hasMatch(label)) return 'the navbar (each section is crawled by itself)';
  if (label.contains('WindowBar')) return 'the window’s own buttons';
  if (RegExp(r"'(Play|Resume|Watch|Listen|Read|Start|Continue)\b|PlayKey|ContinueWatching|_Continue|ChannelTile|_MatchCard|_TrackRow|_SongRow|SongTile|TrackTile|_QueueRow|_EpisodeCard|_ChapterRow|_DownloadRow|DownloadCard|_BookCard|AudiobookCard|_Recent|RecentTile|PlayBubble|_Deck|_ResumeCard").hasMatch(label)) {
    return 'starts something playing (its player is walked by its own phase’s tests)';
  }
  return null;
}

final _walked = <String>{};

(Route<dynamic>?, FocusScopeNode?) _where() {
  final node = FocusManager.instance.primaryFocus;
  final context = node?.context;
  if (node == null || context == null) return (null, null);
  return (ModalRoute.of(context), node is FocusScopeNode ? node : node.nearestScope);
}

final Set<String> _appClasses = {
  for (final root in const ['lib/screens', 'lib/widgets'])
    for (final f in Directory(root).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')))
      for (final m in RegExp(r'^class (\w+)', multiLine: true).allMatches(f.readAsStringSync())) m.group(1)!,
};

String _name() {
  final node = FocusManager.instance.primaryFocus;
  final context = node?.context;
  if (node == null || context == null) return 'nothing';
  final inMenu = Dpad.menuOf(node) != null;
  String? named, outer;
  context.visitAncestorElements((e) {
    if (e.widget is Navigator) return false;
    final n = e.widget.runtimeType.toString().split('<').first;
    if (_appClasses.contains(n)) {
      outer = n;
      if (RegExp(r'(Page|Shell|Sheet|Dialog|Menu|Picker|Panel|Box|View)$').hasMatch(n)) {
        named = n;
        if (inMenu) return false;
      }
    }
    return true;
  });
  if (named == null && outer == null) {
    context.visitAncestorElements((e) {
      if (e.widget is Navigator) return false;
      final n = e.widget.runtimeType.toString().split('<').first;
      if (RegExp(r'^(AlertDialog|Dialog|SimpleDialog|BottomSheet|_PopupMenu)$').hasMatch(n)) named = n.replaceAll('_', '');
      return true;
    });
  }
  return named ?? outer ?? ModalRoute.of(context)?.runtimeType.toString().split('<').first ?? describeStop(FocusManager.instance.primaryFocus!).$2;
}

FocusNode? _find(WidgetTester t, bool Function(String id, String label) wanted) {
  FocusNode? found;
  void visit(Element e) {
    if (found != null) return;
    final w = e.widget;
    if (w is Focus) {
      final node = w.focusNode;
      if (node != null && node.context != null && Dpad.isStop(node) && !node.rect.isEmpty) {
        final (id, label) = describeStop(node);
        if (wanted(id, label)) found = node;
      }
    }
    e.visitChildren(visit);
  }

  t.binding.rootElement!.visitChildren(visit);
  return found;
}

Future<void> _open(WidgetTester t, String section) async {
  await Bed.pumpShell(t);
  if (section != 'home') await Bed.openSection(t, section);
  await Bed.settle(t, rounds: 5);
  await Bed.dpadMode(t);
  await Bed.settle(t, rounds: 2);
}

Future<void> _crawl(WidgetTester t, String section, List<String> problems, List<String> map) async {
  await _open(t, section);

  final walk = await Walker(t, settle: () => Bed.settle(t, rounds: 1)).run(maxPresses: 4000);
  for (final p in walk.problems) {
    problems.add('$section: $p');
  }
  map.add('$section: walked ${walk.places.length} places in ${walk.presses} presses${walk.finished ? '' : ' (not to the end)'}');

  final kinds = <String, Place>{};
  for (final p in walk.places.values) {
    final why = _notPressed(p.label);
    if (why != null) {
      if (!why.startsWith('the navbar') && !why.startsWith('the window')) kinds.putIfAbsent('skip ${_kind(p.label)}', () => p);
      continue;
    }
    kinds.putIfAbsent(_kind(p.label), () => p);
  }

  for (final entry in kinds.entries) {
    final place = entry.value;
    if (entry.key.startsWith('skip ')) {
      map.add('$section:   not pressed: ${place.label}: ${_notPressed(place.label)}');
      continue;
    }
    var node = _find(t, (id, _) => id == place.id) ?? _find(t, (_, label) => _kind(label) == entry.key);
    if (node == null) {
      final y = double.tryParse(RegExp(r'@-?\d+,(-?\d+) ').firstMatch(place.id)?.group(1) ?? '');
      if (y != null) {
        for (final s in t.stateList<ScrollableState>(find.byType(Scrollable))) {
          final p = s.position;
          if (p.axis == Axis.vertical && p.hasContentDimensions) p.jumpTo((y - 200).clamp(p.minScrollExtent, p.maxScrollExtent));
        }
        await Bed.settle(t, rounds: 3);
        node = _find(t, (id, _) => id == place.id) ?? _find(t, (_, label) => _kind(label) == entry.key);
      }
    }
    if (node == null) {
      await t.pumpWidget(const SizedBox());
      await Bed.settle(t, rounds: 2);
      await _open(t, section);
      node = _find(t, (id, _) => id == place.id) ?? _find(t, (_, label) => _kind(label) == entry.key);
    }
    if (node == null) {
      map.add('$section:   gone before its turn: ${place.label}');
      continue;
    }
    node.requestFocus();
    await Bed.settle(t, rounds: 2);
    if (!node.hasPrimaryFocus) {
      map.add('$section:   could not be given focus: ${place.label}');
      continue;
    }
    if (node.context?.findAncestorWidgetOfExactType<EditableText>() != null) continue;
    final from = describeStop(node).$2;
    final (routeWas, scopeWas) = _where();
    final sectionNav = Bed.sectionNavigator(t);

    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump(const Duration(milliseconds: 100));
    await Bed.settle(t, rounds: 4);
    final threw = t.takeException();
    if (threw != null) problems.add('$section: OK on $from threw: ${'$threw'.split('\n').first}');

    var (routeNow, scopeNow) = _where();
    if (identical(routeNow, routeWas) && identical(scopeNow, scopeWas)) {
      map.add('$section:   OK on $from: did its work where it is');
      continue;
    }
    final what = _name();
    final inside = FocusManager.instance.primaryFocus;
    final page = !identical(routeNow, routeWas) && routeNow?.navigator != null && identical(routeNow!.navigator, sectionNav);
    if (_walked.add(what)) {
      final menu = inside == null ? null : Dpad.menuOf(inside);
      final sub = await Walker(t, settle: () => Bed.settle(t, rounds: 1), isNavbar: page ? null : (_) => true, within: menu).run(maxPresses: 1500);
      map.add('$section:   OK on $from: opened $what, walked ${sub.places.length} places${sub.finished ? '' : ' (not to the end)'}, ${sub.problems.length} problem(s)');
      for (final p in sub.problems) {
        if (sub.finished || !p.startsWith('R2')) problems.add('$section > $what (OK on $from): $p');
      }
    } else {
      map.add('$section:   OK on $from: opened $what (walked before)');
    }

    if (inside != null && (inside.context?.mounted ?? false) && inside.canRequestFocus) {
      inside.requestFocus();
      await Bed.settle(t, rounds: 2);
    }
    for (var i = 0; i < 6; i++) {
      (routeNow, scopeNow) = _where();
      if (identical(routeNow, routeWas)) break;
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump(const Duration(milliseconds: 100));
      await Bed.settle(t, rounds: 3);
      final e = t.takeException();
      if (e != null) problems.add('$section > $what: Back threw: ${'$e'.split('\n').first}');
    }
    (routeNow, scopeNow) = _where();
    if (!identical(routeNow, routeWas)) {
      problems.add('$section > $what (OK on $from): six presses of Back did not return to the page it was opened from (focus is on ${Bed.focused()})');
      return;
    }
    if (!identical(scopeNow, scopeWas)) {
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await Bed.settle(t, rounds: 3);
    }
    final back = FocusManager.instance.primaryFocus;
    if (back == null || !Dpad.isRest(back)) {
      problems.add('$section > $what: R1 after Back, focus is on nothing');
    } else if (!identical(back, node)) {
      final now = Dpad.isStop(back) ? describeStop(back).$2 : (back.debugLabel ?? 'a surface');
      if (node.context?.mounted ?? false) {
        problems.add('$section > $what: R6 Back returned to $now, not to $from');
      } else {
        map.add('$section:     (the control it opened from is gone after Back; focus is on $now)');
      }
    }
  }
}

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.windows);
    await Bed.withContent();
  });

  for (final section in _sections) {
    testWidgets('crawl: $section', (t) async {
      Bed.watchdog.clear();
      final problems = <String>[];
      final map = <String>[];
      await _crawl(t, section, problems, map);
      for (final line in map) {
        debugPrint('CRAWL $line', wrapWidth: 4000);
      }
      for (final line in Bed.watchdog) {
        debugPrint('CRAWL WATCHDOG $section: $line', wrapWidth: 4000);
      }
      for (final p in problems) {
        debugPrint('CRAWL PROBLEM $p', wrapWidth: 4000);
      }
      await t.pumpWidget(const SizedBox());
      await quiet(t);
      expect(problems, isEmpty, reason: 'the crawl of $section');
    }, variant: OnScreens([Screens.laptop]));
  }
}
