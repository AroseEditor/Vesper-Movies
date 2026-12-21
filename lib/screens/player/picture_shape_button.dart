
import 'package:flutter/material.dart';

import '../../data/app_settings.dart';
import '../../mpv/mpv.dart';
import '../../widgets/common.dart';
import 'picture_shape.dart';

Future<void> applyPictureShape(Player player, PictureShape shape, Size? box) async {
  try {
    await player.setBoxFitMode(shape.boxFit);
  } catch (_) {}
  try {
    await player.setProperty('video-aspect-override', shape.aspectOverride(box));
  } catch (_) {}
  try {
    await player.setProperty('panscan', shape.panscan);
  } catch (_) {}
}

PictureShape nextPictureShape(PictureShape s) => PictureShape.values[(s.index + 1) % PictureShape.values.length];

PictureShape rememberedPictureShape() => PictureShape.remembered(AppSettings.pictureShape.value);

void keepPictureShape(PictureShape s) {
  if (s.kept) AppSettings.pictureShape.set(s.id);
}

class PictureShapeButton extends StatelessWidget {
  const PictureShapeButton({super.key, required this.shape, required this.onTap});
  final PictureShape shape;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    tooltip: 'Aspect ratio: ${shape.label}',
    focusRadius: 20,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        color: Colors.white.withValues(alpha: pressed ? .22 : (hovered ? .16 : .1)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.aspect_ratio_rounded, size: 20, color: Colors.white),
          const SizedBox(width: 8),
          Text(shape.label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white)),
        ],
      ),
    ),
  );
}
