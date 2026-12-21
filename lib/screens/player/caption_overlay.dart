import 'package:flutter/material.dart';

import '../../core/lean.dart';
import '../../data/app_settings.dart';
import '../../data/subtitles/subtitle_style.dart';
import '../../mpv/player/player.dart' show SubPicture;

class CaptionOverlay extends StatelessWidget {
  const CaptionOverlay({super.key, required this.lines, this.initial = '', this.pictureAspect, this.pictures, this.initialPicture, this.videoHeight = 0});

  final Stream<String> lines;
  final String initial;

  final double? pictureAspect;

  final Stream<SubPicture?>? pictures;
  final SubPicture? initialPicture;
  final int videoHeight;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: ListenableBuilder(
          listenable: Listenable.merge(SubtitleStyle.settings),
          builder: (context, _) => StreamBuilder<String>(
            stream: lines,
            initialData: initial,
            builder: (context, snap) => LayoutBuilder(
              builder: (context, box) {
                final text = captionLines(snap.data ?? '', box.biggest, pictureAspect: pictureAspect);
                final pictures = this.pictures;
                if (pictures == null) return text;
                return StreamBuilder<SubPicture?>(
                  stream: pictures,
                  initialData: initialPicture,
                  builder: (context, shot) {
                    final picture = shot.data;
                    if (picture == null) return text;
                    return Stack(fit: StackFit.expand, children: [text, captionPicture(picture, box.biggest, videoHeight: videoHeight, pictureAspect: pictureAspect)]);
                  },
                );
              },
            ),
          ),
        ),
      ),
    ),
  );

  static Widget captionLines(String text, Size screen, {double? pictureAspect, bool? atTop}) {
    final rows = [
      for (final part in text.split('\n'))
        if (part.trim().isNotEmpty) part.trim(),
    ];
    if (rows.isEmpty || screen.height <= 0) return const SizedBox.shrink();
    final unit = screen.height / 720;
    final size = AppSettings.subtitleSize.value * 1.3 * 720 / 1080 * unit;
    final back = AppSettings.subtitleBackground.value.clamp(0, 100);
    final box = back > 0;
    final outline = box ? 0.0 : AppSettings.subtitleOutline.value / 10 * unit;
    final shadow = box ? 0.0 : AppSettings.subtitleShadow.value / 10 * unit;
    final blur = Lean.on ? 0.0 : AppSettings.subtitleBlur.value / 10 * unit;
    final base = TextStyle(
      fontFamily: SubtitleStyle.choiceFor(AppSettings.subtitleFont.value).preview,
      fontFamilyFallback: const [SubtitleStyle.defaultFamily],
      fontSize: size,
      height: 1.25,
      fontWeight: AppSettings.subtitleBold.value ? FontWeight.w700 : FontWeight.w400,
      fontStyle: AppSettings.subtitleItalic.value ? FontStyle.italic : FontStyle.normal,
      letterSpacing: AppSettings.subtitleSpacing.value / 10 * unit,
      decoration: TextDecoration.none,
    );
    Widget line(String said) {
      Widget text = Stack(
        alignment: Alignment.center,
        children: [
          if (outline > 0)
            Text(
              said,
              textAlign: TextAlign.center,
              style: base.copyWith(
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = outline * 2
                  ..strokeJoin = StrokeJoin.round
                  ..color = Color(AppSettings.subtitleOutlineColor.value)
                  ..maskFilter = blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur) : null,
              ),
            ),
          Text(
            said,
            textAlign: TextAlign.center,
            style: base.copyWith(
              color: Color(AppSettings.subtitleColor.value),
              shadows: shadow > 0 ? [Shadow(offset: Offset(shadow, shadow), blurRadius: blur, color: Color(AppSettings.subtitleShadowColor.value))] : null,
            ),
          ),
        ],
      );
      if (box) {
        text = DecoratedBox(
          decoration: BoxDecoration(color: Color(AppSettings.subtitleBackColor.value).withValues(alpha: back / 100)),
          child: Padding(padding: EdgeInsets.symmetric(horizontal: size * .3, vertical: size * .04), child: text),
        );
      }
      return text;
    }

    final top = atTop ?? AppSettings.subtitleTop.value;
    var edge = (AppSettings.subtitleLift.value.clamp(0, 45) / 100 * screen.height) + 22 * unit;
    if (AppSettings.subtitleOnPicture.value && pictureAspect != null && pictureAspect > 0) {
      final pictureH = screen.width / pictureAspect;
      if (pictureH < screen.height) edge += (screen.height - pictureH) / 2;
    }
    return Align(
      alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(top: top ? edge : 0, bottom: top ? 0 : edge, left: screen.width * .1, right: screen.width * .1),
        child: Column(mainAxisSize: MainAxisSize.min, children: [for (final r in rows) line(r)]),
      ),
    );
  }

  @visibleForTesting
  static Widget captionPicture(SubPicture picture, Size screen, {int videoHeight = 0, double? pictureAspect}) {
    if (picture.bytes.isEmpty || screen.height <= 0) return const SizedBox.shrink();
    var shownH = screen.height;
    if (pictureAspect != null && pictureAspect > 0 && screen.width / pictureAspect < screen.height) shownH = screen.width / pictureAspect;
    final scale = shownH / (videoHeight > 0 ? videoHeight : 1080);
    var w = picture.width > 0 ? picture.width * scale : null;
    var h = picture.height > 0 ? picture.height * scale : null;
    if (w != null && w > screen.width * .96) {
      final fit = screen.width * .96 / w;
      w *= fit;
      if (h != null) h *= fit;
    }
    final unit = screen.height / 720;
    final top = AppSettings.subtitleTop.value;
    var edge = (AppSettings.subtitleLift.value.clamp(0, 45) / 100 * screen.height) + 22 * unit;
    if (shownH < screen.height) edge += (screen.height - shownH) / 2;
    return Align(
      alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(top: top ? edge : 0, bottom: top ? 0 : edge),
        child: Image.memory(picture.bytes, width: w, height: h, fit: BoxFit.contain, gaplessPlayback: true, filterQuality: FilterQuality.medium, errorBuilder: (_, _, _) => const SizedBox.shrink()),
      ),
    );
  }
}
