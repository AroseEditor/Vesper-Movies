import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/baked_gradient.dart';
import '../core/layout.dart';
import '../core/look.dart';
import '../core/nav.dart';
import '../core/logs/perf.dart';
import '../core/theme.dart';
import '../core/lean.dart';
import '../core/platform/tizen_tv.dart' show LinuxTv;
import '../core/tv_theme.dart';
import '../data/app_settings.dart';
import '../data/catalog/tmdb.dart';
import '../screens/player/player_page.dart';

import '../data/trackers/tracker_hub.dart';
import '../core/platform/platform_detector.dart' show PlatformDetector;
import '../dpad/input_mode_tracker.dart' show InputMode, InputModeTracker;
import 'ambient.dart';
import 'common.dart';
import 'section_chrome.dart' show NetImage;
import 'm3.dart';
import 'tv.dart';

const _ease = Curves.easeInOutCubic;
const _morph = Duration(milliseconds: 720);

class HeroCarousel extends StatefulWidget {
  const HeroCarousel({
    super.key,
    required this.items,
    required this.scroll,
    required this.immersive,
    required this.height,
  });

  final List<Media> items;
  final ScrollController scroll;
  final bool immersive;
  final double height;

  static EdgeInsets frame(BuildContext context) {
    final phone = Layout.isPhone(context);
    return EdgeInsets.fromLTRB(
      phone ? 12 : Layout.railCollapsed + 10,
      Layout.topChrome(context) + (phone ? 6 : (hasCustomWindowButtons ? 2 : 14)),
      phone ? 12 : 22,
      phone ? 16 : 20,
    );
  }

  static double corner(BuildContext context) => Layout.isPhone(context) ? 30 : (tvLook ? 24 : Look.sheet);

  @override
  State<HeroCarousel> createState() => HeroCarouselState();
}

class HeroCarouselState extends State<HeroCarousel> {
  static Duration get _slide => !tvLook ? const Duration(seconds: 9) : Duration(seconds: Lean.weak ? 8 : 5);
  int _index = 0;
  Timer? _auto;

  bool _held = false;

  void _onFocus(bool on) {
    if (!tvLook || on == _held) return;
    _held = on;
    on ? _auto?.cancel() : _schedule();
  }

  @override
  void initState() {
    super.initState();
    for (final m in widget.items) {
      HomeFeed.instance.logo(m).ignore();
    }
    _schedule();
  }

  bool _phoneArtWarmed = false;

