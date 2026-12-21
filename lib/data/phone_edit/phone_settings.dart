import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';

import '../../core/interface_scale.dart' show InterfaceScale;
import '../../core/platform/tizen_tv.dart';
import '../../core/nav_sections.dart';
import '../../mpv/mpv.dart' show Upscaler;
import '../app_settings.dart';
import '../catalog/unreleased.dart' show UnreleasedMode;
import '../catalog/tmdb_key.dart' show TmdbKey;
import '../net.dart' show EncryptedDns;
import '../../core/lean.dart';
import '../../screens/home/home_look.dart' show HomeCardSize, HomeCards;
import '../playback/intro_db.dart' show SegmentKind;
import '../playback/player_engine.dart';
import '../sources/addons.dart';
import '../sources/debrid/debrid.dart';
import '../sources/film_sources/febbox_account.dart';
import '../sources/film_sources/film_sources.dart' show FilmSource;
import '../sources/film_sources/source_settings.dart';
import '../sources/torrents.dart';
import '../subtitles/subtitle_style.dart';
import '../usenet/newznab.dart' show Newznab;
import '../usenet/nntp.dart' show NntpResult, NntpTarget, nntpResultText, testProvider;
import '../usenet/usenet_profile_json.dart';
import '../usenet/usenet_sources.dart';


class PhoneNote {
  const PhoneNote(this.text, {this.bad = false});
  final String text;
  final bool bad;
  Map<String, Object?> toJson() => {'text': text, if (bad) 'bad': true};
}

class PhoneTook {
  const PhoneTook(this.what, [this.note]);
  final String? what;
  final PhoneNote? note;
}

abstract class PhoneItem {
  PhoneItem(this.id, this.title, [this.sub]);
  final String id;
  final String title;
  final String? sub;
  String get kind;
  Map<String, Object?> get fields => const {};

  List<Listenable> get watched => const [];

  Map<String, Object?> toJson() => {'id': id, 'kind': kind, 'title': title, 'sub': ?sub, ...fields};

  Future<PhoneTook?> take(Map<String, Object?> change);
}

class PhoneSection {
  const PhoneSection(this.id, this.title, this.blurb, this.items);
  final String id;
  final String title;
  final String blurb;
  final List<PhoneItem> items;
  Map<String, Object?> toJson() => {'id': id, 'title': title, 'blurb': blurb, 'items': [for (final i in items) i.toJson()]};
}

class _Group extends PhoneItem {
  _Group(String title) : super('group.$title', title);
  @override
  String get kind => 'group';
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async => null;
}

class _Toggle extends PhoneItem {
  _Toggle(this.setting, String title, [String? sub]) : super(setting.key, title, sub);
  final Setting<bool> setting;
  @override
  String get kind => 'toggle';
  @override
  Map<String, Object?> get fields => {'value': setting.value};
  @override
  List<Listenable> get watched => [setting];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! bool) return null;
    setting.set(v);
    return PhoneTook('$title: ${v ? 'on' : 'off'}');
  }
}

class _Choice<T> extends PhoneItem {
  _Choice(this.setting, String title, this.options, {String? sub, this.kind = 'choice', this.colors = const {}, this.shown}) : super(setting.key, title, sub);
  final Setting<T> setting;
  final List<(T, String)> options;
  final Map<T, int> colors;

  final T Function(T)? shown;
  @override
  final String kind;
  @override
  Map<String, Object?> get fields => {
    'value': shown?.call(setting.value) ?? setting.value,
    'options': [
      for (final (v, l) in options) {'v': v, 'l': l, if (colors[v] case final c?) 'c': cssColor(c)},
    ],
  };
  @override
  List<Listenable> get watched => [setting];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    for (final (o, l) in options) {
      if (o == v || (o is int && v is num && v == o)) {
        setting.set(o);
        return PhoneTook(l.isEmpty ? title : '$title: $l');
      }
    }
    return null;
  }
}

class _Stepper extends PhoneItem {
  _Stepper(this.setting, String title, {required this.min, required this.max, required this.step, this.fmt = 'plain', this.zero, String? sub})
    : super(setting.key, title, sub);
  final Setting<int> setting;
  final int min, max, step;
  final String fmt;
  final String? zero;
  @override
  String get kind => 'stepper';
  @override
  Map<String, Object?> get fields => {'value': setting.value, 'min': min, 'max': max, 'step': step, 'fmt': fmt, 'zero': ?zero};
  @override
  List<Listenable> get watched => [setting];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! num || v != v.roundToDouble()) return null;
    final n = v.toInt();
    if (n < min || n > max || (n - min) % step != 0) return null;
    setting.set(n);
    return PhoneTook('$title: ${_label(n)}');
  }

  String _label(int n) {
    if (n == 0 && zero != null) return zero!;
    return switch (fmt) {
      'tenths' => (n / 10).toStringAsFixed(n % 10 == 0 ? 0 : 1),
      'percent' => '$n%',
      'delay' => '${n > 0 ? '+' : '−'}${(n.abs() / 1000).toStringAsFixed(2)} s',
      _ => '$n',
    };
  }
}

class _Text extends PhoneItem {
  _Text(this.setting, String title, {required this.max, this.placeholder, String? sub}) : super(setting.key, title, sub);
  final Setting<String> setting;
  final int max;
  final String? placeholder;
  @override
  String get kind => 'text';
  @override
  Map<String, Object?> get fields => {'value': setting.value, 'max': max, 'placeholder': ?placeholder};
  @override
  List<Listenable> get watched => [setting];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! String) return null;
    final t = v.trim();
    if (t.isEmpty || t.length > max) return null;
    setting.set(t);
    return PhoneTook('$title: $t');
  }
}

String _size(int mb) => mb >= 1024 ? '${mb ~/ 1024} GB' : '$mb MB';

class _Trackers extends PhoneItem {
  _Trackers() : super(AppSettings.torrentTrackers.key, 'Your trackers', 'Added to every torrent. Separate them with spaces');
  @override
  String get kind => 'text';
  @override
  Map<String, Object?> get fields => {'value': Torrents.yourTrackers.join(' '), 'max': 4000, 'placeholder': 'udp://tracker.example.org:1337/announce'};
  @override
  List<Listenable> get watched => [AppSettings.torrentTrackers];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! String || v.length > 4000) return null;
    final list = Torrents.trackersIn(v);
    AppSettings.torrentTrackers.set(list.join('\n'));
    return PhoneTook('Your trackers: ${list.length}');
  }
}

class _SkipButton extends PhoneItem {
  _SkipButton(this.segment, String title) : super('play.skip.${segment.name}', title);
  final SegmentKind segment;
  static Set<String> get _off => AppSettings.skipButtonsOff.value.split(',').where((s) => s.isNotEmpty).toSet();
  @override
  String get kind => 'toggle';
  @override
  Map<String, Object?> get fields => {'value': !_off.contains(segment.name)};
  @override
  List<Listenable> get watched => [AppSettings.skipButtonsOff];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! bool) return null;
    final off = _off;
    v ? off.remove(segment.name) : off.add(segment.name);
    AppSettings.skipButtonsOff.set([for (final k in SegmentKind.values) if (off.contains(k.name)) k.name].join(','));
    return PhoneTook('${segment.action}: ${v ? 'on' : 'off'}');
  }
}

