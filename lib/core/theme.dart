import 'dart:async';
import 'dart:io' show Platform;

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../data/app_settings.dart';
import 'platform/platform_detector.dart' show PlatformDetector;
import 'tv_theme.dart';

class VesperColors {
  static ColorScheme _s = glowScheme(const Color(0xFFFFA53A), Brightness.dark);

  static bool use(ColorScheme scheme) {
    if (scheme == _s) return false;
    _s = scheme;
    return true;
  }

  static ColorScheme get scheme => _s;

  static bool get light => _s.brightness == Brightness.light;

  static Color get bg => _s.surface;
  static Color get surface => _s.surfaceContainer;
  static Color get surfaceHi => _s.surfaceContainerHigh;
  static const stroke = Color(0x00000000);
  static const strokeHi = Color(0x00000000);
  static Color get text => _s.onSurface;
  static Color get textDim => _s.onSurfaceVariant;
  static Color get textFaint => _s.outline;

  static Color pill(bool hovered, {Color rest = Colors.white, Color lit = const Color(0xFFE6E7EE)}) =>
      light ? (hovered ? Color.lerp(text, bg, .18)! : text) : (hovered ? lit : rest);
  static Color get onPill => light ? bg : Colors.black;

  static Color get textSoft => Color.lerp(text, textDim, .35)!;

  static Color get ink => light ? Colors.black : Colors.white;

  static Color get accent => _s.primary;

  static Color get accentHot => accent.toARGB32() == 0xFFFFA53A ? const Color(0xFFFF6A00) : deeper(accent);

  static Color get onAccent => _s.onPrimary;

  static const alert = Color(0xFFFF6B5B);

  static Color deeper(Color c) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withHue((hsl.hue - 10) % 360).withLightness((hsl.lightness - .08).clamp(0, 1)).toColor();
  }

  static const violet = Color(0xFF7A5CFF);
  static const star = Color(0xFFFFC23A);
}

abstract final class VesperDark {
  static const bg = BrandColors.dark;
  static const surface = Color(0xFF1E1E1E);
  static const surfaceHi = Color(0xFF262626);
  static const stroke = Color(0x00000000);
  static const strokeHi = Color(0x00000000);
  static const text = BrandColors.ink;
  static const textDim = Color(0xFFBDBDBD);
  static const textFaint = Color(0xFF8E8E8E);
  static const ink = Colors.white;
}

bool get classicLook => !AppSettings.solidStyle && !tvLook;

Duration tooltipWait([Duration pointer = const Duration(milliseconds: 500)]) => PlatformDetector.isTV() ? const Duration(days: 365) : pointer;

String? get appFont => defaultTargetPlatform == TargetPlatform.windows ? 'Segoe UI' : null;

ColorScheme schemeFor(Brightness brightness, {ColorScheme? system}) {
  final picked = AppSettings.theme;
  if (!AppSettings.solidStyle) return glowScheme(picked.color, brightness);
  if (picked.id != 'vyse') return _onBlack(ColorScheme.fromSeed(seedColor: picked.color, brightness: brightness));
  return _onBlack(system ?? monoScheme(brightness));
}

ColorScheme _onBlack(ColorScheme s) {
  final base = s.brightness == Brightness.dark ? blackScheme : monoScheme(Brightness.light);
  return s.copyWith(
    surface: base.surface,
    onSurface: base.onSurface,
    onSurfaceVariant: base.onSurfaceVariant,
    surfaceContainerLowest: base.surfaceContainerLowest,
    surfaceContainerLow: base.surfaceContainerLow,
    surfaceContainer: base.surfaceContainer,
    surfaceContainerHigh: base.surfaceContainerHigh,
    surfaceContainerHighest: base.surfaceContainerHighest,
    outline: base.outline,
    outlineVariant: base.outlineVariant,
  );
}

