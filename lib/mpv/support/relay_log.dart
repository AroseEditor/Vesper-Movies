
class RelayLog {
  RelayLog._();
  static final instance = RelayLog._();

  int playlists = 0;
  int pieces = 0;
  int files = 0;

  int resumed = 0;

  int dropped = 0;
  final _trouble = <String>[];

  bool get used => playlists + pieces + files > 0 || _trouble.isNotEmpty;

  void start() {
    playlists = 0;
    pieces = 0;
    files = 0;
    resumed = 0;
    dropped = 0;
    _trouble.clear();
  }

  void trouble(String what, String why, {String host = ''}) {
    _trouble.add('$what: $why${host.isEmpty ? '' : ' from $host'}');
    if (_trouble.length > 3) _trouble.removeAt(0);
  }

  String get line {
    final asked = [
      if (playlists > 0) '$playlists playlist${playlists == 1 ? '' : 's'}',
      if (pieces > 0) '$pieces piece${pieces == 1 ? '' : 's'}',
      if (files > 0) '$files file request${files == 1 ? '' : 's'}',
    ];
    return [
      asked.isEmpty ? 'the player asked nothing of it' : 'asked ${asked.join(', ')}',
      if (resumed > 0) '$resumed piece${resumed == 1 ? '' : 's'} carried on after breaking off',
      if (dropped > 0) '$dropped piece${dropped == 1 ? '' : 's'} let go after a seek',
      ..._trouble,
    ].join(' · ');
  }
}
