enum ListStatus { current, planning, completed, dropped, paused, repeating }

class RemoteEntry {
  const RemoteEntry({required this.status, required this.progress, this.repeat = 0, this.started = false});
  final ListStatus status;
  final int progress;
  final int repeat;
  final bool started;
}

class AnimeWrite {
  const AnimeWrite({this.status, this.progress, this.repeat, this.setStarted = false, this.setCompleted = false});
  final ListStatus? status;
  final int? progress;
  final int? repeat;
  final bool setStarted;
  final bool setCompleted;
}

List<AnimeWrite> planUpdate(RemoteEntry? remote, int n, int? total, {bool countRewatches = false}) {
  if (n <= 0) return const [];
  final t = total != null && total > 0 ? total : null;
  bool done(int x) => t != null && x >= t;
  int clamp(int x) => t == null ? x : (x > t ? t : x);

  if (remote == null) {
    if (done(n)) return [AnimeWrite(status: ListStatus.completed, progress: t, setStarted: true, setCompleted: true)];
    return [AnimeWrite(status: ListStatus.current, progress: n, setStarted: true)];
  }
  switch (remote.status) {
    case ListStatus.dropped:
      return const [];
    case ListStatus.completed:
      if (!countRewatches || n != 1) return const [];
      if (done(1)) return [AnimeWrite(status: ListStatus.completed, repeat: remote.repeat + 1, setCompleted: true)];
      return const [AnimeWrite(status: ListStatus.repeating), AnimeWrite(progress: 1)];
    case ListStatus.repeating:
      if (n <= remote.progress) return const [];
      if (done(n)) return [AnimeWrite(status: ListStatus.completed, progress: t, repeat: remote.repeat + 1, setCompleted: true)];
      return [AnimeWrite(progress: n)];
    case ListStatus.current:
    case ListStatus.planning:
    case ListStatus.paused:
      if (n <= remote.progress) return const [];
      if (done(n)) {
        return [AnimeWrite(status: ListStatus.completed, progress: clamp(n), setStarted: !remote.started, setCompleted: true)];
      }
      return [
        AnimeWrite(
          status: remote.status == ListStatus.current ? null : ListStatus.current,
          progress: clamp(n),
          setStarted: !remote.started,
        ),
      ];
  }
}

String mangaSearchName(String title) =>
    title.replaceAll(RegExp(r'[(\[{（【][^)\]}）】]*[)\]}）】]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

String mangaNameKey(String title) => mangaSearchName(title).toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

int? pickManga(String title, List<({int id, List<String> names})> results) {
  final want = mangaNameKey(title);
  if (want.isEmpty) return null;
  for (final r in results) {
    if (r.names.any((n) => mangaNameKey(n) == want)) return r.id;
  }
  return null;
}