ColorScheme glowScheme(Color accent, Brightness brightness) {
  final tone = ColorScheme.fromSeed(seedColor: accent, brightness: brightness);
  if (brightness == Brightness.light) {
    final base = monoScheme(Brightness.light);
    return base.copyWith(
      primary: tone.primary,
      onPrimary: tone.onPrimary,
      primaryContainer: tone.primaryContainer,
      onPrimaryContainer: tone.onPrimaryContainer,
      secondaryContainer: Color.alphaBlend(tone.primary.withValues(alpha: .14), base.surfaceContainer),
      onSecondaryContainer: base.onSurface,
      inversePrimary: tone.inversePrimary,
    );
  }
  return blackScheme.copyWith(
    primary: accent,
    onPrimary: accent.computeLuminance() > .3 ? Colors.black : Colors.white,
    primaryContainer: tone.primaryContainer,
    onPrimaryContainer: tone.onPrimaryContainer,
    onSecondaryContainer: blackScheme.onSurface,
    inversePrimary: tone.inversePrimary,
  );
}

const blackScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFFFFA53A),
  onPrimary: Color(0xFF000000),
  primaryContainer: Color(0xFF5A3A12),
  onPrimaryContainer: Color(0xFFFFDDB5),
  secondary: Color(0xFFD6D6DB),
  onSecondary: Color(0xFF000000),
  secondaryContainer: Color(0xFF29292D),
  onSecondaryContainer: Color(0xFFF6F6F8),
  tertiary: Color(0xFFFFC23A),
  onTertiary: Color(0xFF000000),
  error: Color(0xFFFF6B5B),
  onError: Color(0xFF000000),
  surface: Color(0xFF000000),
  onSurface: Color(0xFFF6F6F8),
  onSurfaceVariant: Color(0xFFB1B1B8),
  surfaceContainerLowest: Color(0xFF000000),
  surfaceContainerLow: Color(0xFF0D0D0F),
  surfaceContainer: Color(0xFF141416),
  surfaceContainerHigh: Color(0xFF1D1D20),
  surfaceContainerHighest: Color(0xFF29292D),
  outline: Color(0xFF85858D),
  outlineVariant: Color(0xFF2C2C30),
  inverseSurface: Color(0xFFF6F6F8),
  onInverseSurface: Color(0xFF000000),
  inversePrimary: Color(0xFF8A4F00),
  scrim: Color(0xFF000000),
  shadow: Color(0xFF000000),
);

class SystemColors extends StatefulWidget {
  const SystemColors({super.key, required this.builder});
  final Widget Function(ColorScheme? light, ColorScheme? dark) builder;

  static bool get _asked =>
      !kIsWeb &&
      !tvLook &&
      !Platform.environment.containsKey('FLUTTER_TEST') &&
      switch (defaultTargetPlatform) {
        TargetPlatform.android || TargetPlatform.windows || TargetPlatform.macOS => true,
        _ => false,
      };

  @override
  State<SystemColors> createState() => _SystemColorsState();
}

class _SystemColorsState extends State<SystemColors> {
  ColorScheme? _light, _dark;

  @override
  void initState() {
    super.initState();
    if (SystemColors._asked) unawaited(_ask());
  }

  Future<void> _ask() async {
    try {
      final palette = await DynamicColorPlugin.getCorePalette();
      if (palette != null) {
        if (mounted) {
          setState(() {
            _light = palette.toColorScheme();
            _dark = palette.toColorScheme(brightness: Brightness.dark);
          });
        }
        return;
      }
    } catch (_) {}
    try {
      final accent = await DynamicColorPlugin.getAccentColor();
      if (accent != null && mounted) {
        setState(() {
          _light = ColorScheme.fromSeed(seedColor: accent);
          _dark = ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark);
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => widget.builder(_light, _dark);
}

ThemeData buildVyseTheme({Brightness brightness = Brightness.dark, ColorScheme? system}) {
  if (tvLook) return _tvTheme();
  final s = schemeFor(brightness, system: system);
  if (classicLook) return _classicTheme(s);
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: s,
    fontFamily: appFont,
    scaffoldBackgroundColor: s.surface,
    splashFactory: InkSparkle.splashFactory,
  );
  const pill = StadiumBorder();
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: s.onSurface, displayColor: s.onSurface),
    cardTheme: CardThemeData(
      color: s.surfaceContainerHighest,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: pill, minimumSize: const Size(64, 40))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: pill, minimumSize: const Size(64, 40))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: pill)),
    chipTheme: ChipThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
    dialogTheme: DialogThemeData(
      backgroundColor: s.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: s.surfaceContainerLow,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    popupMenuTheme: PopupMenuThemeData(color: s.surfaceContainer, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4))),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: s.surfaceContainer, indicatorColor: s.secondaryContainer, height: 80),
    navigationRailTheme: NavigationRailThemeData(backgroundColor: s.surface, indicatorColor: s.secondaryContainer),
    searchBarTheme: SearchBarThemeData(
      backgroundColor: WidgetStatePropertyAll(s.surfaceContainerHigh),
      elevation: const WidgetStatePropertyAll(0),
    ),
    listTileTheme: ListTileThemeData(iconColor: s.onSurfaceVariant),
    dividerTheme: DividerThemeData(color: s.outlineVariant),
    inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: s.surfaceContainerHighest),
    tooltipTheme: TooltipThemeData(waitDuration: tooltipWait()),
  );
}

