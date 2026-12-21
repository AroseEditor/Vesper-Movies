import '../../widgets/common.dart' show discordInvite;

abstract final class VesperDiscord {
  static const clientId = '1560258306893815929';
  static const site = 'https://vesperdownloader.online/vesper-movies';
  static const icon = 'https://raw.githubusercontent.com/AroseEditor/Vesper-Movies/main/branding/vesper_movies_icon.png';
  static const invite = discordInvite;
}

abstract final class DiscordType {
  static const playing = 0;
  static const listening = 2;
  static const watching = 3;
}

abstract final class DiscordLine {
  static const name = 0;
  static const details = 2;
}

class NowWatching {
  const NowWatching({
    required this.title,
    required this.at,
    this.year,
    this.image,
    this.link,
    this.show = false,
    this.anime = false,
    this.adult = false,
    this.season,
    this.episode,
    this.episodeName,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.paused = false,
  });

  final String title;
  final String? year;
  final String? image;
  final String? link;
  final bool show;
  final bool anime;
  final bool adult;
  final int? season;
  final int? episode;
  final String? episodeName;
  final Duration position;
  final Duration duration;
  final bool paused;
  final DateTime at;
}

class NowChannel {
  const NowChannel({required this.name, required this.since, required this.at, this.logo, this.live = true, this.paused = false, this.position = Duration.zero, this.duration = Duration.zero});
  final String name;
  final String? logo;
  final bool live;
  final bool paused;
  final DateTime since;
  final Duration position;
  final Duration duration;
  final DateTime at;
}

class NowSong {
  const NowSong({required this.title, required this.at, this.artist = '', this.album = '', this.image, this.position = Duration.zero, this.duration = Duration.zero, this.paused = false, this.pausedAt});
  final String title;
  final String artist;
  final String album;
  final String? image;
  final Duration position;
  final Duration duration;
  final bool paused;
  final DateTime? pausedAt;
  final DateTime at;
}

class NowBook {
  const NowBook({
    required this.title,
    required this.at,
    this.author,
    this.image,
    this.chapter = 0,
    this.chapters = 0,
    this.chapterTitle,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.paused = false,
    this.pausedAt,
  });
  final String title;
  final String? author;
  final String? image;
  final int chapter;
  final int chapters;
  final String? chapterTitle;
  final Duration position;
  final Duration duration;
  final bool paused;
  final DateTime? pausedAt;
  final DateTime at;
}

class NowReading {
  const NowReading({required this.title, required this.since, this.image, this.chapter = '', this.page = 0, this.pages = 0, this.adult = false});
  final String title;
  final String? image;
  final String chapter;
  final int page;
  final int pages;
  final bool adult;
  final DateTime since;
}

class PresenceSnapshot {
  const PresenceSnapshot({
    required this.started,
    this.section = 'home',
    this.inSettings = false,
    this.video,
    this.channel,
    this.song,
    this.book,
    this.reading,
  });

  final DateTime started;
  final String section;
  final bool inSettings;
  final NowWatching? video;
  final NowChannel? channel;
  final NowSong? song;
  final NowBook? book;
  final NowReading? reading;
}

const pausedAudioLasts = Duration(minutes: 10);

Map<String, dynamic> discordActivity(PresenceSnapshot s, {required bool titles, required DateTime now}) {
  final v = s.video;
  if (v != null) return _video(v, titles: titles && !v.adult);
  final c = s.channel;
  if (c != null) return _channel(c, titles: titles);
  final b = s.book, song = s.song;
  if (b != null && _current(b.paused, b.pausedAt, now)) return _book(b, titles: titles);
  if (song != null && _current(song.paused, song.pausedAt, now)) return _song(song, titles: titles);
  final r = s.reading;
  if (r != null) return _reading(r, titles: titles && !r.adult);
  return _browsing(s);
}

bool _current(bool paused, DateTime? pausedAt, DateTime now) => !paused || pausedAt == null || now.difference(pausedAt) < pausedAudioLasts;

String browsingLine(String section, {bool settings = false}) {
  if (settings) return 'In Settings';
  return switch (section) {
    'home' => 'Browsing Home',
    'discover' => 'Discovering something to watch',
    'search' => 'Searching',
    'movies' => 'Browsing Movies',
    'tv' => 'Browsing TV Shows',
    'anime' => 'Browsing Anime',
    'top' => 'Browsing Top Rated',
    'list' => 'Browsing My List',
    'downloads' => 'Browsing Downloads',
    'history' => 'Browsing History',
    'servers' => 'Browsing media servers',
    'manga' => 'Browsing Manga',
    'music' => 'Browsing Music',
    'audiobooks' => 'Browsing Audiobooks',
    'live' => 'Browsing Live TV',
    _ => 'Browsing Vesper Movies',
  };
}

