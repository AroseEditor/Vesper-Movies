import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SliverConstraints, SliverGridLayout, SliverGridRegularTileLayout;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

import '../core/platform/apple_tv.dart';
import '../data/catalog/genre_mode.dart';
import '../data/net.dart' show defaultImageUserAgent, learnHotlinkReferer, netClient;
import '../core/layout.dart';
import '../core/look.dart';
import '../core/theme.dart';
import '../core/tv_theme.dart' show tvLook;
import 'm3.dart';
import 'tv.dart' show TvButton;
import '../dpad/dpad_root.dart' show backBindings;
import '../dpad/dpad_traversal.dart';
import '../dpad/input_mode_tracker.dart';
import 'common.dart';
import 'voice_search.dart';


double pageRight(BuildContext context) => Layout.isPhone(context) ? 16 : 40;

double pageBottom(BuildContext context) =>
    Layout.isPhone(context) ? 180 + MediaQuery.paddingOf(context).bottom : 110;

class PageGlow extends StatelessWidget {
  const PageGlow({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, required this.subtitle, this.trailing});
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final canPop = Navigator.of(context).canPop();
    final header = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (canPop) ...[
        Transform.translate(offset: const Offset(-8, 0), child: BackLink(onTap: () => Navigator.of(context).maybePop())),
        const SizedBox(height: 10),
      ],
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FadeSlideIn(
              offset: 10,
              child: Text(title,
                  style: Look.display(phone ? 34 : 44)),
            ),
            const SizedBox(height: 10),
            FadeSlideIn(
              delay: const Duration(milliseconds: 60),
              offset: 8,
              child: Text(subtitle, style: TextStyle(color: VesperColors.textDim, fontSize: 14, height: 1.35)),
            ),
          ]),
        ),
        ?trailing,
      ]),
    ]);
    return canPop && trailing != null ? DpadRail(child: header) : header;
  }
}

class BackLink extends StatelessWidget {
  const BackLink({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? TvButton.outlined(icon: Icons.chevron_left_rounded, label: 'Back', onTap: onTap)
      : M3Button(icon: Icons.arrow_back_rounded, label: 'Back', onTap: onTap, kind: M3Kind.text);

  Widget _vyse(BuildContext context) => Pressable(
        onTap: onTap,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.fromLTRB(6, 5, 12, 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Look.chip),
            color: hovered ? Look.fillHover : Colors.transparent,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.chevron_left_rounded, size: 20, color: hovered ? VesperColors.text : VesperColors.textDim),
            Text('Back',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: hovered ? VesperColors.text : VesperColors.textDim)),
          ]),
        ),
      );
}

class VesperSearchField extends StatefulWidget {
  const VesperSearchField({
    super.key,
    required this.controller,
    required this.hint,
    this.busy = false,
    this.onSubmit,
    this.autofocus = false,
    this.height,
  });

  final TextEditingController controller;
  final String hint;
  final bool busy;
  final ValueChanged<String>? onSubmit;
  final bool autofocus;
  final double? height;

  @override
  State<VesperSearchField> createState() => _VyseSearchFieldState();
}

class _VyseSearchFieldState extends State<VesperSearchField> {
  final _focus = FocusNode();
  bool _focused = false;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() => _focused = _focus.hasFocus));
    widget.controller.addListener(_changed);
    if (widget.autofocus) {
      Future.delayed(const Duration(milliseconds: 350), () {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _focus.dispose();
    super.dispose();
  }

  void _clear() {
    widget.controller.clear();
    widget.onSubmit?.call('');
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final hasText = widget.controller.text.isNotEmpty;
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: _focus.requestFocus,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          height: widget.height ?? (phone ? 48 : 52),
          padding: EdgeInsets.symmetric(horizontal: (widget.height ?? 52) < 46 ? 12 : 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular((widget.height ?? 52) < 46 ? Look.control : 20),
            color: VesperColors.ink.withValues(alpha: _focused ? .16 : (_hovered ? .11 : .08)),
          ),
          child: Row(children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: widget.busy
                  ? SizedBox.square(
                      key: ValueKey('busy'),
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent),
                    )
                  : Icon(Icons.search_rounded,
                      key: const ValueKey('icon'), size: 20, color: _focused ? VesperColors.text : VesperColors.textDim),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: CallbackShortcuts(
                bindings: backBindings(() {
                  if (hasText) {
                    _clear();
                  } else if (InputModeTracker.currentMode != InputMode.keyboard || !Dpad.stepOut(_focus)) {
                    _focus.unfocus();
                  }
                }),
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focus,
                  textInputAction: TextInputAction.search,
                  onSubmitted: widget.onSubmit,
                  cursorColor: VesperColors.accent,
                  cursorWidth: 2,
                  cursorRadius: const Radius.circular(2),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: VesperColors.text),
                  decoration: InputDecoration.collapsed(
                    hintText: widget.hint,
                    hintStyle: TextStyle(fontSize: 15, color: VesperColors.textFaint),
                  ),
                ),
              ),
            ),
            AnimatedScale(
              scale: hasText ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              child: Pressable(
                onTap: _clear,
                tooltip: 'Clear (Esc)',
                focusable: hasText,
                builder: (context, hovered, _) => AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: VesperColors.ink.withValues(alpha: hovered ? .2 : .1)),
                  child: const Icon(Icons.close_rounded, size: 15),
                ),
              ),
            ),
            if (VoiceSearch.offered) ...[
              const SizedBox(width: 8),
              VoiceSearchButton(controller: widget.controller, onHeard: widget.onSubmit, prompt: widget.hint),
            ],
          ]),
        ),
      ),
    );
  }
}

