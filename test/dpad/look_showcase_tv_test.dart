import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';

import 'bed/showcase.dart';
import 'harness.dart';

void main() {
  setUpAll(() => TvDetectionService.getInstance(forceTv: true));
  showcaseTests(TargetPlatform.android, const [Screens.tv]);
}
