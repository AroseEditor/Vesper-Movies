import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/interface_scale.dart';
import 'package:vyse_tv/data/app_settings.dart';

void main() {
  tearDown(() => AppSettings.uiScale.value = 100);

  for (final screen in const [Size(390, 844), Size(1280, 720)]) {
    for (final percent in InterfaceScale.steps) {
      testWidgets('$percent% on a ${screen.width.toInt()}x${screen.height.toInt()} screen: every corner and the middle answer taps', (t) async {
        t.view.physicalSize = screen;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        AppSettings.uiScale.value = percent;
        final tapped = <String>[];
        Widget spot(String name) => GestureDetector(
          key: ValueKey(name),
          behavior: HitTestBehavior.opaque,
          onTap: () => tapped.add(name),
          child: const SizedBox(width: 40, height: 40),
        );
        await t.pumpWidget(MaterialApp(
          builder: (context, child) => InterfaceScale(child: child!),
          home: Scaffold(
            body: Stack(children: [
              Positioned(left: 0, top: 0, child: spot('top left')),
              Positioned(right: 0, top: 0, child: spot('top right')),
              Positioned(left: 0, bottom: 0, child: spot('bottom left')),
              Positioned(right: 0, bottom: 0, child: spot('bottom right')),
              Center(child: spot('middle')),
            ]),
          ),
        ));

        final s = percent / 100;
        final laidOut = t.getSize(find.byType(Scaffold));
        expect(laidOut.width, moreOrLessEquals(screen.width / s, epsilon: .01));
        expect(laidOut.height, moreOrLessEquals(screen.height / s, epsilon: .01));
        final br = t.getRect(find.byKey(const ValueKey('bottom right')));
        expect(br.bottomRight.dx, moreOrLessEquals(screen.width, epsilon: .01));
        expect(br.bottomRight.dy, moreOrLessEquals(screen.height, epsilon: .01));
        expect(br.width, moreOrLessEquals(40 * s, epsilon: .01));

        await t.tapAt(Offset(screen.width - 1, screen.height - 1));
        await t.tapAt(Offset(1, screen.height - 1));
        await t.tapAt(Offset(screen.width - 1, 1));
        for (final name in ['top left', 'middle']) {
          await t.tap(find.byKey(ValueKey(name)));
        }
        expect(tapped, ['bottom right', 'bottom left', 'top right', 'top left', 'middle']);
      });
    }
  }
}