  void _light() => Ambient.show(context, widget.items[_index].backdrop('w780') ?? widget.items[_index].poster());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _light();
    if (!_phoneArtWarmed && Layout.isPhone(context)) {
      _phoneArtWarmed = true;
      for (final m in widget.items) {
        HomeFeed.instance.phoneArt(m).ignore();
      }
    }
  }

  @override
  void dispose() {
    _auto?.cancel();
    super.dispose();
  }

  void _schedule() {
    _auto?.cancel();
    if (_held) return;
    _auto = Timer(_slide, _autoNext);
  }

  void _autoNext() {
    final s = widget.scroll;
    if (Lean.on && s.hasClients && s.offset >= widget.height) return _schedule();
    next();
  }

  void next() => go(_index + 1);
  void prev() => go(_index - 1);

  void go(int i) {
    if (!mounted) return;
    final n = widget.items.length;
    perfMark('slide ${(i % n + n) % n}');
    setState(() => _index = (i % n + n) % n);
    _light();
    _schedule();
    final phone = Layout.isPhone(context);
    final nextMedia = widget.items[(_index + 1) % n];
    void warm(String? url) {
      if (url == null || !mounted) return;
      precacheImage(ResizeImage(CachedNetworkImageProvider(url, headers: NetImage.effectiveHeaders(url)), width: screenDecodeWidth(context)), context);
    }

    if (phone) {
      HomeFeed.instance.phoneArt(nextMedia).then((u) => warm(u ?? nextMedia.backdrop('w780')));
    } else {
      warm(nextMedia.backdrop(backdropSize));
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final ff = Layout.of(context);
    final phone = ff == FormFactor.phone;
    final centered = phone || widget.immersive;
    final m = widget.items[_index];

    final inset = Layout.inset(context);
    final tv = tvLook;
    final frame = widget.immersive ? EdgeInsets.zero : HeroCarousel.frame(context);
    final available = size.width - frame.horizontal - (phone ? 40 : 96);
    final blockW = math.min(available, centered ? 660.0 : 600.0);

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      child: GestureDetector(
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v.abs() > 200) v < 0 ? next() : prev();
      },
      child: AnimatedContainer(
        duration: _morph,
        curve: _ease,
        height: widget.height,
        padding: frame,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: widget.immersive ? 0 : HeroCarousel.corner(context)),
          duration: _morph,
          curve: _ease,
          builder: (context, r, child) => ClipRRect(borderRadius: BorderRadius.circular(r), child: child),
          child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              child: ListenableBuilder(
                listenable: widget.scroll,
                builder: (context, child) {
                  final off = widget.scroll.hasClients
                      ? widget.scroll.offset.clamp(0.0, widget.height)
                      : 0.0;
                  final fade = (off / widget.height).clamp(0.0, 1.0) * .8;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Transform.translate(
                        offset: Offset(0, off * .5),
                        child: child,
                      ),
                      if (fade > 0)
                        ColoredBox(
                          color: Colors.black.withValues(alpha: fade),
                        ),
                    ],
                  );
                },
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minWidth: size.width,
                  maxWidth: size.width,
                  minHeight: size.height,
                  maxHeight: size.height,
                  child: RepaintBoundary(
                    child: _Backdrop(media: m, phone: phone),
                  ),
                ),
              ),
            ),
            RepaintBoundary(child: _Scrims(centered: centered)),
            Positioned(
              left: phone ? 20 : (widget.immersive ? inset : inset - frame.left + 10),
              right: phone ? 20 : 48,
              bottom: phone ? 22 : (widget.immersive ? math.max(40, widget.height * .07) : (tv ? 28 : 40)),
              child: AnimatedAlign(
                duration: _morph,
                curve: _ease,
                alignment: centered
                    ? Alignment.bottomCenter
                    : Alignment.bottomLeft,
                child: RepaintBoundary(
                  child: _InfoBlock(
                    media: m,
                    width: blockW,
                    centered: centered,
                    compact: phone,
                    index: _index,
                    count: tv || !centered ? 0 : widget.items.length,
                    onDot: go,
                  ),
                ),
              ),
            ),
            if (!tv && !centered && size.width >= 1000)
              Positioned(
                right: 32,
                bottom: 40,
                child: _ComingUp(items: widget.items, index: _index, onTap: go),
              ),
            if (tv && !widget.immersive)
              Positioned(
                right: 32,
                bottom: 32,
                child: TvIndicatorRow(count: widget.items.length, index: _index, onTap: go),
              ),
            if (!phone && (PlatformDetector.isTV() || InputModeTracker.currentMode == InputMode.keyboard))
              Positioned(
                right: 28,
                bottom: 22,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: widget.immersive ? 1 : 0,
                    duration: const Duration(milliseconds: 400),
                    child: const _KeyHints(),
                  ),
                ),
              ),
          ],
        ),
        ),
      ),
      ),
    );
  }
}


class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.media, required this.phone});
  final Media media;
  final bool phone;

  @override
  Widget build(BuildContext context) => Lean.on
      ? _picture(context)
      : AnimatedSwitcher(
    duration: Duration(milliseconds: _still ? 500 : 1000),
    switchInCurve: Curves.easeInOut,
    switchOutCurve: const Threshold(0),
    transitionBuilder: (child, a) => FadeTransition(opacity: a, child: child),
    layoutBuilder: (current, previous) =>
        Stack(fit: StackFit.expand, children: [...previous, ?current]),
    child: _picture(context),
  );

  Widget _picture(BuildContext context) => phone
        ? FutureBuilder<String?>(
            key: ValueKey(media.id),
            future: HomeFeed.instance.phoneArt(media),
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) return ColoredBox(color: VesperColors.bg);
              final art = snap.data;
              return art == null
                  ? _Drift(url: media.backdrop('w780'))
                  : _Drift(url: art, alignment: const Alignment(0, -.2));
            },
          )
        : _Drift(
            key: ValueKey(media.id),
            url: media.backdrop(backdropSize),
          );
}

