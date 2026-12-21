
import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/nav.dart';
import '../../data/playback/outside_play.dart';
import '../../data/telegram/telegram.dart';
import '../../widgets/common.dart';
import '../search/open_link.dart' show playDirect;
import 'telegram_page.dart';

Future<void> openTelegram(BuildContext context, {TgLink? link}) => besideRail(context).push(ShellRoute(child: TelegramPage(link: link)));

void _say(BuildContext context, String text) =>
    showToast(context, Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);

Future<void> playTelegramVideo(BuildContext context, TgVideo video) async {
  final root = Navigator.of(context, rootNavigator: true);
  final String url;
  try {
    url = await Telegram.i.streamUrl(video);
  } catch (e) {
    if (root.mounted) _say(root.context, Telegram.say(e));
    return;
  }
  if (!root.mounted) return;
  final was = Telegram.i.places.value.where((p) => p.video.id == video.id && !p.finished).firstOrNull;
  var at = was?.position ?? Duration.zero;
  var length = was?.duration ?? (video.duration ?? Duration.zero);
  await playDirect(
    root.context,
    DirectPlayback(
      title: video.title,
      url: url,
      hls: false,
      label: 'Telegram',
      note: video.chatTitle.isEmpty ? 'From Telegram' : 'From ${video.chatTitle}',
      resumeAt: was != null && was.position > const Duration(seconds: 20) ? was.position : null,
      downloadable: false,
      onProgress: (position, duration) {
        at = position;
        if (duration > Duration.zero) length = duration;
        Telegram.i.remember(video, position, duration);
      },
      onClose: () {
        Telegram.i.remember(video, at, length, done: true);
        Telegram.i.release(video);
      },
    ),
  );
}

Future<void> openTelegramLink(BuildContext context, TgLink link) async {
  await Telegram.i.start();
  if (!context.mounted) return;
  if (!Telegram.i.auth.value.signedIn) {
    unawaited(openTelegram(context, link: link));
    return;
  }
  final root = Navigator.of(context, rootNavigator: true);
  try {
    final video = await Telegram.i.resolve(link);
    if (!root.mounted) return;
    await playTelegramVideo(root.context, video);
  } catch (e) {
    if (root.mounted) _say(root.context, Telegram.say(e));
  }
}