class _Order<T> extends PhoneItem {
  _Order(
    String id,
    String title, {
    String? sub,
    required this.list,
    required this.idOf,
    required this.labelOf,
    required this.isOn,
    required this.setOrder,
    required this.setOn,
    required this.reset,
    required this.watched,
    this.minOn = 1,
  }) : super(id, title, sub);
  final List<T> Function() list;
  final String Function(T) idOf;
  final String Function(T) labelOf;
  final bool Function(T) isOn;
  final void Function(List<T>) setOrder;
  final void Function(T, bool) setOn;
  final void Function() reset;
  final int minOn;
  @override
  final List<Listenable> watched;
  @override
  String get kind => 'order';
  @override
  Map<String, Object?> get fields => {
    'items': [for (final x in list()) {'id': idOf(x), 'l': labelOf(x), 'on': isOn(x)}],
    'minOn': minOn,
    'reset': 'Default order',
  };
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    if (change['reset'] == true) {
      reset();
      return PhoneTook('$title: default order');
    }
    final order = change['order'];
    final off = change['off'];
    if (order is! List || off is! List) return null;
    final now = list();
    final byId = {for (final x in now) idOf(x): x};
    final ids = order.whereType<String>().toList();
    if (ids.length != now.length || ids.toSet().length != ids.length || !ids.every(byId.containsKey)) return null;
    final offIds = off.whereType<String>().toSet();
    if (now.length - offIds.where(byId.containsKey).length < minOn) return null;
    setOrder([for (final id in ids) byId[id] as T]);
    for (final x in now) {
      if (!offIds.contains(idOf(x))) setOn(x, true);
    }
    for (final x in now) {
      if (offIds.contains(idOf(x))) setOn(x, false);
    }
    return PhoneTook('$title: changed');
  }
}

class _Addons extends PhoneItem {
  _Addons() : super('addons', 'Your addons', 'Paste a Stremio addon link to install it on the TV.');
  @override
  String get kind => 'addons';
  static String _idOf(Addon a) => sha256.convert(utf8.encode(a.manifestUrl)).toString().substring(0, 16);
  @override
  Map<String, Object?> get fields => {
    'placeholder': 'https://…/manifest.json  or  stremio://…',
    'items': [
      for (final a in Addons.list.value)
        {
          'id': _idOf(a),
          'l': a.name,
          'sub': [a.streams && a.subtitles ? 'Sources and subtitles' : (a.streams ? 'Sources' : 'Subtitles'), if (a.builtIn) 'built in', if (!a.enabled) 'off'].join(' · '),
          'removable': !a.builtIn,
        },
    ],
  };
  @override
  List<Listenable> get watched => [Addons.list];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final add = change['add'];
    if (add is String && add.trim().isNotEmpty && add.length <= 2000) {
      try {
        final a = await Addons.install(add.trim());
        final what = a.streams && a.subtitles ? ' (sources and subtitles)' : a.streams ? ' (sources)' : ' (subtitles)';
        return PhoneTook('Installed ${a.name}', PhoneNote('${a.name} is installed$what.'));
      } catch (e) {
        return PhoneTook(null, PhoneNote('$e', bad: true));
      }
    }
    final remove = change['remove'];
    if (remove is String) {
      final a = Addons.list.value.where((x) => _idOf(x) == remove && !x.builtIn).firstOrNull;
      if (a == null) return null;
      Addons.remove(a);
      return PhoneTook('Removed ${a.name}', PhoneNote('${a.name} is removed.'));
    }
    return null;
  }
}

class _DebridKey extends PhoneItem {
  _DebridKey() : super('debrid.key', Debrid.provider == null ? 'Key' : '${Debrid.provider!.label} key', "Kept in this TV's keychain. It never goes to your Vesper Movies account.");
  @override
  String get kind => 'secret';
  @override
  Map<String, Object?> get fields {
    final p = Debrid.provider;
    if (p == null) return {'value': '', 'placeholder': 'Pick a service first'};
    return {
      'value': Debrid.keyed.value.contains(p) ? 'saved' : '',
      'placeholder': 'Paste your ${p.label} API key',
      'href': p.keyPage,
      'hrefLabel': 'Where to find your ${p.label} key',
      'button': 'Save',
    };
  }

  @override
  List<Listenable> get watched => [AppSettings.debridProvider, Debrid.keyed];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final key = change['v'];
    final p = Debrid.provider;
    if (key is! String || key.trim().isEmpty || key.length > 500) return null;
    if (p == null) return const PhoneTook(null, PhoneNote('Pick a service first.', bad: true));
    final user = await Debrid.verify(p, key.trim());
    if (user == null) return PhoneTook(null, PhoneNote("${p.label} didn't accept that key. Check you copied all of it.", bad: true));
    await Debrid.saveKey(p, key.trim());
    return PhoneTook('Connected to ${p.label}', PhoneNote('Connected to ${p.label}. ${Debrid.describe(user)}'.trim()));
  }
}

class _FebBoxToken extends PhoneItem {
  _FebBoxToken() : super('febbox.token', 'FebBox UI token', "For films and shows from your own FebBox account. Kept in this TV's keychain; it never goes to your Vesper Movies account.");
  @override
  String get kind => 'secret';
  @override
  Map<String, Object?> get fields => {
    'value': FebBox.signedIn.value ? 'saved' : '',
    'placeholder': 'Paste your FebBox UI token',
    'button': 'Save',
  };

  @override
  List<Listenable> get watched => [FebBox.signedIn];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final token = change['v'];
    if (token is! String || token.trim().isEmpty || token.length > 2000) return null;
    try {
      final u = await FebBox.signIn(token);
      if (u == null) return const PhoneTook(null, PhoneNote("FebBox didn't accept that token. Check you copied all of it.", bad: true));
      return PhoneTook('FebBox is on and asked first', PhoneNote('Signed in to FebBox (${u.describe}). It is on and asked first.'));
    } catch (_) {
      return const PhoneTook(null, PhoneNote("Couldn't reach FebBox. Try again in a moment.", bad: true));
    }
  }
}

class _TmdbKey extends PhoneItem {
  _TmdbKey() : super('tmdb.key', 'TMDB key', "Your own key from themoviedb.org, used instead of Vesper Movies's. Kept in this TV's keychain; it never goes to your Vesper Movies account.");
  @override
  String get kind => 'secret';
  @override
  Map<String, Object?> get fields => {
    'value': TmdbKey.own.value ? 'saved' : '',
    'placeholder': 'Paste your API key or API Read Access Token',
    'href': 'https://www.themoviedb.org/settings/api',
    'hrefLabel': 'Where to find your TMDB key',
    'button': 'Save',
  };

  @override
  List<Listenable> get watched => [TmdbKey.own];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final key = change['v'];
    if (key is! String || key.trim().isEmpty || key.length > 2000) return null;
    try {
      if (!await TmdbKey.save(key)) return const PhoneTook(null, PhoneNote("TMDB didn't accept that key. Check you copied all of it.", bad: true));
      return const PhoneTook('Your TMDB key is used now', PhoneNote('Saved. TMDB is asked with your key now.'));
    } catch (_) {
      return const PhoneTook(null, PhoneNote("Couldn't reach TMDB. Try again in a moment.", bad: true));
    }
  }
}

