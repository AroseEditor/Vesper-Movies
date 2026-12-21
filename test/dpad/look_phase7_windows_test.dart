import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'bed/look_pages.dart';
import 'harness.dart';

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.windows);
    await Bed.withContent();
  });
  testWidgets('phase 7 pages with focus on them', lookAtPhase7, variant: OnScreens(Screens.windows));
}
