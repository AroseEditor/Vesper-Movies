import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/layout.dart';
import 'package:vyse_tv/screens/shell/shell.dart';


final _layerBar = find.byWidgetPredicate((w) => w is Positioned && w.child is ExcludeFocus && (w.child as ExcludeFocus).child is WindowBar);

Widget _app(GlobalKey<NavigatorState> nav) => MaterialApp(
      navigatorKey: nav,
      navigatorObservers: [WindowBarLayer.pages],
      builder: (context, child) => WindowBarLayer(child: child!),
      home: const _OwnBar('home'),
    );

class _OwnBar extends StatelessWidget {
  const _OwnBar(this.name, {this.showBar = true});
  final String name;
  final bool showBar;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Stack(children: [
          Center(child: Text(name)),
          if (showBar) const Align(alignment: Alignment.topCenter, child: WindowBar()),
        ]),
      );
}

void main() {
  testWidgets('pages without their own bar get the layer\'s; pages with one keep theirs', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(_app(nav));
      await t.pumpAndSettle();
      expect(_layerBar, findsNothing, reason: 'the home page draws its own');

      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Center(child: Text('bare')))));
      await t.pumpAndSettle();
      expect(find.text('bare'), findsOneWidget);
      expect(_layerBar, findsOneWidget, reason: 'a page without a bar gets the layer\'s');

      showDialog<void>(context: nav.currentContext!, builder: (_) => const AlertDialog(content: Text('dialog')));
      await t.pumpAndSettle();
      expect(_layerBar, findsOneWidget);
      nav.currentState!.pop();
      await t.pumpAndSettle();

      windowFullScreen.value = true;
      await t.pump();
      expect(_layerBar, findsNothing);
      windowFullScreen.value = false;
      await t.pump();
      expect(_layerBar, findsOneWidget);

      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const _OwnBar('player')));
      await t.pumpAndSettle();
      expect(_layerBar, findsNothing);
      nav.currentState!.pushReplacement(MaterialPageRoute<void>(builder: (_) => const _OwnBar('player2', showBar: false)));
      await t.pumpAndSettle();
      expect(_layerBar, findsOneWidget, reason: 'a replacement page without a bar gets the layer\'s');
      nav.currentState!.pop();
      await t.pumpAndSettle();
      expect(find.text('bare'), findsOneWidget);
      expect(_layerBar, findsOneWidget);

      nav.currentState!.pop();
      await t.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(_layerBar, findsNothing, reason: 'back on a page with its own');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('never on a Mac: its own title bar stays as it is', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(_app(nav));
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Center(child: Text('bare')))));
      await t.pumpAndSettle();
      expect(find.text('bare'), findsOneWidget);
      expect(_layerBar, findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