int screenDecodeWidth(BuildContext context) {
  final mq = MediaQuery.of(context);
  final w = (mq.size.width * mq.devicePixelRatio).round().clamp(640, 3840);
  if (Lean.weak || LinuxTv.isTv) return math.min(w, 1280);
  return PlatformDetector.isTV() ? math.min(w, 1920) : w;
}

String get backdropSize => Lean.weak || LinuxTv.isTv ? 'w1280' : 'original';

bool get _still => PlatformDetector.isTV();

class _Drift extends StatelessWidget {
  const _Drift({super.key, required this.url, this.alignment = const Alignment(.5, -.4)});
  final String? url;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    if (url == null) return ColoredBox(color: VesperColors.surface);
    return RepaintBoundary(
      child: CachedNetworkImage(
        imageUrl: url!,
        httpHeaders: NetImage.effectiveHeaders(url!),
        fit: BoxFit.cover,
        alignment: alignment,
        memCacheWidth: screenDecodeWidth(context),
        filterQuality: FilterQuality.medium,
        fadeInDuration: const Duration(milliseconds: 400),
        placeholder: (_, _) => ColoredBox(color: VesperColors.bg),
        errorWidget: (_, _, _) => ColoredBox(color: VesperColors.surface),
      ),
    );
  }
}

class _Scrims extends StatelessWidget {
  const _Scrims({required this.centered});
  final bool centered;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: centered ? 1 : 0),
    duration: _morph,
    curve: _ease,
    builder: (context, t, _) {
      const bg = Colors.black;
      return Stack(
        fit: StackFit.expand,
        children: [
          if (t < 1) Scrim.left(color: bg, alphas: [.5 * (1 - t), .26 * (1 - t), 0], stops: const [0, .32, .6]),
          Scrim.bottom(color: bg, alphas: [.8 + .16 * t, .5 + .1 * t, 0], stops: [0, .24 + .04 * t, .58]),
          if (t > 0) Scrim.top(color: bg, alphas: [.45 * t, 0], stops: const [0, .22]),
          if (t > 0)
            GradientBox(
              gradient: RadialGradient(
                center: const Alignment(0, .75),
                radius: .9,
                colors: [
                  bg.withValues(alpha: .55 * t),
                  bg.withValues(alpha: 0),
                ],
              ),
            ),
        ],
      );
    },
  );
}


class _ComingUp extends StatelessWidget {
  const _ComingUp({required this.items, required this.index, required this.onTap});
  final List<Media> items;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var step = 1; step <= math.min(3, items.length - 1); step++)
        Padding(
          padding: const EdgeInsets.only(left: 10),
          child: _thumb(context, (index + step) % items.length),
        ),
    ],
  );

  Widget _thumb(BuildContext context, int i) {
    final m = items[i];
    return Pressable(
      onTap: () => onTap(i),
      tooltip: m.title,
      focusable: false,
      builder: (context, hovered, pressed) => AnimatedScale(
        scale: pressed ? .96 : (hovered ? 1.05 : 1),
        duration: Look.quick,
        curve: Look.curve,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(Look.control),
          child: SizedBox(
            width: 116,
            height: 66,
            child: Stack(fit: StackFit.expand, children: [
              NetImage(url: m.backdrop('w780')),
              AnimatedContainer(duration: Look.quick, color: Colors.black.withValues(alpha: hovered ? 0 : .38)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _InfoBlock extends StatelessWidget {
  const _InfoBlock({
    required this.media,
    required this.width,
    required this.centered,
    required this.compact,
    required this.index,
    required this.count,
    required this.onDot,
  });

  final Media media;
  final double width;
  final bool centered;
  final bool compact;
  final int index;
  final int count;
  final ValueChanged<int> onDot;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: _morph,
    curve: _ease,
    width: width,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (Lean.on)
          _Details(key: ValueKey('${media.id}-$centered'), media: media, centered: centered, compact: compact)
        else
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 520),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.bottomCenter,
            children: [...previous, ?current],
          ),
          child: _Details(
            key: ValueKey('${media.id}-$centered'),
            media: media,
            centered: centered,
            compact: compact,
          ),
        ),
        const SizedBox(height: 20),
        AnimatedAlign(
          duration: _morph,
          curve: _ease,
          alignment: centered ? Alignment.center : Alignment.centerLeft,
          child: _Actions(media: media, expandPlay: compact),
        ),
        if (count > 0) ...[
          SizedBox(height: compact ? 22 : 30),
          _Dots(count: count, index: index, onTap: onDot),
        ],
      ],
    ),
  );
}

class _Details extends StatelessWidget {
  const _Details({
    super.key,
    required this.media,
    required this.centered,
    required this.compact,
  });
  final Media media;
  final bool centered;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final align = centered
        ? CrossAxisAlignment.center
        : CrossAxisAlignment.start;
    final textAlign = centered ? TextAlign.center : TextAlign.start;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: align,
      children: [
        _Title(media: media, centered: centered, compact: compact),
        const SizedBox(height: 14),
        _Meta(media: media),
        const SizedBox(height: 12),
        ValueListenableBuilder<bool>(
          valueListenable: AppSettings.hideSpoilers,
          builder: (context, hide, _) => Text(
            hide ? 'Synopsis hidden (Spoiler guard)' : media.overview,
            maxLines: centered || tvLook ? 2 : 3,
            overflow: TextOverflow.ellipsis,
            textAlign: textAlign,
            style: TextStyle(
              color: const Color(0xFFD2D2D8),
              fontSize: compact ? 13.5 : 15,
              height: tvLook ? 1.45 : 1.6,
            ),
          ),
        ),
      ],
    );
  }
}