class _Dns extends PhoneItem {
  _Dns()
    : super(
        AppSettings.dns.key,
        'Encrypted DNS',
        "Look up the sites Vesper Movies uses over HTTPS with the service you pick, instead of your network's DNS. "
            '${EncryptedDns.coverage(media3: PlayerEngine.isMedia3, tvPlayer: LinuxTv.isTv)}',
      );
  @override
  String get kind => 'select';
  @override
  Map<String, Object?> get fields => {
    'value': EncryptedDns.choice,
    'options': [for (final c in EncryptedDns.choices) {'v': c, 'l': EncryptedDns.label(c)}],
  };
  @override
  List<Listenable> get watched => [AppSettings.dns, AppSettings.dnsUrl];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! String || !EncryptedDns.choices.contains(v)) return null;
    if (v == EncryptedDns.custom && EncryptedDns.parseAddress(AppSettings.dnsUrl.value) == null) {
      return const PhoneTook(null, PhoneNote('Type your server\'s address in "Custom DNS server" below first.', bad: true));
    }
    AppSettings.dns.set(v);
    return PhoneTook('Encrypted DNS: ${EncryptedDns.label(v)}');
  }
}

class _DnsAddress extends PhoneItem {
  _DnsAddress() : super(AppSettings.dnsUrl.key, 'Custom DNS server', 'Its DNS-over-HTTPS address. Checked, then used. An IP address alone becomes https://<that address>/dns-query.');
  @override
  String get kind => 'text';
  @override
  Map<String, Object?> get fields => {'value': AppSettings.dnsUrl.value, 'max': 500, 'placeholder': 'https://dns.example.com/dns-query'};
  @override
  List<Listenable> get watched => [AppSettings.dnsUrl];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! String || v.trim().isEmpty || v.length > 500) return null;
    final problem = await EncryptedDns.chooseCustom(v);
    if (problem != null) return PhoneTook(null, PhoneNote('$problem.', bad: true));
    return PhoneTook('Encrypted DNS: your server', PhoneNote('Saved. Names are looked up with ${EncryptedDns.server} now.'));
  }
}

class _Lean extends PhoneItem {
  _Lean()
    : super(
        'device.lean',
        'Lighter interface',
        'Fewer animations and effects, so Vesper Movies stays quick on this TV. Switch it off for the full look if your TV keeps up',
      );
  @override
  String get kind => 'toggle';
  @override
  Map<String, Object?> get fields => {'value': Lean.on};
  @override
  List<Listenable> get watched => [Lean.changes];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! bool) return null;
    Lean.choose(v);
    return PhoneTook('$title: ${v ? 'on' : 'off'}');
  }
}

class _Engine extends PhoneItem {
  _Engine()
    : super(
        'device.engine',
        'Player engine',
        "Media3 is Android's own player. "
            'Upscaling, ambient lighting, the 5.1 limit and some subtitle styling need mpv. Applies from the next video',
      );
  @override
  String get kind => 'choice';
  @override
  Map<String, Object?> get fields => {
    'value': PlayerEngine.current,
    'options': const [
      {'v': PlayerEngine.media3, 'l': 'Media3'},
      {'v': PlayerEngine.mpv, 'l': 'mpv'},
    ],
  };
  @override
  List<Listenable> get watched => [PlayerEngine.changes];
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v != PlayerEngine.media3 && v != PlayerEngine.mpv) return null;
    PlayerEngine.choose(v as String);
    return PhoneTook('Player engine: ${v == PlayerEngine.media3 ? 'Media3' : 'mpv'}');
  }
}

class _Action extends PhoneItem {
  _Action(String id, String title, {String? sub, required this.button, required this.confirm, required this.run}) : super(id, title, sub);
  final String button;
  final String confirm;
  final void Function() run;
  @override
  String get kind => 'action';
  @override
  Map<String, Object?> get fields => {'button': button, 'confirm': confirm};
  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    run();
    return PhoneTook('$title: reset');
  }
}


const _usenetSecretNeeded = 'Enter the password or API key again: a saved one is only used for the server it was saved for.';

class _UsenetDraft {
  _UsenetDraft._();

  static final changes = ValueNotifier<int>(0);

  static String? providerId;
  static UsenetProvider provider = UsenetProvider();
  static String? indexerId;
  static UsenetIndexer indexer = UsenetIndexer(apiPath: '/api');
  static DateTime _touched = DateTime.now();

  static void changed() {
    _touched = DateTime.now();
    changes.value++;
  }

  static void check(UsenetSources s) {
    final stale = DateTime.now().difference(_touched) > const Duration(minutes: 15);
    if (stale || (providerId != null && !s.providers.any((p) => p.id == providerId))) {
      providerId = null;
      provider = UsenetProvider();
    }
    if (stale || (indexerId != null && !s.indexers.any((i) => i.id == indexerId))) {
      indexerId = null;
      indexer = UsenetIndexer(apiPath: '/api');
    }
    if (stale) _touched = DateTime.now();
  }

  static void pickProvider(String id) {
    final saved = UsenetSourcesStore.current.value.providers.where((p) => p.id == id).firstOrNull;
    providerId = saved?.id;
    provider = saved == null ? UsenetProvider() : saved.copyWith(password: '');
    changed();
  }

  static void pickIndexer(String id) {
    final saved = UsenetSourcesStore.current.value.indexers.where((i) => i.id == id).firstOrNull;
    indexerId = saved?.id;
    indexer = saved == null ? UsenetIndexer(apiPath: '/api') : saved.copyWith(apiKey: '');
    changed();
  }

  static UsenetProvider? get savedProvider => providerId == null ? null : UsenetSourcesStore.current.value.providers.where((p) => p.id == providerId).firstOrNull;
  static UsenetIndexer? get savedIndexer => indexerId == null ? null : UsenetSourcesStore.current.value.indexers.where((i) => i.id == indexerId).firstOrNull;

  static ({UsenetProvider? provider, String? problem}) resolvedProvider() {
    final saved = savedProvider;
    var p = saved == null ? provider : provider.copyWith(enabled: saved.enabled);
    if (provider.password.isEmpty && saved != null && saved.password.isNotEmpty) {
      if (provider.identity != saved.identity) return (provider: null, problem: _usenetSecretNeeded);
      p = p.copyWith(password: saved.password);
    }
    final bad = p.problem;
    return bad == null ? (provider: p, problem: null) : (provider: null, problem: bad);
  }

  static ({UsenetIndexer? indexer, String? problem}) resolvedIndexer() {
    final saved = savedIndexer;
    var x = saved == null ? indexer : indexer.copyWith(enabled: saved.enabled);
    if (indexer.apiKey.isEmpty && saved != null && saved.apiKey.isNotEmpty) {
      if (indexer.identity != saved.identity) return (indexer: null, problem: _usenetSecretNeeded);
      x = x.copyWith(apiKey: saved.apiKey);
    }
    final bad = x.problem;
    return bad == null ? (indexer: x, problem: null) : (indexer: null, problem: bad);
  }
}

String _withoutQuery(String url) {
  final q = url.indexOf('?');
  return q < 0 ? url : url.substring(0, q);
}

