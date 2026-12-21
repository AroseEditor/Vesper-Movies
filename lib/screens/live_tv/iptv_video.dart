import 'package:flutter/material.dart';

import '../../data/live_tv/iptv_playback.dart';
import '../../data/live_tv/live_tv.dart';
import '../../models/iptv/iptv_models.dart';
import '../player/player_page.dart';

IptvVideo iptvFilm(VerifiedPortal portal, IptvStream film) =>
    IptvVideo(title: film.name, url: LiveItem.stream(portal, film, IptvSection.vod).url, image: film.icon);

IptvVideo iptvEpisode(VerifiedPortal portal, IptvStream series, IptvEpisode e) => IptvVideo(
  title: e.title,
  url: LiveItem.episode(portal, series, e).url,
  image: e.image.isNotEmpty ? e.image : series.icon,
  overview: e.plot,
  season: e.season,
  number: e.episode,
);

Future<void> openIptvVideo(BuildContext context, IptvPlayback playback) => Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
  transitionDuration: const Duration(milliseconds: 360),
  reverseTransitionDuration: const Duration(milliseconds: 260),
  pageBuilder: (_, _, _) => PlayerPage(media: playback.media, episode: playback.episode, server: playback),
  transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
));
