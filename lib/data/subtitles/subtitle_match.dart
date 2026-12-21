import 'subtitles.dart';


SubtitleTrack hostSubtitle(Map<String, dynamic> h) => SubtitleTrack(
      id: '${h['id']}',
      provider: '${h['provider']}',
      lang: '${h['lang'] ?? ''}',
      language: '${h['language'] ?? h['lang'] ?? ''}',
      release: '${h['release'] ?? ''}',
      url: '${h['url']}',
      format: '${h['format'] ?? 'srt'}',
      translated: h['translated'] == true,
    );

SubtitleTrack? subtitleCopy(SubtitleTrack host, Iterable<SubtitleTrack> tracks, {Set<String> failed = const {}}) {
  final same = [
    for (final t in tracks)
      if (t.provider == host.provider && t.lang == host.lang && t.translated == host.translated && !failed.contains(t.url)) t,
  ];
  final named = host.release.isEmpty ? const <SubtitleTrack>[] : same.where((t) => t.release == host.release).toList();
  return named.where((t) => t.id == host.id).firstOrNull ??
      same.where((t) => t.url == host.url).firstOrNull ??
      named.firstOrNull ??
      (host.release.isEmpty ? same.where((t) => t.id == host.id && t.release.isEmpty).firstOrNull : null);
}

SubtitleTrack? subtitleNear(SubtitleTrack host, Iterable<SubtitleTrack> tracks, {Set<String> failed = const {}}) {
  final near = inLanguage(tracks.where((t) => !failed.contains(t.url) && t.url != host.url), host.lang);
  bool forced(SubtitleTrack t) => t.release.contains('Forced');
  return near.where((t) => t.provider == 'Built in' && !forced(t)).firstOrNull ??
      near.where((t) => t.provider == host.provider && !t.translated).firstOrNull ??
      near.where((t) => !t.translated && !forced(t)).firstOrNull ??
      near.where((t) => !forced(t)).firstOrNull;
}
