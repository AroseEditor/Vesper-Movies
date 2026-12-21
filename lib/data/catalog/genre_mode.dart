enum GenreMode {
  off,
  or,
  and,
  not;

  GenreMode get next => GenreMode.values[(index + 1) % GenreMode.values.length];
}

typedef GenreSets = ({Set<String> or, Set<String> and, Set<String> not});

GenreMode genreModeIn(GenreSets s, String name) => s.or.contains(name)
    ? GenreMode.or
    : (s.and.contains(name) ? GenreMode.and : (s.not.contains(name) ? GenreMode.not : GenreMode.off));

GenreSets withGenreMode(GenreSets s, String name, GenreMode mode) {
  final or = {...s.or}..remove(name), and = {...s.and}..remove(name), not = {...s.not}..remove(name);
  switch (mode) {
    case GenreMode.or:
      or.add(name);
    case GenreMode.and:
      and.add(name);
    case GenreMode.not:
      not.add(name);
    case GenreMode.off:
      break;
  }
  return (or: or, and: and, not: not);
}

bool genresMatch<T>(Set<T> has, {Set<T> or = const {}, Set<T> and = const {}, Set<T> not = const {}}) =>
    (or.isEmpty || or.any(has.contains)) && and.every(has.contains) && !not.any(has.contains);
