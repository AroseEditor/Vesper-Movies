import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'platform/platform_detector.dart' show PlatformDetector;
import 'platform/tizen_tv.dart';

bool get isDesktopNative =>
    !kIsWeb &&
    !LinuxTv.isTv &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

bool get isMacNative => !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

bool get hasCustomWindowButtons => isDesktopNative && !isMacNative;

final macFullScreen = ValueNotifier<bool>(false);

final windowFullScreen = ValueNotifier<bool>(false);

class MacFullScreenScope extends InheritedNotifier<ValueNotifier<bool>> {
  MacFullScreenScope({super.key, required super.child}) : super(notifier: macFullScreen);

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<MacFullScreenScope>()?.notifier?.value ?? false;
}

enum FormFactor { phone, tablet, desktop }

bool get playersHaveVolume => !PlatformDetector.isTV();

bool get playersCanMinimize => !PlatformDetector.isTV();

final hideBottomBar = ValueNotifier<int>(0);

final fullWindow = ValueNotifier<int>(0);

class LayoutFrame extends InheritedWidget {
  const LayoutFrame({super.key, required this.inset, required super.child});
  final double inset;

  static LayoutFrame? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<LayoutFrame>();

  @override
  bool updateShouldNotify(LayoutFrame old) => old.inset != inset;
}

class Layout {
  static const railCollapsed = 72.0;
  static const railExpanded = 280.0;

  static FormFactor of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final w = size.width;
    if (w < 640) return FormFactor.phone;
    if (size.shortestSide < 520 &&
        (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
      return FormFactor.phone;
    }
    if (w < 1100) return FormFactor.tablet;
    return FormFactor.desktop;
  }

  static bool isPhone(BuildContext context) => of(context) == FormFactor.phone;

  static double inset(BuildContext context) => LayoutFrame.of(context)?.inset ?? switch (of(context)) {
        FormFactor.phone => 16,
        FormFactor.tablet => railCollapsed + 24,
        FormFactor.desktop => railCollapsed + 38,
      };

  static double topChrome(BuildContext context) => LayoutFrame.of(context) != null ? 0 : windowChrome(context);

  static double windowChrome(BuildContext context) {
    if (hasCustomWindowButtons) return 36;
    if (isMacNative) return MacFullScreenScope.of(context) ? 0 : 28;
    return MediaQuery.paddingOf(context).top;
  }
}
