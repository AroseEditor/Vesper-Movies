import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../app_settings.dart';
import 'film_sources.dart';


List<String> _ids(String raw) => [for (final s in raw.split(',')) if (s.trim().isNotEmpty) s.trim()];

List<FilmSource> orderedFilmSources() {
  final byId = {for (final s in filmSources) s.id: s};
  final out = <FilmSource>[for (final id in _ids(AppSettings.sourceOrder.value)) ?byId[id]];
  for (final (i, s) in filmSources.indexed) {
    if (!out.contains(s)) out.insert(i == 0 ? 0 : out.indexOf(filmSources[i - 1]) + 1, s);
  }
  return out;
}

bool filmSourceReady(FilmSource s) => s.ready?.call() ?? true;

bool filmSourceOn(FilmSource s) => filmSourceReady(s) && !_ids(AppSettings.sourcesOff.value).contains(s.id);

void setFilmSourceOrder(List<FilmSource> order) {
  final ids = [for (final s in order) s.id];
  final def = [for (final s in filmSources) s.id];
  AppSettings.sourceOrder.set(ids.join(',') == def.join(',') ? '' : ids.join(','));
}

void setFilmSourceOn(FilmSource s, bool on) {
  final off = _ids(AppSettings.sourcesOff.value)..remove(s.id);
  if (!on) off.add(s.id);
  AppSettings.sourcesOff.set(off.join(','));
}

bool get askAllSourcesAtOnce => AppSettings.sourcesAllAtOnce.value;

List<FilmSource> activeFilmSources() =>
    debugFilmSources ?? (AppSettings.userSourcesOnly.value ? const [] : [for (final s in orderedFilmSources()) if (filmSourceOn(s)) s]);

@visibleForTesting
List<FilmSource>? debugFilmSources;

List<FilmSource> filmSourcesFrom(List<String> ids) {
  final byId = {for (final s in filmSources) s.id: s};
  return [for (final id in ids) ?byId[id]];
}