class FilterChipPill extends StatelessWidget {
  const FilterChipPill({super.key, required this.label, required this.selected, required this.onTap, this.icon, this.tab = false});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  final bool tab;

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) {
    if (!tvLook) return M3Chip(label: label, selected: selected, icon: icon, onTap: onTap, autofocusFallback: tab && selected);
    return Pressable(
      onTap: onTap,
      autofocusFallback: tab && selected,
      builder: (context, hovered, pressed) {
        final fg = selected ? Colors.black : (hovered ? VesperColors.text : VesperColors.textDim);
        return AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.fromLTRB(icon == null ? 14 : 11, 8, 14, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: selected ? Colors.white : VesperColors.ink.withValues(alpha: hovered ? .1 : 0),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 6)],
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: fg))),
          ]),
        );
      },
    );
  }

  Widget _vyse(BuildContext context) => Pressable(
        onTap: onTap,
        autofocusFallback: tab && selected,
        builder: (context, hovered, pressed) {
          final fg = selected ? VesperColors.onPill : (hovered ? VesperColors.text : VesperColors.textDim);
          return AnimatedScale(
            scale: pressed ? .94 : 1,
            duration: const Duration(milliseconds: 120),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.fromLTRB(icon == null ? 14 : 11, 8, 14, 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                color: selected ? VesperColors.pill(false) : VesperColors.ink.withValues(alpha: hovered ? .1 : 0),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 6)],
                Flexible(
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 220),
                    style: DefaultTextStyle.of(context).style.merge(TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: fg)),
                    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false),
                  ),
                ),
              ]),
            ),
          );
        },
      );
}

class GenreChip extends StatelessWidget {
  const GenreChip({super.key, required this.label, required this.mode, required this.onTap});
  final String label;
  final GenreMode mode;
  final VoidCallback onTap;

  static Color tone(GenreMode mode) => switch (mode) {
        GenreMode.or => VesperColors.light ? const Color(0xFFB7791F) : const Color(0xFFF5C451),
        GenreMode.and => VesperColors.light ? const Color(0xFF15803D) : const Color(0xFF4ADE80),
        GenreMode.not => VesperColors.light ? const Color(0xFFDC2626) : const Color(0xFFF87171),
        GenreMode.off => VesperColors.textDim,
      };

  static IconData? mark(GenreMode mode) => switch (mode) {
        GenreMode.or => Icons.check_rounded,
        GenreMode.and => Icons.add_rounded,
        GenreMode.not => Icons.remove_rounded,
        GenreMode.off => null,
      };

  static String words(GenreMode mode) => switch (mode) {
        GenreMode.or => 'any of',
        GenreMode.and => 'must have',
        GenreMode.not => 'excluded',
        GenreMode.off => 'off',
      };

