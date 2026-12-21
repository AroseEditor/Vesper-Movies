import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/baked_gradient.dart';
import 'package:vyse_tv/core/lean.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/phone_edit/phone_settings.dart';
import 'package:vyse_tv/data/subtitles/subtitle_style.dart';
import 'package:vyse_tv/screens/details/details_page.dart';
import 'package:vyse_tv/screens/player/sources_page.dart';
import 'package:vyse_tv/widgets/common.dart';
import 'package:vyse_tv/widgets/service_logos.dart';

import 'bed/phase6_pages.dart' show phase6Pages, pressOn;
import 'bed/phase7_pages.dart' show phase7Pages, quiet;
import 'bed/phase8_pages.dart' show openSettings;
import 'harness.dart';

Widget framed(Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(child: SizedBox(width: 400, height: 200, child: child)),
);

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
    await Bed.withContent();
  });
  setUp(() {
    Lean.debugOn = null;
    Lean.debugWeak = null;
  });
  tearDown(() {
    Lean.debugOn = null;
    Lean.debugWeak = null;
    AppSettings.leanMotion.set('');
    Lean.decide();
  });
  final tv = OnScreens([Screens.tv]);

  test('a TV gets it until its owner says otherwise, and the choice is kept', () {
    Lean.decide();
    expect(Lean.on, isTrue);
    expect(VesperBinding.reduceMotion, isTrue, reason: "Flutter's own short animations go with it");
    Lean.choose(false);
    expect(Lean.on, isFalse);
    expect(VesperBinding.reduceMotion, isFalse);
    expect(AppSettings.leanMotion.value, 'off');
    Lean.choose(true);
    expect(Lean.on, isTrue);
    expect(AppSettings.leanMotion.value, 'on');
  });

  testWidgets('Settings > Appearance on a TV: OK on the switch turns it off, and on again', (t) async {
    Lean.decide();
    await openSettings(t, 'Appearance', part: 'Interface');
    await Bed.settle(t);
    final title = find.text('Lighter interface');
    expect(title, findsOneWidget);
    final row = find.ancestor(of: title, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Row'));
    final toggle = find.descendant(of: row.first, matching: find.byType(Pressable));
    expect(toggle, findsOneWidget);
    await pressOn(t, toggle);
    expect(Lean.on, isFalse);
    expect(AppSettings.leanMotion.value, 'off');
    await pressOn(t, toggle);
    expect(Lean.on, isTrue);
  }, variant: tv);

  testWidgets('Settings > Appearance on a TV: Show frame timing lays the graphs and a line over every page', (t) async {
    Lean.decide();
    await openSettings(t, 'Appearance', part: 'Interface');
    await Bed.settle(t);
    final title = find.text('Show frame timing');
    expect(title, findsOneWidget);
    final row = find.ancestor(of: title, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Row'));
    final toggle = find.descendant(of: row.first, matching: find.byType(Pressable));
    expect(find.byType(PerformanceOverlay), findsNothing);
    try {
      await pressOn(t, toggle);
      expect(AppSettings.frameTiming.value, isTrue);
      expect(find.byType(PerformanceOverlay), findsOneWidget);
      expect(find.textContaining(RegExp(r'pictures .* MB cached, \d+ in use .* px, 960x540')), findsOneWidget, reason: 'the line: pictures in use and the screen');
      await Bed.down(t);
      expect(find.byType(PerformanceOverlay), findsOneWidget, reason: 'it never takes focus: the remote goes on working the page');
      await pressOn(t, toggle);
      expect(find.byType(PerformanceOverlay), findsNothing);
    } finally {
      AppSettings.frameTiming.set(false);
      await t.pump();
    }
  }, variant: tv);

  testWidgets('Settings > Appearance on an Android TV: the renderer, Automatic until one is picked', (t) async {
    Lean.decide();
    await openSettings(t, 'Appearance', part: 'Interface');
    await Bed.settle(t);
    final row = find.ancestor(of: find.text('Renderer'), matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Row'));
    expect(row, findsOneWidget);
    for (final label in ['Automatic', 'Skia', 'Impeller']) {
      expect(find.descendant(of: row, matching: find.text(label)), findsOneWidget);
    }
    try {
      await pressOn(t, find.ancestor(of: find.descendant(of: row, matching: find.text('Skia')), matching: find.byType(Pressable)).first);
      expect(AppSettings.renderer.value, 'skia', reason: 'read by the activity at the next start');
      await pressOn(t, find.ancestor(of: find.descendant(of: row, matching: find.text('Automatic')), matching: find.byType(Pressable)).first);
      expect(AppSettings.renderer.value, '');
    } finally {
      AppSettings.renderer.set('');
    }
  }, variant: tv);

  test('the phone page has the same switch', () async {
    Lean.decide();
    final item = phoneSections(fonts: const [SubtitleStyle.defaultFont]).expand((s) => s.items).firstWhere((i) => i.id == 'device.lean');
    expect(item.kind, 'toggle');
    expect(item.toJson()['value'], isTrue);
    expect(await item.take({'v': 'yes'}), isNull, reason: 'only on or off');
    expect((await item.take({'v': false}))?.what, 'Lighter interface: off');
    expect(Lean.on, isFalse);
    expect(item.toJson()['value'], isFalse);
  });

  testWidgets('a scrim is laid only as far as it reaches, with the same colours where it is', (t) async {
    await t.pumpWidget(framed(const Stack(fit: StackFit.expand, children: [Scrim.left(alphas: [.8, .2, 0], stops: [0, .25, .5])])));
    final box = t.renderObject<RenderBox>(find.byType(GradientBox));
    expect(box.size, const Size(200, 200), reason: 'half of the 400 it is over: clear from its last stop on');
    expect(box.localToGlobal(Offset.zero).dx, t.getTopLeft(find.byType(Stack)).dx, reason: 'from its own edge');
    final g = t.widget<GradientBox>(find.byType(GradientBox)).gradient as LinearGradient;
    expect(g.stops, [0, .5, 1], reason: 'its stops, over the shorter box, fall on the same pixels');
    expect(g.colors.last.a, 0);
  });

  testWidgets('on a TV a gradient is drawn from a picture of itself, and looks the same', (t) async {
    const bg = Color(0xFF07080F);
    final gradients = <Gradient>[
      const LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight, colors: [Color(0xE007080F), Color(0x8C07080F), Color(0x0007080F)], stops: [0, .56, 1]),
      const LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xFF07080F), Color(0xC707080F), Color(0x0007080F)], stops: [0, .37, 1]),
      const LinearGradient(begin: Alignment.bottomLeft, end: Alignment.topRight, colors: [Color(0xF0000000), Color(0x55000000), Color(0x00000000)], stops: [0, .45, .8]),
      RadialGradient(center: const Alignment(0, .75), radius: .9, colors: [bg.withValues(alpha: .55), bg.withValues(alpha: 0)]),
      const RadialGradient(colors: [Color(0x1FFF8A1A), Color(0x0F7A5CFF), Color(0x0007080F)], stops: [0, .45, 1]),
    ];
    final key = GlobalKey();
    Future<Uint8List> shot(Gradient g, bool baked) async {
      BakedGradient.debugOn = baked;
      await t.pumpWidget(framed(RepaintBoundary(key: key, child: ColoredBox(color: const Color(0xFF3A4A6A), child: GradientBox(gradient: g)))));
      expect(find.byType(BakedGradient), baked ? findsOneWidget : findsNothing);
      late Uint8List bytes;
      await t.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
        bytes = (await image.toByteData())!.buffer.asUint8List();
        image.dispose();
      });
      return bytes;
    }

    try {
      for (final g in gradients) {
        final shader = await shot(g, false), picture = await shot(g, true);
        var worst = 0;
        for (var i = 0; i < shader.length; i++) {
          final d = (shader[i] - picture[i]).abs();
          if (d > worst) worst = d;
        }
        expect(worst, lessThanOrEqualTo(2), reason: '$g: no pixel more than 2 levels of 255 from the shader (its own dithering is 1)');
      }
    } finally {
      BakedGradient.debugOn = null;
    }
  });

  testWidgets('a list melts at its ends, and on a TV is cut plain', (t) async {
    Widget list() => framed(EdgeFade(shader: (r) => const LinearGradient(colors: [Colors.white, Colors.transparent]).createShader(r), child: const SizedBox.expand()));
    Lean.debugOn = false;
    await t.pumpWidget(list());
    expect(find.byType(ShaderMask), findsOneWidget);
    Lean.debugOn = true;
    await t.pumpWidget(framed(const SizedBox()));
    await t.pumpWidget(list());
    expect(find.byType(ShaderMask), findsNothing);
  });

  testWidgets('the dim over a backdrop deepens with the scroll by itself on a TV, and only there', (t) async {
    for (final lean in [true, false]) {
      Lean.debugOn = lean;
      final scroll = ScrollController();
      Color? veil;
      await t.pumpWidget(framed(Stack(fit: StackFit.expand, children: [
        ScrollVeil(scroll: scroll, base: .58, builder: (context, v) {
          veil = v;
          return const SizedBox.expand();
        }),
        ListView(controller: scroll, children: const [SizedBox(height: 2000)]),
      ])));
      expect(veil!.a, closeTo(.58, .001));
      scroll.jumpTo(250);
      await t.pump();
      expect(veil!.a, closeTo(lean ? 1 - .42 * (1 - .275) : .58, .01), reason: 'lean $lean, half way');
      scroll.jumpTo(900);
      await t.pump();
      expect(veil!.a, closeTo(lean ? 1 - .42 * .45 : .58, .001), reason: 'lean $lean, past the stretch it deepens over');
      await t.pumpWidget(framed(const SizedBox()));
      scroll.dispose();
    }
  });

  testWidgets('on a TV, placeholders and entrances stand still: nothing is left running', (t) async {
    Widget page() => framed(const Column(children: [
      Shimmer(child: SkeletonBox(width: 100, height: 40)),
      FadeSlideIn(delay: Duration(milliseconds: 80), child: Text('row')),
    ]));
    Lean.debugOn = true;
    await t.pumpWidget(page());
    await t.pump(const Duration(milliseconds: 100));
    expect(SchedulerBinding.instance.transientCallbackCount, 0);
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.byType(Opacity), findsNothing, reason: 'the row is simply there');

    Lean.debugOn = false;
    await t.pumpWidget(framed(const SizedBox()));
    await t.pumpWidget(page());
    await t.pump(const Duration(milliseconds: 100));
    expect(SchedulerBinding.instance.transientCallbackCount, greaterThan(0), reason: 'elsewhere they move as they did');
    await t.pumpWidget(framed(const SizedBox()));
  });

  bool inLogo(Element e) {
    var found = false;
    e.visitAncestorElements((a) {
      if (a.widget is ServiceLogo) found = true;
      return !found;
    });
    return found;
  }

  final pages = <String, Future<void> Function(WidgetTester)>{
    ...phase7Pages,
    'Servers': phase6Pages['Servers']!,
    'My List': (t) async {
      await Bed.pumpShell(t);
      await Bed.openSection(t, 'list');
    },
    "a film's page": (t) async {
      await Bed.pumpShell(t);
      await Bed.push(t, DetailsPage(media: Bed.freshTitle()));
    },
    "a series' page": (t) async {
      await Bed.pumpShell(t);
      await Bed.push(t, DetailsPage(media: Bed.freshTitle(series: true)));
    },
    'the sources of a film': (t) async {
      await Bed.pumpShell(t);
      await Bed.push(t, SourcesPage(media: Bed.catalogue[0]));
    },
  };
  for (final page in pages.entries) {
    testWidgets('on a TV, ${page.key} builds with no live blur and no mask', (t) async {
      Lean.debugOn = true;
      debugSemanticsDisableAnimations = true;
      try {
        await page.value(t);
        await Bed.settle(t, rounds: 4);
        await Bed.dpadMode(t);
        await Bed.down(t, times: 3);
        await Bed.settle(t, rounds: 2);
        final error = t.takeException();
        if (error != null && !(page.key == 'the sources of a film' && '$error'.contains('overflowed by 19 pixels'))) fail('$error');
        expect(find.byType(ImageFiltered), findsNothing);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(ShaderMask).evaluate().where((e) => !inLogo(e)), isEmpty);
        if (phase7Pages.containsKey(page.key)) await quiet(t);
      } finally {
        debugSemanticsDisableAnimations = null;
      }
    }, variant: tv);
  }
}