class _UsenetField extends PhoneItem {
  _UsenetField(String id, String title, {String? sub, required this.read, required this.write, this.placeholder, this.max = 500, this.secret = false, this.saved, this.done})
    : super(id, title, sub);
  final String Function() read;
  final Future<String?> Function(String) write;

  final String? done;
  final String? placeholder;
  final int max;
  final bool secret;

  final bool Function()? saved;

  @override
  String get kind => secret ? 'secret' : 'text';

  @override
  Map<String, Object?> get fields {
    if (!secret) return {'value': read(), 'max': max, 'placeholder': ?placeholder, 'button': 'OK'};
    final kept = saved?.call() ?? false;
    return {'value': kept ? 'saved' : '', 'placeholder': kept ? 'Saved. Leave blank to keep it.' : (placeholder ?? ''), 'button': 'OK'};
  }

  @override
  List<Listenable> get watched => [_UsenetDraft.changes, UsenetSourcesStore.current];

  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! String || v.length > max) return null;
    final bad = await write(v);
    _UsenetDraft.changed();
    if (bad != null) return PhoneTook(null, PhoneNote(bad, bad: true));
    final t = v.trim();
    return PhoneTook(secret ? '$title: typed' : (t.length > 60 ? '$title: changed' : '$title: $t'), done == null ? null : PhoneNote(done!));
  }
}

class _UsenetSwitch extends PhoneItem {
  _UsenetSwitch(String id, String title, {String? sub, required this.read, required this.write}) : super(id, title, sub);
  final bool Function() read;
  final void Function(bool) write;

  @override
  String get kind => 'toggle';
  @override
  Map<String, Object?> get fields => {'value': read()};
  @override
  List<Listenable> get watched => [_UsenetDraft.changes];

  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    if (v is! bool) return null;
    write(v);
    _UsenetDraft.changed();
    return PhoneTook('$title: ${v ? 'on' : 'off'}');
  }
}

class _UsenetPick<T> extends PhoneItem {
  _UsenetPick(String id, String title, {String? sub, required this.options, required this.read, required this.write, this.kind = 'choice'}) : super(id, title, sub);
  final List<(T, String)> options;
  final T Function() read;
  final Future<PhoneNote?> Function(T) write;
  @override
  final String kind;

  @override
  Map<String, Object?> get fields => {
    'value': read(),
    'options': [for (final (v, l) in options) {'v': v, 'l': l}],
  };

  @override
  List<Listenable> get watched => [_UsenetDraft.changes, UsenetSourcesStore.current];

  @override
  Future<PhoneTook?> take(Map<String, Object?> change) async {
    final v = change['v'];
    for (final (o, l) in options) {
      if (o == v || (o is int && v is num && v == o)) {
        final note = await write(o);
        _UsenetDraft.changed();
        return PhoneTook(note != null && note.bad ? null : '$title: $l', note);
      }
    }
    return null;
  }
}

class _UsenetAction extends PhoneItem {
  _UsenetAction(String id, String title, {String? sub, required this.button, required this.run}) : super(id, title, sub);
  final String button;
  final Future<PhoneTook> Function() run;

  @override
  String get kind => 'action';
  @override
  Map<String, Object?> get fields => {'button': button, 'confirm': ''};

  @override
  Future<PhoneTook?> take(Map<String, Object?> change) => run();
}

Future<String?> _usenetNumber(String v, int lo, int hi, String what, void Function(int) set) async {
  final n = int.tryParse(v.trim());
  if (n == null || n < lo || n > hi) return 'Use a $what from $lo to $hi.';
  set(n);
  return null;
}

Future<PhoneNote> _usenetSave(UsenetSources Function(UsenetSources) change, String done) async {
  await UsenetSourcesStore.load();
  final problem = await UsenetSourcesStore.save(change(UsenetSourcesStore.current.value));
  return problem == null ? PhoneNote(done) : PhoneNote(problem, bad: true);
}

final _usenetPriorityOptions = [for (var n = 1; n <= 5; n++) (n, n == 1 ? '1 (highest)' : (n == 5 ? '5 (lowest)' : '$n'))];