  @override
  Widget build(BuildContext context) {
    final on = mode != GenreMode.off;
    final tone = GenreChip.tone(mode);
    final icon = mark(mode);
    return Semantics(
      value: words(mode),
      child: Pressable(
        onTap: onTap,
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .93 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.fromLTRB(on ? 7 : 10, 6, 10, 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Look.chip),
              color: on ? tone.withValues(alpha: hovered ? .3 : .2) : Look.fillFor(hovered),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 14, color: tone), const SizedBox(width: 3)],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: on ? tone : (hovered ? VesperColors.text : VesperColors.textDim),
                  decoration: mode == GenreMode.not ? TextDecoration.lineThrough : null,
                  decorationColor: tone,
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class GenreLegend extends StatelessWidget {
  const GenreLegend({super.key});

  @override
  Widget build(BuildContext context) {
    Widget item(GenreMode m, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(GenreChip.mark(m), size: 13, color: GenreChip.tone(m)),
          const SizedBox(width: 2),
          Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: GenreChip.tone(m))),
        ]);
    return Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(tvLook ? 'OK on a genre:' : 'Tap a genre:', style: TextStyle(fontSize: 11, color: VesperColors.textFaint)),
      item(GenreMode.or, 'Any (OR)'),
      item(GenreMode.and, 'Must have (AND)'),
      item(GenreMode.not, 'Exclude (NOT)'),
    ]);
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.body, this.action});
  final IconData icon;
  final String title;
  final String body;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) => FadeSlideIn(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 60, horizontal: 24),
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 34, color: VesperColors.textFaint),
              const SizedBox(height: 16),
              Text(title, textAlign: TextAlign.center, style: Look.heading),
              const SizedBox(height: 6),
              Text(body, textAlign: TextAlign.center, style: TextStyle(color: VesperColors.textDim, fontSize: 14, height: 1.45)),
              if (action != null) ...[
                const SizedBox(height: 16),
                PillButton(label: action!.$1, icon: Icons.refresh_rounded, onTap: action!.$2),
              ],
            ]),
          ),
        ),
      );
}

class NetImage extends StatelessWidget {
  const NetImage({super.key, required this.url, this.fit = BoxFit.cover, this.fallback = Icons.image_not_supported_outlined, this.decodeWidth, this.aspect});
  final String? url;
  final BoxFit fit;
  final IconData fallback;

  final int? decodeWidth;

  final double? aspect;

  static int? decodeWidthFor(BuildContext context, double shown, {int most = 1440}) =>
      shown.isFinite && shown > 0 ? (((shown * MediaQuery.devicePixelRatioOf(context)) / 96).ceil() * 96).clamp(96, most) : null;

  static final _widths = <String, List<int>>{};

  static int? note(String url, int? width) {
    if (width == null) return null;
    final list = _widths.remove(url) ?? <int>[];
    if (!list.contains(width)) list.add(width);
    if (list.length > 3) list.removeAt(0);
    _widths[url] = list;
    if (_widths.length > 400) _widths.remove(_widths.keys.first);
    return width;
  }

  static ImageProvider? decodedCopy(String url, {int? except = -1}) {
    final cache = PaintingBinding.instance.imageCache;
    ImageProvider? best;
    var widest = -1;
    for (final w in <int?>[null, ...?_widths[url]]) {
      if (w == except) continue;
      final size = w ?? 1 << 30;
      if (size <= widest) continue;
      final provider = ResizeImage.resizeIfNeeded(w, null, CachedNetworkImageProvider(url, headers: effectiveHeaders(url)));
      var held = false;
      provider.obtainKey(ImageConfiguration.empty).then((key) {
        final s = cache.statusForKey(key);
        held = s.keepAlive || (s.live && !s.pending);
      });
      if (held) {
        best = provider;
        widest = size;
      }
    }
    return best;
  }

  static ImageProvider copyFor(BuildContext context, String url, double shown) =>
      decodedCopy(url) ??
      ResizeImage.resizeIfNeeded(decodeWidthFor(context, shown), null, CachedNetworkImageProvider(url, headers: effectiveHeaders(url)));

  static void installCache() {
    CachedNetworkImageProvider.defaultCacheManager = VesperImageCacheManager.instance;
  }

  static bool _wide(String url) => url.contains('ytimg.com/');

  static File? Function(String url)? localFile;

  static Map<String, String>? Function(String url)? get headersFor => netImageHeadersFor;
  static set headersFor(Map<String, String>? Function(String url)? f) => netImageHeadersFor = f;

  static Map<String, String>? effectiveHeaders(String u) => netImageHeaders(u);

  static Map<String, String>? _effectiveHeaders(String u) => netImageHeaders(u);