class _Title extends StatelessWidget {
  const _Title({
    required this.media,
    required this.centered,
    required this.compact,
  });
  final Media media;
  final bool centered;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      media.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: centered ? TextAlign.center : TextAlign.start,
      style: TextStyle(
        color: Colors.white,
        fontSize: compact ? 36 : (tvLook ? 38 : 60),
        height: tvLook ? 1.08 : 1,
        fontWeight: tvLook ? FontWeight.w700 : FontWeight.w800,
        letterSpacing: compact ? -1.3 : (tvLook ? -1 : -2.4),
      ),
    );
    return FutureBuilder<String?>(
      future: HomeFeed.instance.logo(media),
      builder: (context, snap) {
        final url = snap.data;
        if (url == null) return snap.connectionState == ConnectionState.done ? text : Visibility.maintain(visible: false, child: text);
        final maxWidth = compact ? 280.0 : (tvLook ? 300.0 : 460.0);
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: compact ? 104 : (tvLook ? 92 : 150),
            maxWidth: maxWidth,
          ),
          child: CachedNetworkImage(
            imageUrl: url,
            fit: BoxFit.contain,
            alignment: centered ? Alignment.bottomCenter : Alignment.bottomLeft,
            memCacheWidth: NetImage.decodeWidthFor(context, maxWidth),
            fadeInDuration: const Duration(milliseconds: 300),
            placeholder: (_, _) => const SizedBox.shrink(),
            errorWidget: (_, _, _) => text,
          ),
        );
      },
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.media});
  final Media media;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AppSettings.hideSpoilers,
    builder: (context, hide, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!hide) ...[
          const Icon(Icons.star_rounded, color: VesperColors.star, size: 15),
          const SizedBox(width: 3),
          Text(
            media.rating.toStringAsFixed(1),
            style: const TextStyle(
              color: VesperColors.star,
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
            ),
          ),
        ],
        if (media.year != null) ...[
          if (!hide) const SizedBox(width: 12),
          Text(
            media.year!,
            style: const TextStyle(color: Color(0xFFD2D2D8), fontSize: 13.5),
        ),
      ],
      const SizedBox(width: 12),
      Text(media.kind, style: const TextStyle(color: Color(0xFFD2D2D8), fontSize: 13.5)),
      ],
    ),
  );
}