List<PhoneItem> _usenetItems() {
  unawaited(UsenetSourcesStore.load());
  final s = UsenetSourcesStore.current.value;
  _UsenetDraft.check(s);
  final builtIn = s.preset != UsenetPreset.original && s.preset != UsenetPreset.custom;
  final custom = s.customProfile;
  String presetName(UsenetPreset p) => p == UsenetPreset.custom ? UsenetProfileJson.nameOf(custom) : p.label;
  return [
    _Group('NNTP provider'),
    _UsenetPick<String>(
      'usenet.provider',
      'Provider',
      sub: 'Pick one of yours to change, or add a new one. Nothing changes on the TV until you press Save provider.',
      kind: 'select',
      options: [('', 'Add a new provider'), for (final p in s.providers) (p.id, '${p.name} (${p.host})')],
      read: () => _UsenetDraft.providerId ?? '',
      write: (id) async {
        _UsenetDraft.pickProvider(id);
        return null;
      },
    ),
    _UsenetField('usenet.provider.name', 'Name', placeholder: 'My provider', max: 80, read: () => _UsenetDraft.provider.name, write: (v) async {
      _UsenetDraft.provider = _UsenetDraft.provider.copyWith(name: v.trim());
      return null;
    }),
    _UsenetField('usenet.provider.host', 'Server host', placeholder: 'news.example.com', max: 253, read: () => _UsenetDraft.provider.host, write: (v) async {
      _UsenetDraft.provider = _UsenetDraft.provider.copyWith(host: v.trim());
      return null;
    }),
    _UsenetField('usenet.provider.port', 'Port', placeholder: '563', max: 5, read: () => '${_UsenetDraft.provider.port}',
        write: (v) => _usenetNumber(v, 1, 65535, 'port', (n) => _UsenetDraft.provider = _UsenetDraft.provider.copyWith(port: n))),
    _UsenetSwitch('usenet.provider.tls', 'Use TLS', sub: 'A secure connection: usually port 563, or 119 without', read: () => _UsenetDraft.provider.tls, write: (on) {
      final port = _UsenetDraft.provider.port;
      _UsenetDraft.provider = _UsenetDraft.provider.copyWith(tls: on, port: port == 119 || port == 563 ? (on ? 563 : 119) : port);
    }),
    _UsenetField('usenet.provider.username', 'Username', max: 500, read: () => _UsenetDraft.provider.username, write: (v) async {
      _UsenetDraft.provider = _UsenetDraft.provider.copyWith(username: v);
      return null;
    }),
    _UsenetField(
      'usenet.provider.password',
      'Password',
      secret: true,
      placeholder: 'Password',
      read: () => '',
      saved: () => _UsenetDraft.provider.password.isNotEmpty || (_UsenetDraft.savedProvider?.password.isNotEmpty ?? false),
      write: (v) async {
        _UsenetDraft.provider = _UsenetDraft.provider.copyWith(password: v);
        return null;
      },
    ),
    _UsenetField('usenet.provider.connections', 'Connection allowance', sub: 'How many connections your account allows at once (1 to 4096)', placeholder: '20', max: 4,
        read: () => '${_UsenetDraft.provider.connections}',
        write: (v) => _usenetNumber(v, 1, 4096, 'number', (n) => _UsenetDraft.provider = _UsenetDraft.provider.copyWith(connections: n))),
    _UsenetPick<int>(
      'usenet.provider.priority',
      'Priority',
      sub: 'Providers of the same priority share the work. Lower priorities are only asked for articles the higher ones are missing.',
      options: _usenetPriorityOptions,
      read: () => _UsenetDraft.provider.priority,
      write: (n) async {
        _UsenetDraft.provider = _UsenetDraft.provider.copyWith(priority: n);
        return null;
      },
    ),
    _UsenetAction('usenet.provider.test', 'Test provider', sub: 'Signs in with what is filled in above, before anything is saved.', button: 'Test', run: () async {
      final r = _UsenetDraft.resolvedProvider();
      final p = r.provider;
      if (p == null) return PhoneTook(null, PhoneNote(r.problem!, bad: true));
      final target = NntpTarget(host: p.host, port: p.port, tls: p.tls, username: p.username, password: p.password);
      final result = await testProvider(target, allowPrivate: AppSettings.usenetAllowPrivate.value);
      return PhoneTook('Tested ${p.name}', PhoneNote(nntpResultText(result, anonymous: target.anonymous), bad: result != NntpResult.success));
    }),
    _UsenetAction('usenet.provider.save', 'Save provider', sub: 'On the TV, in its keychain. Turning it off, moving it and deleting it are done on the TV.', button: 'Save', run: () async {
      final r = _UsenetDraft.resolvedProvider();
      final p = r.provider;
      if (p == null) return PhoneTook(null, PhoneNote(r.problem!, bad: true));
      final note = await _usenetSave((now) {
        final list = [...now.providers];
        final i = list.indexWhere((x) => x.id == p.id);
        if (i >= 0) {
          list[i] = p;
        } else {
          list.add(p);
        }
        return now.copyWith(providers: list);
      }, 'Saved on the TV.');
      if (note.bad) return PhoneTook(null, note);
      _UsenetDraft.providerId = p.id;
      _UsenetDraft.provider = p.copyWith(password: '');
      _UsenetDraft.changed();
      return PhoneTook('Usenet provider saved: ${p.name}', note);
    }),
    _Group('Newznab indexer'),
    _UsenetPick<String>(
      'usenet.indexer',
      'Indexer',
      sub: "Pick one of yours to change, or add a new one. Enter the indexer's address; the API path (usually /api) is added to it. Newznab, Prowlarr and NZBHydra work.",
      kind: 'select',
      options: [('', 'Add a new indexer'), for (final x in s.indexers) (x.id, '${x.name} (${x.shownEndpoint})')],
      read: () => _UsenetDraft.indexerId ?? '',
      write: (id) async {
        _UsenetDraft.pickIndexer(id);
        return null;
      },
    ),
    _UsenetField('usenet.indexer.name', 'Name', placeholder: 'My indexer', max: 80, read: () => _UsenetDraft.indexer.name, write: (v) async {
      _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(name: v.trim());
      return null;
    }),
    _UsenetField('usenet.indexer.url', 'URL', placeholder: 'https://indexer.example', max: 2000, read: () => _withoutQuery(_UsenetDraft.indexer.apiUrl), write: (v) async {
      final t = v.trim();
      if (t != _withoutQuery(_UsenetDraft.indexer.apiUrl)) _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(apiUrl: t);
      return null;
    }),
    _UsenetField('usenet.indexer.path', 'API path', placeholder: '/api', max: 200, read: () => _UsenetDraft.indexer.apiPath, write: (v) async {
      _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(apiPath: v.trim());
      return null;
    }),
    _UsenetField(
      'usenet.indexer.key',
      'API key',
      secret: true,
      placeholder: 'API key',
      read: () => '',
      saved: () => _UsenetDraft.indexer.apiKey.isNotEmpty || (_UsenetDraft.savedIndexer?.apiKey.isNotEmpty ?? false),
      write: (v) async {
        _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(apiKey: v.trim());
        return null;
      },
    ),
    _UsenetPick<int>(
      'usenet.indexer.fetch',
      'Fetch limit',
      sub: 'Results read per search from this indexer before the filters. Unlimited reads every page there is, which can take longer and uses more API hits.',
      kind: 'select',
      options: const [(-1, 'Use global setting'), (0, 'Unlimited'), (100, '100'), (200, '200'), (500, '500'), (1000, '1000')],
      read: () => _UsenetDraft.indexer.fetchLimit ?? -1,
      write: (n) async {
        _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(fetchLimit: () => n < 0 ? null : n);
        return null;
      },
    ),
    _UsenetPick<int>(
      'usenet.indexer.priority',
      'Priority',
      sub: 'It decides which copy of a repeated release is kept, and which indexers are searched first when lower ones are only a fallback.',
      options: _usenetPriorityOptions,
      read: () => _UsenetDraft.indexer.priority,
      write: (n) async {
        _UsenetDraft.indexer = _UsenetDraft.indexer.copyWith(priority: n);
        return null;
      },
    ),
    _UsenetAction('usenet.indexer.test', 'Test indexer', sub: 'Asks it for its capabilities and one result with what is filled in above (one API hit).', button: 'Test', run: () async {
      final r = _UsenetDraft.resolvedIndexer();
      final x = r.indexer;
      if (x == null) return PhoneTook(null, PhoneNote(r.problem!, bad: true));
      final result = await Newznab.instance.test(x);
      return PhoneTook('Tested ${x.name}', PhoneNote(result.message, bad: !result.ok));
    }),
    _UsenetAction('usenet.indexer.save', 'Save indexer', sub: 'On the TV, in its keychain. Turning it off, moving it and deleting it are done on the TV.', button: 'Save', run: () async {
      final r = _UsenetDraft.resolvedIndexer();
      final x = r.indexer;
      if (x == null) return PhoneTook(null, PhoneNote(r.problem!, bad: true));
      final note = await _usenetSave((now) {
        final list = [...now.indexers];
        final i = list.indexWhere((y) => y.id == x.id);
        if (i >= 0) {
          list[i] = x;
        } else {
          list.add(x);
        }
        return now.copyWith(indexers: list);
      }, 'Saved on the TV.');
      if (note.bad) return PhoneTook(null, note);
      _UsenetDraft.indexerId = x.id;
      _UsenetDraft.indexer = x.copyWith(apiKey: '');
      _UsenetDraft.changed();
      return PhoneTook('Usenet indexer saved: ${x.name}', note);
    }),
    _Group('Sorting'),
    _UsenetPick<String>(
      'usenet.preset',
      'Sorting profile',
      sub: UsenetProfileJson.presetDescription(s.preset),
      kind: 'select',
      options: [for (final p in UsenetPreset.values) if (p != UsenetPreset.custom || custom != null) (p.name, presetName(p))],
      read: () => UsenetSourcesStore.current.value.preset.name,
      write: (name) async {
        final p = UsenetPreset.values.firstWhere((x) => x.name == name);
        return _usenetSave((now) => now.copyWith(preset: p), 'Saved on the TV.');
      },
    ),
    if (builtIn)
      _UsenetPick<String>(
        'usenet.language',
        'Preferred language',
        sub: 'Releases labelled with this audio language come before quality and size. Other and unlabelled releases stay available.',
        kind: 'select',
        options: [('', UsenetProfileJson.languageLabel('')), for (final c in UsenetSources.languages) (c, UsenetProfileJson.languageLabel(c))],
        read: () => UsenetSourcesStore.current.value.preferredLanguage,
        write: (code) => _usenetSave((now) => now.copyWith(preferredLanguage: code), 'Saved on the TV.'),
      ),
    _UsenetField(
      'usenet.profile',
      'Your own sorting profile',
      sub: custom == null
          ? 'Paste a profile copied from Vesper Movies (Settings > Sources > Usenet > Your own sorting profile > Copy) to use it on the TV.'
          : 'The one saved now is in the box, to copy. Paste another over it to use that one instead.',
      placeholder: 'Paste a sorting profile here',
      max: 11000,
      done: 'Saved on the TV. It is the sorting profile now.',
      read: () {
        final p = UsenetSourcesStore.current.value.customProfile;
        return p == null ? '' : jsonEncode(p);
      },
      write: (v) async {
        if (v.trim().isEmpty) return 'Paste a sorting profile first.';
        final r = UsenetProfileJson.parse(v);
        if (r.profile == null) return r.problem;
        final note = await _usenetSave((now) => now.copyWith(customProfile: () => r.profile, preset: UsenetPreset.custom), '');
        return note.bad ? note.text : null;
      },
    ),
  ];
}