  @override
  Widget build(BuildContext context) {
    final empty = ColoredBox(
      color: VesperColors.surface,
      child: Center(child: Icon(fallback, color: VesperColors.textFaint, size: 22)),
    );
    if (url == null || url!.isEmpty) return empty;
    final u = url!;
    if (localFile != null && u.startsWith('vyse-book://')) {
      final file = localFile!(u);
      if (file == null) return empty;
      return LayoutBuilder(
        builder: (context, c) => Image.file(
          file,
          fit: fit,
          cacheWidth: decodeWidth ?? decodeWidthFor(context, c.maxWidth.isFinite ? c.maxWidth : 800),
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => empty,
        ),
      );
    }
    Widget image(int? width) {
      note(u, width);
      return CachedNetworkImage(
        imageUrl: u,
        httpHeaders: _effectiveHeaders(u),
        fit: fit,
        memCacheWidth: width,
        fadeInDuration: const Duration(milliseconds: 300),
        placeholder: (_, _) {
          final copy = decodedCopy(u, except: width);
          return copy == null ? ColoredBox(color: VesperColors.surface) : Image(image: copy, fit: fit);
        },
        errorWidget: (_, _, _) => empty,
      );
    }

    if (decodeWidth != null) return image(decodeWidth);
    final a = aspect ?? (_wide(u) ? 16 / 9 : 0);
    return LayoutBuilder(
      builder: (context, c) => image(decodeWidthFor(context, math.max(c.maxWidth, fit == BoxFit.cover && c.maxHeight.isFinite ? c.maxHeight * a : 0))),
    );
  }
}

Widget captionedGrid({
  required double maxWidth,
  required double aspect,
  required double caption,
  required int itemCount,
  required IndexedWidgetBuilder itemBuilder,
  double spacing = 12,
  double runSpacing = 16,
}) =>
    SliverGrid.builder(
      gridDelegate: _CaptionedGridDelegate(maxWidth: maxWidth, aspect: aspect, caption: caption, spacing: spacing, runSpacing: runSpacing),
      itemCount: itemCount,
      itemBuilder: itemBuilder,
    );

class _CaptionedGridDelegate extends SliverGridDelegate {
  const _CaptionedGridDelegate({required this.maxWidth, required this.aspect, required this.caption, required this.spacing, required this.runSpacing});
  final double maxWidth, aspect, caption, spacing, runSpacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final cross = constraints.crossAxisExtent;
    final cols = math.max(1, ((cross + spacing) / (maxWidth + spacing)).ceil());
    final w = math.max(0.0, cross - spacing * (cols - 1)) / cols;
    final h = w * aspect + caption;
    return SliverGridRegularTileLayout(
      crossAxisCount: cols,
      mainAxisStride: h + runSpacing,
      crossAxisStride: w + spacing,
      childMainAxisExtent: h,
      childCrossAxisExtent: w,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(_CaptionedGridDelegate old) =>
      old.maxWidth != maxWidth || old.aspect != aspect || old.caption != caption || old.spacing != spacing || old.runSpacing != runSpacing;
}

class VesperImageFileService extends HttpFileService {
  VesperImageFileService({http.Client? httpClient}) : super(httpClient: httpClient ?? netClient);

  @override
  Future<FileServiceResponse> get(String url, {Map<String, String>? headers}) async {
    final extra = netImageHeaders(url);
    final merged = extra == null ? headers : <String, String>{...extra, ...?headers};
    final res = await super.get(url, headers: merged);
    if (res.statusCode == 403 || res.statusCode == 401) {
      final uri = Uri.tryParse(url);
      final hasReferer = merged?.keys.any((k) => k.toLowerCase() == 'referer') ?? false;
      if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && !hasReferer) {
        unawaited(res.content.drain<void>().catchError((Object _) {}));
        final ref = '${uri.origin}/';
        final hasUa = merged?.keys.any((k) => k.toLowerCase() == 'user-agent') ?? false;
        final retryHeaders = <String, String>{
          ...?merged,
          'Referer': ref,
          if (!hasUa) 'User-Agent': defaultImageUserAgent,
        };
        final retry = await super.get(url, headers: retryHeaders);
        if (retry.statusCode >= 200 && retry.statusCode < 300) {
          learnHotlinkReferer(uri.host, ref);
        }
        return retry;
      }
    }
    return res;
  }
}

class VesperImageCacheManager extends CacheManager with ImageCacheManager {
  VesperImageCacheManager._()
      : super(AppleTv.cacheConfig(DefaultCacheManager.key, fileService: VesperImageFileService()));

  static final VesperImageCacheManager instance = VesperImageCacheManager._();
}
