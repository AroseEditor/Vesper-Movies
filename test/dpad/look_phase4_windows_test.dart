import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'bed/look_pages.dart';
import 'harness.dart';

void main() {
  setUpAll(() => Bed.boot(as: TargetPlatform.windows));
  testWidgets('phase 4 pages with focus on them', lookAtPhase4, variant: OnScreens(Screens.windows));
}