Map<String, dynamic> _video(NowWatching v, {required bool titles}) {
  final ep = v.episode;
  final noSeason = v.anime || v.season == null || v.season == 0;
  final shortEp = !v.show || ep == null ? null : (noSeason ? 'Episode $ep' : 'S${v.season} · E$ep');
  final longEp = !v.show || ep == null ? null : (noSeason ? 'Episode $ep' : 'Season ${v.season}, Episode $ep');
  final String? state;
  if (!titles) {
    state = v.paused ? 'Paused' : null;
  } else if (v.paused) {
    state = _join(['Paused', ?shortEp, _at(v.position, v.duration)]);
  } else {
    state = v.show ? (shortEp == null ? 'Series' : _join([shortEp, ?_clean(v.episodeName)])) : (v.anime ? 'Anime film' : 'Movie');
  }
  final name = v.show || v.year == null || v.year!.isEmpty ? v.title : '${v.title} (${v.year})';
  return _activity(
    type: DiscordType.watching,
    line: titles ? DiscordLine.details : DiscordLine.name,
    details: titles ? name : (v.anime ? 'Watching anime' : (v.show ? 'Watching a show' : 'Watching a movie')),
    detailsUrl: titles ? v.link : null,
    state: state,
    timestamps: v.paused ? null : _bar(v.at, v.position, v.duration),
    image: titles ? v.image : null,
    imageText: titles ? (longEp == null ? name : '${v.title} · $longEp') : null,
    imageUrl: titles ? v.link : null,
  );
}

Map<String, dynamic> _channel(NowChannel c, {required bool titles}) {
  final kind = c.live ? 'Live TV' : 'On demand';
  return _activity(
    type: DiscordType.watching,
    line: titles ? DiscordLine.details : DiscordLine.name,
    details: titles ? c.name : 'Watching Live TV',
    state: c.paused ? (c.live ? '$kind · Paused' : _join(['Paused', _at(c.position, c.duration)])) : kind,
    timestamps: c.paused ? null : (c.live ? {'start': c.since.millisecondsSinceEpoch} : _bar(c.at, c.position, c.duration)),
    image: titles ? c.logo : null,
    imageText: titles ? c.name : null,
  );
}

Map<String, dynamic> _song(NowSong s, {required bool titles}) {
  final artist = _clean(s.artist);
  return _activity(
    type: DiscordType.listening,
    line: titles ? DiscordLine.details : DiscordLine.name,
    details: titles ? s.title : 'Listening to music',
    state: titles ? (s.paused ? _join(['Paused', ?artist]) : artist) : (s.paused ? 'Paused' : null),
    timestamps: s.paused ? null : _bar(s.at, s.position, s.duration),
    image: titles ? s.image : null,
    imageText: titles ? (_clean(s.album) ?? s.title) : null,
  );
}

Map<String, dynamic> _book(NowBook b, {required bool titles}) {
  final n = b.chapter + 1;
  final chapter = b.chapters > 1 ? 'Chapter $n of ${b.chapters}' : 'Chapter $n';
  final author = _clean(b.author);
  final own = _clean(b.chapterTitle);
  final ownSays = own != null && !RegExp(r'^(chapter|part|track|ch\.?)?\s*0*\d+$', caseSensitive: false).hasMatch(own) && own != b.title;
  return _activity(
    type: DiscordType.listening,
    line: titles ? DiscordLine.details : DiscordLine.name,
    details: titles ? b.title : 'Listening to an audiobook',
    state: titles ? (b.paused ? _join(['Paused', chapter]) : _join([chapter, ?author])) : (b.paused ? 'Paused' : null),
    timestamps: b.paused ? null : _bar(b.at, b.position, b.duration),
    image: titles ? b.image : null,
    imageText: titles ? (ownSays ? own : (author == null ? b.title : '${b.title} by $author')) : null,
  );
}

Map<String, dynamic> _reading(NowReading r, {required bool titles}) {
  final page = r.page > 0 ? (r.pages > 0 ? 'Page ${r.page} of ${r.pages}' : 'Page ${r.page}') : null;
  return _activity(
    type: DiscordType.playing,
    line: DiscordLine.name,
    details: titles ? 'Reading ${r.title}' : 'Reading manga',
    state: titles ? _join([?_clean(r.chapter), ?page]) : null,
    timestamps: {'start': r.since.millisecondsSinceEpoch},
    image: titles ? r.image : null,
    imageText: titles ? r.title : null,
  );
}