ThemeData _classicTheme(ColorScheme s) {
  final base = ThemeData(
    brightness: s.brightness,
    useMaterial3: true,
    fontFamily: 'Inter',
    scaffoldBackgroundColor: s.surface,
    colorScheme: s,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: s.onSurface, displayColor: s.onSurface),
    tooltipTheme: TooltipThemeData(
      waitDuration: tooltipWait(),
      decoration: BoxDecoration(
        color: s.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      textStyle: TextStyle(color: s.onSurface, fontSize: 12, fontWeight: FontWeight.w500),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: s.surfaceContainerHigh,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: s.surfaceContainerHigh,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(34))),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: s.surfaceContainerHigh,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
  );
}

ColorScheme monoScheme(Brightness brightness) => brightness == Brightness.dark
    ? tvColorScheme()
    : const ColorScheme(
        brightness: Brightness.light,
        primary: Color(0xFF1F1F1F),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFE3E3E3),
        onPrimaryContainer: BrandColors.dark,
        secondary: Color(0xFF5E5E5E),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFE6E6E6),
        onSecondaryContainer: BrandColors.dark,
        tertiary: Color(0xFF5E5E5E),
        onTertiary: Color(0xFFFFFFFF),
        error: Color(0xFFBA1A1A),
        onError: Color(0xFFFFFFFF),
        surface: Color(0xFFFAFAFA),
        onSurface: BrandColors.dark,
        onSurfaceVariant: Color(0xFF474747),
        surfaceContainerLowest: Color(0xFFFFFFFF),
        surfaceContainerLow: Color(0xFFF4F4F4),
        surfaceContainer: Color(0xFFEEEEEE),
        surfaceContainerHigh: Color(0xFFE8E8E8),
        surfaceContainerHighest: Color(0xFFE2E2E2),
        outline: Color(0xFF777777),
        outlineVariant: Color(0xFFC6C6C6),
        inverseSurface: Color(0xFF2F2F2F),
        onInverseSurface: BrandColors.ink,
        inversePrimary: Color(0xFFC6C6C6),
        scrim: Colors.black,
        shadow: Colors.black,
      );

ThemeData _tvTheme() {
  final picked = AppSettings.theme;
  final scheme = AppSettings.solidStyle ? _onBlack(tvColorScheme(seed: picked.id == 'vyse' ? null : picked.color)) : glowScheme(picked.color, Brightness.dark);
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: AppSettings.solidStyle ? null : 'Inter',
    hoverColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    scaffoldBackgroundColor: scheme.surface,
    extensions: [tvThemeFor(scheme)],
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(hoverColor: Colors.transparent, focusColor: scheme.onSurface.withValues(alpha: .12), highlightColor: scheme.onSurface.withValues(alpha: .12)),
    ),
    tooltipTheme: TooltipThemeData(waitDuration: tooltipWait()),
  );
}

void rebuildForTheme() {
  void mark(Element e) {
    e.markNeedsBuild();
    e.visitChildren(mark);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(mark);
}

class VesperScrollBehavior extends MaterialScrollBehavior {
  const VesperScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
}