String cssColor(int argb) {
  String hex(int v) => v.toRadixString(16).padLeft(2, '0');
  final a = (argb >> 24) & 0xFF;
  final rgb = '#${hex((argb >> 16) & 0xFF)}${hex((argb >> 8) & 0xFF)}${hex(argb & 0xFF)}';
  return a == 0xFF ? rgb : '$rgb${hex(a)}';
}

List<PhoneSection> phoneSections({required List<SubtitleFontChoice> fonts}) {
  final m3 = PlayerEngine.isMedia3;
  final lg = LinuxTv.isTv;
  return [
    PhoneSection('playback', 'Playback', 'How videos play by default.', [
      _Toggle(AppSettings.streamingMode, 'Streaming mode', "On: videos play right away from Vesper Movies's servers. Off: pick a source from your addons first"),
      _Toggle(
        AppSettings.autoplayBest,
        'Autoplay the best source',
        'With streaming mode off: the Next episode button plays the best match from your addons. Nothing starts by itself',
      ),
      _Toggle(AppSettings.autoSourceSwap, 'Auto-swap stalled sources', 'Try the next source automatically if one fails to start or stalls'),
      _Toggle(AppSettings.hideCamStreams, 'Hide CAM / TS copies', 'Hide camera and telesync copies from source lists and autoplay'),
      _Toggle(AppSettings.preferExternalPlayer, 'Prefer external player', 'Open videos directly in VLC, Infuse or your device player and pause Vesper Movies'),
      _Choice<String>(AppSettings.externalPlayerName, 'External player app', const [
        ('', 'Automatic'),
        ('VLC', 'VLC'),
        ('MPC-HC', 'MPC-HC'),
        ('MPC-BE', 'MPC-BE'),
        ('PotPlayer', 'PotPlayer'),
        ('Infuse', 'Infuse'),
        ('Another app', 'Another app'),
      ], sub: 'Which external player opens first when available'),
      _Toggle(AppSettings.p2pStreaming, 'P2P streaming', 'Play torrent sources. You connect directly to other people, who can see your IP address'),
      _Choice<String>(AppSettings.preferredQuality, 'Preferred quality',
          const [('auto', 'Automatic'), ('best', 'Best there is'), ('2160', '4K'), ('1080', '1080p'), ('720', '720p'), ('480', '480p')],
          kind: 'select', sub: 'The quality a video starts in when its source has several, and on a phone or computer the link that plays when several answer. Automatic: where each source plays best'),
      _Choice<String>(AppSettings.audioLanguage, 'Audio language', [('', "The video's own"), for (final l in subtitleLanguages) (l, l)],
          kind: 'select', sub: 'The sound a video starts in when it has several'),
      _Toggle(AppSettings.audioServers, 'Servers in that language first',
          "With an audio language picked and a title that isn't in it already, the servers that say they're in it are tried before the rest"),
      _Toggle(AppSettings.autoNext, 'Auto next episode', 'Play the next episode when one ends'),
      _Choice<int>(AppSettings.autoNextSeconds, 'Next episode countdown', [for (final s in const [5, 10, 15, 30, 60]) (s, '${s}s')],
          sub: 'How long the Next episode card counts down before it plays'),
      _Toggle(AppSettings.autoSubtitles, 'Auto-enable subtitles', 'Turn on captions in your language when a video starts'),
      _Toggle(AppSettings.gamepad, 'Game controllers', 'Navigate and control the player with an Xbox, PlayStation or other controller'),
      _Choice<int>(AppSettings.seekSeconds, 'Seek amount', [for (final s in const [5, 10, 15, 30]) (s, '${s}s')], sub: 'Per skip, with left and right in the player'),
      _Group('Skip buttons the player offers'),
      for (final (k, name) in const [(SegmentKind.intro, 'Intro'), (SegmentKind.recap, 'Recap'), (SegmentKind.preview, 'Preview'), (SegmentKind.credits, 'Credits')])
        _SkipButton(k, name),
      _Group('Network'),
      _Dns(),
      _DnsAddress(),
    ]),
    if (Torrents.supported)
      PhoneSection('torrents', 'Torrents', 'For torrent sources, with P2P streaming on.', [
        _Choice<int>(AppSettings.torrentMemory, 'Memory', [for (final m in Torrents.memoryChoices) (m, _size(m))],
            sub: 'More plays smoother; too much can close Vesper Movies on a TV with little memory', shown: (_) => Torrents.memory),
        _Choice<int>(AppSettings.torrentPreload, 'Load before playing', [for (final m in Torrents.preloadChoices) (m, _size(m))],
            sub: 'More takes longer to start, with fewer stops early on', shown: (_) => Torrents.preload),
        _Choice<int>(AppSettings.torrentConnections, 'Connections', [for (final n in Torrents.connectionChoices) (n, '$n')],
            sub: 'Peers per torrent at once', shown: (_) => Torrents.connections),
        _Toggle(AppSettings.torrentUpload, 'Upload while watching', 'Peers send more to those who share. Off: download only'),
        _Toggle(AppSettings.publicTrackers, 'Public trackers', 'Add well-known public trackers to every torrent'),
        _Trackers(),
      ]),
    if (!lg) PhoneSection('player', 'Sound and picture', 'Set for this TV only.', [
      if (PlayerEngine.offered) _Engine(),
      if (m3) _Toggle(AppSettings.mpvHandOver, "Switch to mpv when Media3 can't play", 'mpv carries on from the same spot. Off: the video is said not to play'),
      if (TizenTv.isTv)
        _Toggle(AppSettings.tvConverter, 'Convert films for the TV', "Sound it can't play (DTS, TrueHD) becomes Dolby Digital. Off: files go to the TV as they are"),
      if (m3)
        _Choice<String>(AppSettings.videoDecoding, 'Video decoding', [for (final d in PlayerEngine.decodings) (d, PlayerEngine.decodingLabel(d))],
            sub: "Automatic: the TV's decoders, and the app's for what they can't play, up to 1080p. Software: every video in the app, slow at 4K"),
      _Stepper(AppSettings.audioDelayMs, 'Audio sync', min: -5000, max: 5000, step: 50, fmt: 'delay', zero: 'In sync', sub: 'Fixes lip-sync. + plays the sound later'),
      _Choice<String>(AppSettings.audioChannels, 'Channels', [const ('original', 'Original'), if (!m3) const ('surround51', '5.1'), const ('stereo', 'Stereo')], sub: 'Stereo folds surround down for headphones and TV speakers',
          shown: m3 ? (v) => v == 'surround51' ? 'original' : v : null),
      _Toggle(AppSettings.volumeLevelling, 'Volume levelling', 'Evens out quiet talk and loud action'),
      if (!Platform.isIOS) _Toggle(AppSettings.audioPassthrough, 'Passthrough', 'Sends Dolby and DTS, Atmos too, untouched to a TV or receiver that takes them. Not with levelling, stereo or other speeds'),
      if (!m3) _Choice<String>(AppSettings.upscaler, 'Upscaling', [for (final u in Upscaler.offered) (u.id, u.label)]),
      if (!m3) _Toggle(AppSettings.ambientLight, 'Ambient lighting', 'Fills the black bars with a soft glow of the picture'),
      if (Platform.isWindows || Platform.isLinux) _Toggle(AppSettings.hdrOutput, 'HDR', 'Real HDR on an HDR screen. Off maps it to SDR'),
      if (Platform.isWindows || Platform.isAndroid) _Toggle(AppSettings.matchRefreshRate, 'Match refresh rate', "Switches the screen to the video's frame rate"),
    ]),
    PhoneSection('subtitles', 'Subtitles', 'Default captions for the player.', [
      _Choice<String>(AppSettings.subtitleLanguage, 'Default language', [('Off', 'None (Off)'), for (final l in subtitleLanguages) (l, l)], kind: 'select', sub: "If a video doesn't have it, or None is picked, no subtitles are loaded."),
      _Toggle(AppSettings.autoSyncSubtitles, 'Sync automatically', "Lines downloaded subtitles up with the video's own, or with the voices in it"),
      _Group('Caption style'),
      if (!m3)
        _Choice<String>(AppSettings.subtitleFont, 'Font', [
          for (final f in fonts) (f.family == SubtitleStyle.defaultFamily ? '' : f.family, f.name),
        ], kind: 'select', sub: 'Go Noto covers every language. Other fonts fall back to it for letters they lack.'),
      _Toggle(AppSettings.subtitleBold, 'Bold'),
      _Toggle(AppSettings.subtitleItalic, 'Italic'),
      _Stepper(AppSettings.subtitleSize, 'Text size', min: captionSizeMin, max: captionSizeMax, step: captionSizeStep),
      _Choice<int>(AppSettings.subtitleColor, 'Text colour', [for (final c in captionColors) (c, '')], kind: 'colors', colors: {for (final c in captionColors) c: c}),
      if (!m3) _Stepper(AppSettings.subtitleSpacing, 'Letter spacing', min: -20, max: 50, step: 5, fmt: 'tenths', zero: 'Normal'),
      _Group('Background box'),
      _Choice<int>(AppSettings.subtitleBackground, 'Box', [for (final v in captionBoxLevels) (v, v == 0 ? 'None' : '$v%')], sub: m3 ? 'A box behind the text. With no box, the outline below is used.' : 'A box behind the text. With no box, the outline and shadow below are used.'),
      _Choice<int>(AppSettings.subtitleBackColor, 'Box colour', [for (final c in captionBoxColors) (c, '')], kind: 'colors', colors: {for (final c in captionBoxColors) c: c}),
      _Group(m3 ? 'Outline' : 'Outline and shadow'),
      _Stepper(AppSettings.subtitleOutline, 'Outline', min: 0, max: 80, step: 5, fmt: 'tenths', zero: 'None', sub: m3 ? 'On or off: Media3 draws it at one thickness' : null),
      _Choice<int>(AppSettings.subtitleOutlineColor, 'Outline colour', [for (final c in captionOutlineColors) (c, '')], kind: 'colors', colors: {for (final c in captionOutlineColors) c: c}),
      if (!m3) ...[
        _Stepper(AppSettings.subtitleShadow, 'Shadow', min: 0, max: 60, step: 5, fmt: 'tenths', zero: 'None'),
        _Choice<int>(AppSettings.subtitleShadowColor, 'Shadow strength', const [(0x60000000, 'Soft'), (0xA0000000, 'Medium'), (0xFF000000, 'Strong')]),
        _Stepper(AppSettings.subtitleBlur, 'Soft edges', min: 0, max: 30, step: 5, fmt: 'tenths', zero: 'Off', sub: 'Blurs the outline a little'),
      ],
      _Group('Position'),
      _Choice<bool>(AppSettings.subtitleTop, 'Place at', const [(false, 'Bottom'), (true, 'Top')]),
      _Stepper(AppSettings.subtitleLift, 'Distance from the edge', min: 0, max: 45, step: 1, fmt: 'percent', zero: 'Edge', sub: "Of the screen's height. Bottom subtitles still move up while the controls show."),
      _Toggle(AppSettings.subtitleOnPicture, 'Keep on the picture', "Never put subtitles in a film's black bars"),
      if (!m3 && !lg) ...[
        _Group('Styled subtitles'),
        _Choice<String>(AppSettings.subtitleAss, 'Show them', const [('scale', 'Keep as made'), ('force', 'Use my style'), ('strip', 'Plain')], sub: 'Anime fansubs (ASS/SSA) often bring their own fonts, colours, signs and karaoke.'),
      ],
      _Action('subs.reset', 'Caption style', sub: 'Back to how Vesper Movies draws subtitles out of the box', button: 'Reset', confirm: 'Reset the caption style on the TV?', run: SubtitleStyle.resetCaption),
    ]),
    PhoneSection('appearance', 'Appearance', 'The light behind every page, how Home looks, and what the navbar shows.', [
      _Choice<String>(AppSettings.themeStyle, 'Style', const [('glow', 'Vesper Movies'), ('solid', 'Solid')],
          sub: "Vesper Movies: deep navy, your theme in the accents and glowing behind the pages. Solid: the whole app in your theme's colours"),
      _Choice<String>(AppSettings.themeId, 'Look', [for (final t in appThemes) (t.id, t.name)], colors: {for (final t in appThemes) t.id: t.swatch.toARGB32()}),
      _Choice<int>(AppSettings.uiScale, 'Interface size', [for (final s in InterfaceScale.steps) (s, '$s%')],
          sub: 'Everything bigger or smaller on the TV. Smaller fits more on the screen; bigger reads better from across the room'),
      _Group('Home'),
      _Choice<String>(AppSettings.homeCards, 'Cards', [for (final c in HomeCards.values) (c.name, c.label)],
          sub: 'Classic: each row in its own style. Posters or Backdrops: every card alike. Mixed: rows take turns'),
      _Choice<String>(AppSettings.homeCardSize, 'Card size', [for (final s in HomeCardSize.values) (s.name, s.label)]),
      _Toggle(AppSettings.homeHero, 'Hero carousel', 'The big slideshow at the top. Off: Home is only rows'),
      _Toggle(AppSettings.homeCategories, 'Genre and collection cards', "Explore genres, and each addon's More from cards"),
      _Toggle(AppSettings.homeAddonRows, 'Addon rows', "Your Stremio addons' catalogs as rows on Home. Off: only in Discover"),
      _Toggle(AppSettings.homePluginRows, 'Plugin rows', "Your plugin repositories' catalogs as rows on Home. Off: only in Discover"),
      _Choice<bool>(AppSettings.homeLogos, 'On backdrop cards', const [(true, 'Logo'), (false, 'Name')], sub: "The title's logo art, or its name in plain letters"),
      _Toggle(AppSettings.homeNames, 'Names under posters', "The title and its year under every poster: Home, Discover, Anime, My List and a title's rows"),
      _Choice<String>(AppSettings.unreleased, 'Unreleased titles', [for (final m in UnreleasedMode.values) (m.name, m.label)],
          sub: 'Where films and shows not out yet show. Coming soon always lists them'),
      _Group('Title pages and the player'),
      _Toggle(AppSettings.franchise, 'Complete franchise', "A film's page lists every film of its series, in release order"),
      _Toggle(AppSettings.contentWarning, 'Content warning', "The rating and what's in a film or episode, top left for a few seconds as it starts"),
      _Group('Interface'),
      _Lean(),
      _Toggle(
        AppSettings.frameTiming,
        'Show frame timing',
        'Graphs of how long each frame takes to draw, over every page, with the renderer, the picture memory in use and the screen size. For testing: a photo of it shows how this TV copes',
      ),
      if (defaultTargetPlatform == TargetPlatform.android)
        _Choice<String>(
          AppSettings.renderer,
          'Renderer',
          const [('', 'Automatic'), ('skia', 'Skia'), ('impeller', 'Impeller')],
          sub: 'What draws Vesper Movies. One can be quicker than the other on a given TV: compare them with the frame timing. '
              'Automatic picks for this TV. A change applies the next time Vesper Movies starts',
          shown: (v) => const ['skia', 'impeller'].contains(v) ? v : '',
        ),
      _Order<NavItem>(
        'nav',
        'Navigation',
        sub: 'The sections in the navbar, in order. Switch one off to hide it. Vesper Movies opens on the first one showing.',
        list: () => NavLayout.all,
        idOf: (s) => s.id,
        labelOf: (s) => s.label,
        isOn: (s) => NavLayout.visible.contains(s),
        setOrder: NavLayout.setOrder,
        setOn: NavLayout.setOn,
        reset: NavLayout.reset,
        watched: [NavLayout.changes],
      ),
    ]),
    PhoneSection('sources', 'Sources', 'Where films and shows play from, and in what order.', [
      _FebBoxToken(),
      _Order<FilmSource>(
        'sources',
        'Film and TV sources',
        sub: 'Asked from the top down, and the first to answer plays. Switch one off to skip it.',
        list: orderedFilmSources,
        idOf: (s) => s.id,
        labelOf: (s) => s.name,
        isOn: filmSourceOn,
        setOrder: setFilmSourceOrder,
        setOn: setFilmSourceOn,
        reset: () {
          AppSettings.sourceOrder.set('');
          AppSettings.sourcesOff.set('');
        },
        watched: [AppSettings.sourceOrder, AppSettings.sourcesOff, FebBox.signedIn],
      ),
    ]),
    PhoneSection('addons', 'Addons', 'Stremio addons for sources and subtitles.', [
      _Toggle(AppSettings.addonsAutoUpdate, 'Auto-update addons on launch', 'Checks installed addon manifests and repos automatically'),
      _TmdbKey(),
      _Addons(),
    ]),
    PhoneSection('debrid', 'Debrid', 'Stream torrents from a debrid service instead of peer to peer.', [
      _Choice<String>(
        AppSettings.debridProvider,
        'Service',
        [('', 'None'), for (final p in DebridProvider.values) (p.id, p.label)],
        sub: 'A debrid service downloads the torrent on its own servers and streams it to you over HTTPS.',
      ),
      _DebridKey(),
      _Toggle(AppSettings.debridOn, 'Play torrents through debrid', 'With a service and its key: torrents play from it instead of peer to peer'),
      _Toggle(AppSettings.syncDebridKeys, 'Sync debrid keys across devices', 'Opt-in: share saved debrid API keys with your other signed-in devices'),
    ]),
    PhoneSection(
      'usenet',
      'Usenet',
      "Your own Usenet providers and Newznab indexers, typed here instead of with the remote. Passwords and API keys are kept in the TV's keychain and never shown here.",
      _usenetItems(),
    ),
    PhoneSection('lists', 'Lists and tracking', 'What you watch here keeps your lists there up to date, once connected on the TV.', [
      _Toggle(AppSettings.trackAniList, 'Update AniList progress', 'Anime episodes you finish here count there'),
      _Toggle(AppSettings.trackAniListManga, 'Update AniList manga progress', 'Manga chapters you read to the end here count on your manga list there'),
      _Toggle(AppSettings.trackRewatches, 'Count rewatches', 'Finishing episode 1 of something you completed starts a rewatch there'),
      _Group('Simkl'),
      _Toggle(AppSettings.simklScrobble, 'Scrobble what I watch', 'Films, shows and anime, as you play them'),
      _Toggle(AppSettings.simklList, 'Sync My List', 'Adding here puts it on your Simkl plan to watch'),
      _Toggle(AppSettings.simklHistory, 'History removals reach Simkl', 'Removing a title from History here also clears its watch history on Simkl'),
      _Group('Trakt'),
      _Toggle(AppSettings.traktScrobble, 'Scrobble what I watch', 'Films, shows and anime, as you play them'),
      _Toggle(AppSettings.traktList, 'Sync My List', 'Adding here puts it on your Trakt watchlist'),
      _Toggle(AppSettings.traktHistory, 'History removals reach Trakt', 'Removing a title from History here also removes the plays Vesper Movies sent to Trakt'),
    ]),
    PhoneSection('profile', 'Profile and more', 'Your name here, music, privacy and updates.', [
      _Text(AppSettings.displayName, 'Display name', max: 24, placeholder: 'Your name'),
      _Toggle(AppSettings.hideSpoilers, 'Hide spoilers (Spoiler Guard)', 'Hides episode descriptions, overviews and ratings'),
      _Toggle(AppSettings.hideCopyAndDownload, 'Hide Copy Link & Download buttons', 'Hides link copying and download actions in player & sources'),
      _Toggle(AppSettings.disableTorrentDebrid, 'Disable Torrent & Debrid sources', 'Direct HTTPS/server streams only'),
      _Toggle(AppSettings.disableLiveTvSources, 'Hide Live TV tab & sources', 'Removes Live TV from navigation'),
      _Toggle(AppSettings.musicAutoplay, 'Music autoplay', 'When your queue runs out, keep playing songs like the last one.'),
      _Toggle(AppSettings.updateAuto, 'Check for updates automatically', 'Looks for a new version when Vesper Movies starts, and tells you'),
    ]),
  ];
}
