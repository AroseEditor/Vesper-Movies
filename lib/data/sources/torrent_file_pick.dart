
import 'debrid/utils/debrid_media_matcher.dart';
import 'debrid/utils/parse_torrent_title.dart';

class EpisodeNotInTorrent implements Exception {
  const EpisodeNotInTorrent(this.season, this.episode);
  final int season;
  final int episode;

  @override
  String toString() => "This torrent doesn't have season $season episode $episode";
}

const _videoExtensions = ['.mkv', '.mp4', '.m4v', '.avi', '.webm', '.mov', '.ts', '.m2ts', '.wmv', '.flv'];

const _sureScore = 500.0;
const _junkScore = -1000.0;

final _titles = ParseTorrentTitle();

T pickTorrentFile<T>(
  List<T> files, {
  required String Function(T) pathOf,
  required int Function(T) sizeOf,
  required int Function(T) idOf,
  String? filename,
  int? fileIdx,
  int? season,
  int? episode,
  String? episodeTitle,
  String? torrentName,
}) {
  if (files.isEmpty) throw StateError('The torrent has no files');
  if (filename != null && filename.isNotEmpty) {
    final name = filename.toLowerCase();
    for (final f in files) {
      if (pathOf(f).toLowerCase().endsWith(name)) return f;
    }
  }
  if (fileIdx != null) {
    for (final f in files) {
      if (idOf(f) == fileIdx + 1) return f;
    }
  }

  final videos = [for (final f in files) if (_videoExtensions.any(pathOf(f).toLowerCase().endsWith)) f];
  final pool = videos.isEmpty ? files : videos;
  T biggest(List<T> of) => of.reduce((a, b) => sizeOf(a) >= sizeOf(b) ? a : b);

  if (season != null && episode != null && pool.length > 1) {
    double score(T f) => DebridMediaMatcher.computeFileMatchScore(pathOf(f), sizeOf(f), season: season, episode: episode, episodeTitle: episodeTitle);
    final scored = [for (final f in pool) (f, score(f))]..sort((a, b) => b.$2.compareTo(a.$2));
    if (scored.first.$2 > _sureScore) return scored.first.$1;
    final real = [for (final (f, s) in scored) if (s > _junkScore) f];
    if (real.length == 1) return real.first;
    if (real.isNotEmpty && _isThatEpisode(torrentName, season, episode)) return biggest(real);
    throw EpisodeNotInTorrent(season, episode);
  }
  return biggest(pool);
}

bool _isThatEpisode(String? torrentName, int season, int episode) {
  if (torrentName == null || torrentName.trim().isEmpty) return false;
  try {
    final p = _titles.parse(torrentName);
    final s = p['season'] as int?;
    return p['episode'] == episode && p['episodeRange'] == null && (s == null || s == season);
  } catch (_) {
    return false;
  }
}