class _Actions extends StatelessWidget {
  const _Actions({required this.media, required this.expandPlay});
  final Media media;
  final bool expandPlay;

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? _tv(context)
      : Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: _PlayButton(media: media, width: expandPlay ? 170 : 134)),
          const SizedBox(width: 8),
          ValueListenableBuilder<Set<String>>(
            valueListenable: MyList.saved,
            builder: (context, saved, _) {
              final on = saved.contains(media.key);
              return M3IconButton(
                icon: on ? Icons.check_rounded : Icons.add_rounded,
                tooltip: on ? 'Remove from My List' : 'Add to My List',
                kind: M3IconKind.tonal,
                onTap: () => TrackerHub.myListToggle(media),
              );
            },
          ),
          const SizedBox(width: 8),
          M3IconButton(icon: Icons.info_outline_rounded, tooltip: 'Details', kind: M3IconKind.tonal, onTap: () => openDetails(context, media)),
        ]);

  Widget _vyse(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: _PlayButton(media: media, width: expandPlay ? 170 : 134)),
      const SizedBox(width: 8),
      Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .16),
          borderRadius: BorderRadius.circular(Look.control),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<Set<String>>(
              valueListenable: MyList.saved,
              builder: (context, saved, _) {
                final on = saved.contains(media.key);
                return SquareIconButton(
                  icon: on ? Icons.check_rounded : Icons.add_rounded,
                  label: on ? 'Remove from My List' : 'Add to My List',
                  onTap: () => TrackerHub.myListToggle(media),
                );
              },
            ),
            const SizedBox(width: 2),
            SquareIconButton(
              icon: Icons.info_outline_rounded,
              label: 'Details',
              onTap: () => openDetails(context, media),
            ),
          ],
        ),
      ),
    ],
  );
}

extension on _Actions {
  Widget _tv(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        TvButton(
          label: 'Play',
          icon: Icons.play_arrow_rounded,
          minWidth: 96,
          onTap: () => openPlayer(context, media, episode: media.isTv ? const PlayerEpisode(season: 1, number: 1) : null),
        ),
        const SizedBox(width: 12),
        ValueListenableBuilder<Set<String>>(
          valueListenable: MyList.saved,
          builder: (context, saved, _) {
            final on = saved.contains(media.key);
            return TvIconButton(
              icon: on ? Icons.check_rounded : Icons.add_rounded,
              label: on ? 'Remove from My List' : 'Add to My List',
              onTap: () => TrackerHub.myListToggle(media),
            );
          },
        ),
        const SizedBox(width: 12),
        TvIconButton(icon: Icons.info_outline_rounded, label: 'Details', onTap: () => openDetails(context, media)),
      ]);
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.media, required this.width});
  final Media media;
  final double width;

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => SizedBox(
        width: width,
        child: M3Button(
          label: 'Play',
          icon: Icons.play_arrow_rounded,
          expand: true,
          onTap: () => openPlayer(context, media, episode: media.isTv ? const PlayerEpisode(season: 1, number: 1) : null),
        ),
      );

  Widget _vyse(BuildContext context) => Pressable(
    onTap: () => openPlayer(context, media, episode: media.isTv ? const PlayerEpisode(season: 1, number: 1) : null),
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .96 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: width,
        height: 48,
        decoration: BoxDecoration(
          color: hovered ? const Color(0xFFE2E2E6) : Colors.white,
          borderRadius: BorderRadius.circular(Look.control),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 24),
            const SizedBox(width: 5),
            const Text(
              'Play',
              style: TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class SquareIconButton extends StatelessWidget {
  const SquareIconButton({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.size = 36,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: label,
    onTap: onTap ?? () => comingSoon(context, label),
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .9 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: hovered ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(Look.inside(Look.control, 6)),
        ),
        child: Icon(
          icon,
          size: size * .52,
          color: hovered ? Colors.black : Colors.white,
        ),
      ),
    ),
  );
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index, required this.onTap});
  final int count;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      for (var i = 0; i < count; i++)
        Pressable(
          onTap: () => onTap(i),
          focusable: false,
          builder: (context, hovered, _) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2.5, vertical: 6),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              width: i == index ? 22 : 4,
              height: 4,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                color: i == index ? VesperColors.accent : Colors.white.withValues(alpha: hovered ? .8 : .4),
              ),
            ),
          ),
        ),
    ],
  );
}

class _KeyHints extends StatelessWidget {
  const _KeyHints();

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 11,
      color: VesperColors.textFaint,
      fontWeight: FontWeight.w500,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Key('←'),
        SizedBox(width: 3),
        _Key('→'),
        Text('  to browse', style: style),
        SizedBox(width: 16),
        _Key('↓'),
        Text('  to go back', style: style),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key(this.glyph);
  final String glyph;

  @override
  Widget build(BuildContext context) => Container(
    width: 17,
    height: 17,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(5),
      color: Colors.white.withValues(alpha: .16),
    ),
    child: Text(
      glyph,
      style: TextStyle(
        fontSize: 9.5,
        color: VesperColors.textDim,
        height: 1,
      ),
    ),
  );
}
