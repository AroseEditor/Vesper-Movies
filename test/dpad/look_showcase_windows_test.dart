import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'bed/showcase.dart';
import 'harness.dart';

void main() => showcaseTests(TargetPlatform.windows, const [Screens.desktop, Screen('tablet', Size(900, 1100))]);