Map<String, dynamic> _browsing(PresenceSnapshot s) => _activity(
      type: DiscordType.playing,
      line: DiscordLine.name,
      details: browsingLine(s.section, settings: s.inSettings),
      timestamps: {'start': s.started.millisecondsSinceEpoch},
    );

Map<String, dynamic> _activity({
  required int type,
  required int line,
  required String details,
  String? detailsUrl,
  String? state,
  Map<String, int>? timestamps,
  String? image,
  String? imageText,
  String? imageUrl,
}) {
  final big = discordImage(image);
  final link = _url(detailsUrl);
  final a = <String, dynamic>{
    'type': type,
    'status_display_type': line,
    'details': fitDiscordText(details),
    'details_url': ?link,
    'state': ?fitDiscordText(state),
    'timestamps': ?timestamps,
    'assets': big == null
        ? {'large_image': VesperDiscord.icon, 'large_text': fitDiscordText(imageText) ?? 'Vesper Movies', 'large_url': VesperDiscord.site}
        : {
            'large_image': big,
            'large_text': ?fitDiscordText(imageText),
            'large_url': ?_url(imageUrl),
            'small_image': VesperDiscord.icon,
            'small_text': 'Vesper Movies',
            'small_url': VesperDiscord.site,
          },
    'buttons': [
      {'label': 'Get Vesper Movies', 'url': VesperDiscord.site},
      {'label': 'Join the Vesper Movies Discord', 'url': VesperDiscord.invite},
    ],
  };
  return a;
}

Map<String, dynamic> basicDiscordActivity(Map<String, dynamic> full) {
  final a = Map<String, dynamic>.of(full)
    ..remove('status_display_type')
    ..remove('details_url')
    ..remove('state_url');
  final assets = a['assets'];
  if (assets is Map) {
    a['assets'] = Map<String, dynamic>.of(assets.cast<String, dynamic>())
      ..remove('large_url')
      ..remove('small_url');
  }
  return a;
}

Map<String, int>? _bar(DateTime at, Duration position, Duration duration) {
  final start = at.subtract(position).millisecondsSinceEpoch;
  if (duration <= Duration.zero) return {'start': start};
  return {'start': start, 'end': start + duration.inMilliseconds};
}

String _at(Duration position, Duration duration) =>
    duration > Duration.zero ? '${_clock(position)} of ${_clock(duration)}' : _clock(position);

String _clock(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

String? _join(List<String> parts) {
  final kept = [for (final p in parts) if (p.trim().isNotEmpty) p.trim()];
  return kept.isEmpty ? null : kept.join(' · ');
}

String? _clean(String? s) {
  final t = s?.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t == null || t.isEmpty ? null : t;
}

String? fitDiscordText(String? s) {
  var t = _clean(s);
  if (t == null) return null;
  if (t.length > 128) {
    var cut = 127;
    final unit = t.codeUnitAt(cut - 1);
    if (unit >= 0xD800 && unit <= 0xDBFF) cut--;
    t = '${t.substring(0, cut).trimRight()}…';
  }
  if (t.length < 2) t = '$t​';
  return t;
}

String? discordImage(String? url) {
  final t = url?.trim();
  if (t == null || t.isEmpty || t.length > 256) return null;
  final u = Uri.tryParse(t);
  if (u == null || u.scheme != 'https' || u.host.isEmpty || u.userInfo.isNotEmpty) return null;
  if (u.hasPort && u.port != 443) return null;
  final host = u.host.toLowerCase();
  if (host.contains(':') || RegExp(r'^\d+(\.\d+){3}$').hasMatch(host)) return null;
  if (host == 'localhost' || !host.contains('.')) return null;
  for (final home in const ['.local', '.lan', '.home', '.internal', '.localhost', '.home.arpa', '.plex.direct']) {
    if (host.endsWith(home)) return null;
  }
  if (RegExp(r'token|key|auth|sig|session|pass|secret|credential|x-plex|access|login|user', caseSensitive: false).hasMatch(u.query)) return null;
  return t;
}

String? _url(String? url) {
  final t = url?.trim();
  if (t == null || t.isEmpty || t.length > 256 || !t.startsWith('https://')) return null;
  return t;
}
