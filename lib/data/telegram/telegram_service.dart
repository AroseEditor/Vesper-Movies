
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' show min;

import 'package:flutter/foundation.dart';
import 'package:mtflute/mtflute.dart' hide Object;
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/platform/apple_tv.dart';
import '../../core/platform/platform_detector.dart';
import '../../core/platform/tizen_tv.dart';
import '../../core/platform/webos.dart';
import 'telegram.dart';
import 'telegram_keys.dart';
import 'telegram_relay.dart';
import 'telegram_store.dart';

class TelegramService implements TelegramBackend {
  TelegramService._();
  static final instance = TelegramService._();

  final _auth = ValueNotifier(const TgAuth(TgStep.starting));
  final _problem = ValueNotifier<String?>(null);
  final _busy = ValueNotifier(false);
  final _proxy = ValueNotifier<TgProxy?>(null);
  final _ownKey = ValueNotifier(false);
  final _places = ValueNotifier<List<TgPlace>>(const []);

  @override
  ValueListenable<TgAuth> get auth => _auth;
  @override
  ValueListenable<String?> get problem => _problem;
  @override
  ValueListenable<bool> get busy => _busy;
  @override
  ValueListenable<TgProxy?> get proxy => _proxy;
  @override
  ValueListenable<bool> get ownKey => _ownKey;
  @override
  ValueListenable<List<TgPlace>> get places => _places;

  Future<void>? _starting;
  (int, String)? _key;
  TgSaved? _saved;
  String _appVersion = '1.0';

  MtpClient? _main;
  MtpClient? _login;
  int _flow = 0;
  String? _phone, _codeHash;

  final _peers = <String, InputPeer>{};
  final _titles = <String, String>{};
  final _chatPhotos = <String, (int, int)>{};
  final _docs = <String, DocumentObj>{};


  @override
  Future<void> start() => _starting ??= _start();

  Future<void> _start() async {
    try {
      _appVersion = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    _proxy.value = await TelegramStore.proxy();
    final own = await TelegramStore.appKey();
    _ownKey.value = own != null;
    _key = own ?? (hasBuiltInTelegramKey ? (builtInTelegramApiId, builtInTelegramApiHash) : null);
    _places.value = await TelegramStore.places();
    if (_key == null) {
      _auth.value = const TgAuth(TgStep.noKey);
      return;
    }
    final saved = await TelegramStore.session();
    if (saved == null || saved.apiId != _key!.$1) {
      if (saved != null) await TelegramStore.saveSession(null);
      _auth.value = const TgAuth(TgStep.signedOut);
      return;
    }
    _saved = saved;
    _auth.value = TgAuth(TgStep.signedIn, name: saved.name, username: saved.username);
  }

  static String get _device {
    if (AppleTv.isTv) return 'Apple TV';
    if (WebOS.isTv) return 'LG TV';
    if (TizenTv.isTv) return 'Samsung TV';
    if (Platform.isAndroid) return PlatformDetector.isTVDevice() ? 'Android TV' : 'Android';
    if (Platform.isIOS) return 'iPhone or iPad';
    if (Platform.isMacOS) return 'Mac';
    if (Platform.isWindows) return 'Windows PC';
    return 'Linux PC';
  }

  MtpClient _newClient({int dc = 2, String? session, bool worker = false}) {
    final key = _key!;
    final p = _proxy.value;
    final secret = p?.secretBytes;
    final c = MtpClient(
      appId: key.$1,
      appHash: key.$2,
      dcId: dc,
      stringSession: session,
      deviceModel: 'Vesper Movies on $_device',
      systemVersion: Platform.operatingSystem,
      appVersion: 'Vesper Movies $_appVersion',
      langCode: 'en',
      timeout: const Duration(seconds: 20),
      proxy: p != null && p.kind == TgProxyKind.socks5 ? Proxy.socks5(p.host, p.port, username: p.user, password: p.pass) : null,
      mtproxy: p != null && p.kind == TgProxyKind.mtproto && secret != null ? MtProxy(host: p.host, port: p.port, secret: secret) : null,
    );
    c.workerMode = worker;
    c.invokeRetryBudget = const Duration(seconds: 25);
    c.logger.level = kDebugMode ? LogLevel.warn : LogLevel.off;
    return c;
  }

  Future<MtpClient> _client() async {
    await start();
    final saved = _saved;
    if (_key == null || saved == null) throw const TgTrouble('Sign in to Telegram first.');
    _touch();
    return _main ??= _newClient(session: saved.session, worker: true);
  }

  Future<T> _call<T>(Future<T> Function(MtpClient c) work) async {
    final c = await _client();
    try {
      return await work(c);
    } on TgError catch (e) {
      if (_lost(e)) {
        await _signedOutElsewhere();
        throw TgTrouble(tgSay(e));
      }
      rethrow;
    }
  }

  static bool _lost(TgError e) =>
      e.matches('AUTH_KEY_UNREGISTERED') || e.matches('SESSION_REVOKED') || e.matches('SESSION_EXPIRED') || e.matches('USER_DEACTIVATED') || e.matches('AUTH_KEY_INVALID');

  Future<void> _signedOutElsewhere() async {
    await _closeAll();
    _saved = null;
    await TelegramStore.forgetAccount();
    _places.value = const [];
    _forgetLearned();
    _problem.value = 'Your Telegram sign-in ended (signed out from another device?). Sign in again.';
    _auth.value = const TgAuth(TgStep.signedOut);
  }

  Timer? _idle;

  void _touch() {
    _idle?.cancel();
    _idle = Timer(const Duration(minutes: 4), () {
      if (TelegramRelay.instance.busy) {
        _touch();
        return;
      }
      unawaited(_closeWorking());
    });
  }

  Future<void> _closeWorking() async {
    final main = _main;
    _main = null;
    final senders = [for (final l in _senders.values) ...l];
    _senders.clear();
    for (final s in senders) {
      unawaited(s.ready.then((c) => c.close(), onError: (Object _) {}));
    }
    if (main != null) {
      try {
        await main.close();
      } catch (_) {}
    }
  }

  Future<void> _closeLogin() async {
    final l = _login;
    _login = null;
    if (l != null) {
      try {
        await l.close();
      } catch (_) {}
    }
  }

  Future<void> _closeAll() async {
    _idle?.cancel();
    await _closeLogin();
    await _closeWorking();
    TelegramRelay.instance.forgetAll();
  }

  void _forgetLearned() {
    _peers.clear();
    _titles.clear();
    _chatPhotos.clear();
    _docs.clear();
    _thumbs.clear();
    _photos.clear();
    _chatList.clear();
    _chatsDone = false;
    _chatOffset = null;
  }

  Future<void> _saveSession(MtpClient c) async {
    final s = _saved;
    if (s == null) return;
    _saved = TgSaved(session: c.exportSession(), apiId: s.apiId, name: s.name, username: s.username);
    await TelegramStore.saveSession(_saved);
  }


  void _fail(Object e, int flow) {
    if (flow != _flow) return;
    _busy.value = false;
    _problem.value = tgSay(e);
  }

  @override
  Future<void> signInWithQr() async {
    await start();
    if (_key == null) return;
    final flow = ++_flow;
    await _closeLogin();
    _problem.value = null;
    _busy.value = false;
    _auth.value = const TgAuth(TgStep.starting);
    var c = _login = _newClient();
    var scanned = Completer<void>();
    void onUpdate(TlObject u) {
      final inner = u is UpdateShort ? u.update : u;
      if (inner is UpdateLoginToken && !scanned.isCompleted) scanned.complete();
    }

    c.onUpdate(onUpdate);
    try {
      for (var round = 0; flow == _flow && round < 40; round++) {
        final r = await c.invoke(AuthExportLoginTokenRequest(apiId: _key!.$1, apiHash: _key!.$2, exceptIds: const []));
        if (flow != _flow) return;
        if (r is AuthLoginTokenObj) {
          _auth.value = TgAuth(TgStep.qr, qr: 'tg://login?token=${base64Url.encode(r.token).replaceAll('=', '')}');
          final left = DateTime.fromMillisecondsSinceEpoch(r.expires * 1000).difference(DateTime.now());
          final wait = left > const Duration(seconds: 3) && left < const Duration(seconds: 30) ? left : const Duration(seconds: 25);
          await Future.any([scanned.future, Future<void>.delayed(wait)]);
          if (scanned.isCompleted) scanned = Completer<void>();
          continue;
        }
        if (r is AuthLoginTokenMigrateTo) {
          c.removeUpdateHandler(onUpdate);
          unawaited(c.close().catchError((Object _) {}));
          c = _login = _newClient(dc: r.dcId);
          final done = await c.invoke(AuthImportLoginTokenRequest(token: r.token));
          if (flow != _flow) return;
          if (done is AuthLoginTokenSuccess) {
            await _finish(c, done.authorization, flow);
            return;
          }
          c.onUpdate(onUpdate);
          continue;
        }
        if (r is AuthLoginTokenSuccess) {
          await _finish(c, r.authorization, flow);
          return;
        }
      }
      if (flow == _flow) {
        _auth.value = const TgAuth(TgStep.signedOut);
        await _closeLogin();
      }
    } on TgError catch (e) {
      if (flow != _flow) return;
      if (e.matches('SESSION_PASSWORD_NEEDED')) {
        await _askPassword(c, flow);
        return;
      }
      _auth.value = const TgAuth(TgStep.signedOut);
      _fail(e, flow);
    } catch (e) {
      if (flow != _flow) return;
      _auth.value = const TgAuth(TgStep.signedOut);
      _fail(e, flow);
    } finally {
      c.removeUpdateHandler(onUpdate);
    }
  }

  @override
  void signInWithPhone() {
    if (_key == null) return;
    _flow++;
    unawaited(_closeLogin());
    _problem.value = null;
    _busy.value = false;
    _auth.value = TgAuth(TgStep.phone, phone: _phone);
  }

  @override
  Future<void> sendCode(String phone) async {
    final flow = _flow;
    final number = phone.replaceAll(RegExp(r'[^\d+]'), '');
    if (number.replaceAll('+', '').length < 6) {
      _problem.value = "That phone number isn't right. Put it with the country code, as +44 7700 900123.";
      return;
    }
    _busy.value = true;
    _problem.value = null;
    try {
      final c = _login ??= _newClient();
      final sent = await c.sendCode(number);
      if (flow != _flow) return;
      _phone = number;
      if (sent is AuthSentCodeSuccess) {
        await _finish(c, sent.authorization, flow);
        return;
      }
      if (sent is AuthSentCodeObj) {
        _codeHash = sent.phoneCodeHash;
        _busy.value = false;
        _auth.value = TgAuth(TgStep.code, phone: number, codeVia: _via(sent.type));
      }
    } catch (e) {
      _fail(e, flow);
    }
  }

  static String _via(Object type) {
    final t = type.runtimeType.toString();
    if (t.contains('App')) return 'in your Telegram app';
    if (t.contains('Email')) return 'by email';
    if (t.contains('Call')) return 'by a phone call';
    if (t.contains('Sms') || t.contains('Fragment')) return 'by SMS';
    return 'to you';
  }

  @override
  Future<void> submitCode(String code) async {
    final flow = _flow;
    final c = _login;
    final digits = code.replaceAll(RegExp(r'\D'), '');
    if (c == null || _phone == null || _codeHash == null || digits.isEmpty) return;
    _busy.value = true;
    _problem.value = null;
    try {
      final a = await c.signIn(phone: _phone!, codeHash: _codeHash!, code: digits);
      await _finish(c, a, flow);
    } on TgError catch (e) {
      if (flow != _flow) return;
      if (e.matches('SESSION_PASSWORD_NEEDED')) {
        await _askPassword(c, flow);
        return;
      }
      _fail(e, flow);
    } catch (e) {
      _fail(e, flow);
    }
  }

  Future<void> _askPassword(MtpClient c, int flow) async {
    _login = c;
    String hint = '';
    try {
      final p = await c.invoke(AccountGetPasswordRequest());
      if (p is AccountPasswordObj) hint = p.hint ?? '';
    } catch (_) {}
    if (flow != _flow) return;
    _busy.value = false;
    _auth.value = TgAuth(TgStep.password, hint: hint);
  }

  @override
  Future<void> submitPassword(String password) async {
    final flow = _flow;
    final c = _login;
    if (c == null || password.isEmpty) return;
    _busy.value = true;
    _problem.value = null;
    try {
      final a = await c.checkPassword(password);
      await _finish(c, a, flow);
    } catch (e) {
      _fail(e, flow);
    }
  }

  Future<void> _finish(MtpClient c, AuthAuthorization a, int flow) async {
    if (flow != _flow) return;
    if (a is AuthAuthorizationSignUpRequired) {
      _busy.value = false;
      _problem.value = 'This phone number has no Telegram account yet. Make one in the Telegram app first.';
      _auth.value = const TgAuth(TgStep.signedOut);
      await _closeLogin();
      return;
    }
    final user = a is AuthAuthorizationObj ? a.user : null;
    final u = user is UserObj ? user : null;
    final name = [u?.firstName, u?.lastName].where((s) => s != null && s.trim().isNotEmpty).join(' ').trim();
    _saved = TgSaved(session: c.exportSession(), apiId: _key!.$1, name: name.isEmpty ? 'Telegram' : name, username: u?.username);
    await TelegramStore.saveSession(_saved);
    _login = null;
    unawaited(c.close().catchError((Object _) {}));
    _forgetLearned();
    _busy.value = false;
    _problem.value = null;
    _auth.value = TgAuth(TgStep.signedIn, name: _saved!.name, username: _saved!.username);
  }

  @override
  Future<void> cancelSignIn() async {
    _flow++;
    _busy.value = false;
    _problem.value = null;
    _codeHash = null;
    await _closeLogin();
    _auth.value = TgAuth(_key == null ? TgStep.noKey : (_saved != null ? TgStep.signedIn : TgStep.signedOut), name: _saved?.name, username: _saved?.username);
  }

  @override
  Future<void> signOut() async {
    await start();
    _flow++;
    final saved = _saved;
    if (saved != null && _key != null) {
      try {
        final c = _main ?? _newClient(session: saved.session, worker: true);
        await c.invoke(AuthLogOutRequest()).timeout(const Duration(seconds: 8));
        if (_main == null) unawaited(c.close().catchError((Object _) {}));
      } catch (_) {}
    }
    await _closeAll();
    _saved = null;
    await TelegramStore.forgetAccount();
    _places.value = const [];
    _forgetLearned();
    _busy.value = false;
    _problem.value = null;
    _auth.value = TgAuth(_key == null ? TgStep.noKey : TgStep.signedOut);
  }

  @override
  Future<void> setProxy(TgProxy? proxy) async {
    await start();
    _flow++;
    await _closeAll();
    _proxy.value = proxy;
    await TelegramStore.saveProxy(proxy);
    _problem.value = null;
    if (_auth.value.signingIn || _auth.value.step == TgStep.starting) _auth.value = TgAuth(_key == null ? TgStep.noKey : (_saved != null ? TgStep.signedIn : TgStep.signedOut));
  }

  @override
  Future<void> setAppKey((int, String)? key) async {
    await start();
    final next = key ?? (hasBuiltInTelegramKey ? (builtInTelegramApiId, builtInTelegramApiHash) : null);
    final changed = next?.$1 != _key?.$1 || next?.$2 != _key?.$2;
    await TelegramStore.saveAppKey(key);
    _ownKey.value = key != null;
    if (!changed) return;
    if (_saved != null) await signOut();
    _flow++;
    await _closeAll();
    _key = next;
    _problem.value = null;
    _auth.value = TgAuth(_key == null ? TgStep.noKey : TgStep.signedOut);
  }


  final _chatList = <TgChat>[];
  bool _chatsDone = false;
  ({int date, int id, InputPeer peer})? _chatOffset;

  @override
  bool get moreChats => !_chatsDone;

  @override
  Future<List<TgChat>> chats({bool more = false}) async {
    if (!more) {
      _chatList.clear();
      _chatsDone = false;
      _chatOffset = null;
    }
    if (_chatsDone) return List.unmodifiable(_chatList);
    final off = _chatOffset;
    final r = await _call((c) => c.invoke(MessagesGetDialogsRequest(
          offsetDate: off?.date ?? 0,
          offsetId: off?.id ?? 0,
          offsetPeer: off?.peer ?? InputPeerEmpty(),
          limit: 100,
          hash: 0,
        )));
    final List<Dialog> dialogs;
    final List<Message> messages;
    if (r is MessagesDialogsObj) {
      _learn(r.chats, r.users);
      dialogs = r.dialogs;
      messages = r.messages;
      _chatsDone = true;
    } else if (r is MessagesDialogsSlice) {
      _learn(r.chats, r.users);
      dialogs = r.dialogs;
      messages = r.messages;
      _chatsDone = r.dialogs.length < 100;
    } else {
      _chatsDone = true;
      return List.unmodifiable(_chatList);
    }
    final seen = {for (final c in _chatList) c.key};
    for (final d in dialogs.whereType<DialogObj>()) {
      final key = _keyOf(d.peer);
      final chat = key == null ? null : _chats[key];
      if (chat == null || !seen.add(key!)) continue;
      _chatList.add(TgChat(
        key: chat.key,
        kind: chat.kind,
        title: chat.title,
        username: chat.username,
        unread: d.unreadCount,
        preview: chat.preview,
        hasPhoto: chat.hasPhoto,
      ));
    }
    final last = dialogs.whereType<DialogObj>().lastOrNull;
    if (last != null) {
      final key = _keyOf(last.peer);
      final top = messages.where((m) => _idOf(m) == last.topMessage && _keyOf(_peerOf(m)) == key).firstOrNull;
      final peer = key == null ? null : _peers[key];
      if (peer == null || top == null) {
        _chatsDone = true;
      } else {
        _chatOffset = (date: _dateOf(top), id: last.topMessage, peer: peer);
      }
    } else {
      _chatsDone = true;
    }
    return List.unmodifiable(_chatList);
  }

  final _chats = <String, TgChat>{};
  int? _me;

  void _learn(List<Chat> chats, List<User> users) {
    for (final c in chats) {
      if (c is Channel) {
        final key = 'c${c.id}';
        final hash = c.accessHash;
        if (hash != null && !c.min) _peers[key] = InputPeerChannel(channelId: c.id, accessHash: hash);
        final photo = c.photo;
        _put(TgChat(
          key: key,
          kind: c.broadcast ? TgChatKind.channel : TgChatKind.group,
          title: c.title,
          username: c.username ?? c.usernames?.whereType<UsernameObj>().firstOrNull?.username,
          preview: photo is ChatPhotoObj ? _stripped(photo.strippedThumb) : null,
          hasPhoto: photo is ChatPhotoObj,
        ));
        if (photo is ChatPhotoObj) _chatPhotos[key] = (photo.photoId, photo.dcId);
      } else if (c is ChatObj) {
        final key = 'g${c.id}';
        _peers[key] = InputPeerChat(chatId: c.id);
        final photo = c.photo;
        _put(TgChat(key: key, kind: TgChatKind.group, title: c.title, preview: photo is ChatPhotoObj ? _stripped(photo.strippedThumb) : null, hasPhoto: photo is ChatPhotoObj));
        if (photo is ChatPhotoObj) _chatPhotos[key] = (photo.photoId, photo.dcId);
      }
    }
    for (final u in users.whereType<UserObj>()) {
      if (u.self) {
        _me = u.id;
        _peers['me'] = InputPeerSelf();
        _put(const TgChat(key: 'me', kind: TgChatKind.saved, title: 'Saved Messages'));
        continue;
      }
      final key = 'u${u.id}';
      final hash = u.accessHash;
      if (hash != null && !u.min) _peers[key] = InputPeerUser(userId: u.id, accessHash: hash);
      final name = u.deleted ? 'Deleted account' : [u.firstName, u.lastName].where((s) => s != null && s.trim().isNotEmpty).join(' ').trim();
      final photo = u.photo;
      _put(TgChat(
        key: key,
        kind: u.bot ? TgChatKind.bot : TgChatKind.person,
        title: name.isEmpty ? (u.username ?? 'Telegram user') : name,
        username: u.username,
        preview: photo is UserProfilePhotoObj ? _stripped(photo.strippedThumb) : null,
        hasPhoto: photo is UserProfilePhotoObj,
      ));
      if (photo is UserProfilePhotoObj) _chatPhotos[key] = (photo.photoId, photo.dcId);
    }
  }

  void _put(TgChat c) {
    final had = _chats[c.key];
    _chats[c.key] = had != null && c.preview == null && had.preview != null
        ? TgChat(key: c.key, kind: c.kind, title: c.title, username: c.username ?? had.username, preview: had.preview, hasPhoto: had.hasPhoto)
        : c;
    _titles[c.key] = c.title;
  }

  static Uint8List? _stripped(Uint8List? b) => b == null || b.length < 3 ? null : inflateStrippedThumb(b);

  String? _keyOf(Peer? p) => switch (p) {
        PeerUser(:final userId) => userId == _me ? 'me' : 'u$userId',
        PeerChat(:final chatId) => 'g$chatId',
        PeerChannel(:final channelId) => 'c$channelId',
        _ => null,
      };

  static Peer? _peerOf(Message m) => switch (m) {
        MessageObj(:final peerId) => peerId,
        MessageService(:final peerId) => peerId,
        MessageEmpty(:final peerId) => peerId,
        _ => null,
      };

  static int _idOf(Message m) => switch (m) {
        MessageObj(:final id) => id,
        MessageService(:final id) => id,
        MessageEmpty(:final id) => id,
        _ => 0,
      };

  static int _dateOf(Message m) => switch (m) {
        MessageObj(:final date) => date,
        MessageService(:final date) => date,
        _ => 0,
      };

  (List<Message>, List<Chat>, List<User>, int?) _unpack(TlObject r) => switch (r) {
        MessagesMessagesObj(:final messages, :final chats, :final users) => (messages, chats, users, null),
        MessagesMessagesSlice(:final messages, :final chats, :final users, :final nextRate) => (messages, chats, users, nextRate),
        MessagesChannelMessages(:final messages, :final chats, :final users) => (messages, chats, users, null),
        _ => (const <Message>[], const <Chat>[], const <User>[], null),
      };


  TgVideo? _videoOf(Message m) {
    if (m is! MessageObj) return null;
    final media = m.media;
    if (media is! MessageMediaDocument || media.round || media.voice) return null;
    final doc = media.document;
    if (doc is! DocumentObj) return null;
    var name = '';
    var round = false, animated = false, sticker = false, video = false;
    Duration? duration;
    var w = 0, h = 0;
    for (final a in doc.attributes) {
      switch (a) {
        case DocumentAttributeFilename(:final fileName):
          name = fileName;
        case DocumentAttributeVideo():
          video = true;
          round = a.roundMessage;
          duration = Duration(milliseconds: (a.duration * 1000).round());
          w = a.w;
          h = a.h;
        case DocumentAttributeAnimated():
          animated = true;
        case DocumentAttributeSticker():
          sticker = true;
        default:
          break;
      }
    }
    if (sticker) return null;
    if (!tgIsVideoFile(mime: doc.mimeType, fileName: name, round: round, animated: animated) && !(video && media.video && !animated && !round)) return null;
    final key = _keyOf(m.peerId);
    if (key == null) return null;
    Uint8List? preview;
    var thumb = false;
    for (final t in doc.thumbs ?? const <PhotoSize>[]) {
      if (t is PhotoStrippedSize) preview ??= _stripped(t.bytes);
      if (t is PhotoSizeObj || t is PhotoSizeProgressive) thumb = true;
    }
    final v = TgVideo(
      chatKey: key,
      chatTitle: _titles[key] ?? '',
      messageId: m.id,
      size: doc.size,
      date: DateTime.fromMillisecondsSinceEpoch(m.date * 1000),
      fileName: name,
      caption: m.message,
      mime: doc.mimeType,
      duration: duration,
      width: w,
      height: h,
      preview: preview,
      hasThumb: thumb,
    );
    _docs[v.id] = doc;
    return v;
  }

  List<TgVideo> _videosIn(TlObject r) {
    final (messages, chats, users, _) = _unpack(r);
    _learn(chats, users);
    return [for (final m in messages) ?_videoOf(m)];
  }

  @override
  TgVideoList videos(TgChat chat, {String query = ''}) {
    Future<List<TgVideo>> Function() source(MessagesFilter Function() filter) {
      var offset = 0;
      var end = false;
      return () async {
        for (var pages = 0; pages < 4 && !end; pages++) {
          final peer = _peers[chat.key];
          if (peer == null) throw const TgTrouble("This chat can't be opened from here. Open it from your chat list.");
          final r = await _call((c) => c.invoke(MessagesSearchRequest(
                peer: peer,
                q: query,
                filter: filter(),
                minDate: 0,
                maxDate: 0,
                offsetId: offset,
                addOffset: 0,
                limit: 40,
                maxId: 0,
                minId: 0,
                hash: 0,
              )));
          final (messages, _, _, _) = _unpack(r);
          final ids = [for (final m in messages) _idOf(m)].where((i) => i > 0);
          if (ids.isEmpty) {
            end = true;
            break;
          }
          offset = ids.reduce(min);
          if (messages.length < 40) end = true;
          final found = _videosIn(r);
          if (found.isNotEmpty) return found;
        }
        return const <TgVideo>[];
      };
    }

    return _List(TgMerge<TgVideo>(
      [source(InputMessagesFilterVideo.new), source(InputMessagesFilterDocument.new)],
      newer: (a, b) => a.messageId > b.messageId,
      same: (a, b) => a.id == b.id,
    ));
  }

  @override
  TgVideoList searchAll(String query) {
    Future<List<TgVideo>> Function() source(MessagesFilter Function() filter) {
      var rate = 0, id = 0;
      InputPeer peer = InputPeerEmpty();
      var end = false;
      return () async {
        for (var pages = 0; pages < 4 && !end; pages++) {
          final r = await _call((c) => c.invoke(MessagesSearchGlobalRequest(
                q: query,
                filter: filter(),
                minDate: 0,
                maxDate: 0,
                offsetRate: rate,
                offsetPeer: peer,
                offsetId: id,
                limit: 40,
              )));
          final (messages, _, _, next) = _unpack(r);
          final found = _videosIn(r);
          final last = messages.lastOrNull;
          if (last == null || messages.length < 40) {
            end = true;
          } else {
            rate = next ?? _dateOf(last);
            id = _idOf(last);
            final p = _peers[_keyOf(_peerOf(last)) ?? ''];
            if (p == null) {
              end = true;
            } else {
              peer = p;
            }
          }
          if (found.isNotEmpty) return found;
        }
        return const <TgVideo>[];
      };
    }

    return _List(TgMerge<TgVideo>(
      [source(InputMessagesFilterVideo.new), source(InputMessagesFilterDocument.new)],
      newer: (a, b) => a.date.isAfter(b.date) || (a.date == b.date && a.messageId > b.messageId),
      same: (a, b) => a.id == b.id,
    ));
  }

  Future<Message?> _message(String key, int id) async {
    var peer = _peers[key];
    if (peer == null) {
      await _findChat(key);
      peer = _peers[key];
    }
    if (peer == null) throw const TgTrouble("You can't open this chat: join it in Telegram first.");
    final p = peer;
    final r = await _call((c) => c.invoke(p is InputPeerChannel
        ? ChannelsGetMessagesRequest(channel: InputChannelObj(channelId: p.channelId, accessHash: p.accessHash), id: [InputMessageID(id: id)])
        : MessagesGetMessagesRequest(id: [InputMessageID(id: id)])));
    final (messages, chats, users, _) = _unpack(r);
    _learn(chats, users);
    return messages.where((m) => _idOf(m) == id && m is MessageObj).firstOrNull;
  }

  Future<void> _findChat(String key) async {
    if (_peers.containsKey(key)) return;
    if (_chatList.isEmpty) await chats();
    for (var i = 0; i < 6 && !_peers.containsKey(key) && moreChats; i++) {
      await chats(more: true);
    }
  }

  @override
  Future<TgVideo> resolve(TgLink link) async {
    String? key;
    if (link.channelId != null) {
      key = 'c${link.channelId}';
    } else {
      final r = await _call((c) => c.invoke(ContactsResolveUsernameRequest(username: link.username!)));
      if (r is! ContactsResolvedPeerObj) throw const TgTrouble('No chat or channel has that name.');
      _learn(r.chats, r.users);
      key = _keyOf(r.peer);
    }
    if (key == null) throw const TgTrouble('No chat or channel has that name.');
    final m = await _message(key, link.messageId);
    final v = m == null ? null : _videoOf(m);
    if (v == null) throw const TgTrouble("That post has no video Vesper Movies can play.");
    return v;
  }

  @override
  Future<TgVideo> reopen(TgPlace place) async {
    final key = place.video.chatKey;
    final p = place.peer;
    if (!_peers.containsKey(key) && p != null) {
      final id = (p['id'] as num?)?.toInt() ?? 0, hash = (p['h'] as num?)?.toInt() ?? 0;
      if (key.startsWith('c')) _peers[key] = InputPeerChannel(channelId: id, accessHash: hash);
      if (key.startsWith('u')) _peers[key] = InputPeerUser(userId: id, accessHash: hash);
      if (key.startsWith('g')) _peers[key] = InputPeerChat(chatId: id);
      if (key == 'me') _peers[key] = InputPeerSelf();
      if (place.video.chatTitle.isNotEmpty) _titles[key] = place.video.chatTitle;
    }
    final m = await _message(key, place.video.messageId);
    final v = m == null ? null : _videoOf(m);
    if (v == null) throw const TgTrouble("That video isn't in its chat any more.");
    return v;
  }


  final _senders = <int, List<_Sender>>{};
  int _turn = 0;
  static const _perDc = 3;

  Future<MtpClient> _sender(int dc, {bool fresh = false}) {
    final list = _senders.putIfAbsent(dc, () => []);
    if (list.length < _perDc || fresh) {
      final s = _Sender(_openSender(dc, fresh: fresh));
      list.add(s);
      s.ready.then<void>((c) {
        s.client = c;
      }, onError: (Object _) {
        list.remove(s);
      });
      return s.ready;
    }
    return list[_turn++ % list.length].ready;
  }

  void _drop(int dc, MtpClient c) {
    _senders[dc]?.removeWhere((s) => identical(s.client, c));
    unawaited(c.close().catchError((Object _) {}));
  }

  Future<MtpClient> _openSender(int dc, {bool fresh = false}) async {
    final main = await _client();
    final home = main.dcId;
    final s = _newClient(dc: dc, worker: true);
    final known = dc == home ? main.authKeyBytes : (fresh ? null : main.persistedKeyFor(dc));
    if (known != null) s.seedAuthKey(known);
    try {
      await s.connect();
      if (known == null) {
        final e = await _call((c) => c.invoke(AuthExportAuthorizationRequest(dcId: dc)));
        if (e is! AuthExportedAuthorizationObj) throw StateError('Telegram did not hand over the sign-in');
        await s.invoke(AuthImportAuthorizationRequest(id: e.id, bytes: e.bytes));
        final k = s.authKeyBytes;
        if (k != null) {
          main.recordDcKey(dc, k);
          await _saveSession(main);
        }
      }
      return s;
    } catch (_) {
      unawaited(s.close().catchError((Object _) {}));
      rethrow;
    }
  }

  Future<Uint8List> _part(String videoId, int offset, int limit, {String thumb = ''}) async {
    Object? last;
    var refreshed = false;
    var fresh = false;
    for (var attempt = 0; attempt < 6; attempt++) {
      _touch();
      final doc = _docs[videoId] ?? await _refetch(videoId);
      final dc = doc.dcId;
      MtpClient? s;
      try {
        s = await _sender(dc, fresh: fresh);
        fresh = false;
        final r = await s
            .invoke(UploadGetFileRequest(
              precise: thumb.isEmpty,
              location: InputDocumentFileLocation(id: doc.id, accessHash: doc.accessHash, fileReference: doc.fileReference, thumbSize: thumb),
              offset: offset,
              limit: limit,
            ))
            .timeout(const Duration(seconds: 45));
        if (r is UploadFileObj) return r.bytes;
        throw StateError('Telegram sent ${r.runtimeType}');
      } on TgError catch (e) {
        last = e;
        if (e.message.startsWith('FILE_REFERENCE_') && !refreshed) {
          refreshed = true;
          await _refetch(videoId);
          continue;
        }
        if (e.isFlood) {
          await Future<void>.delayed(e.waitDuration == null || e.waitDuration! > const Duration(seconds: 30) ? const Duration(seconds: 30) : e.waitDuration!);
          continue;
        }
        if (e.code == 401 || e.matches('AUTH_KEY')) {
          if (s != null) _drop(dc, s);
          fresh = true;
          continue;
        }
        rethrow;
      } on TgTrouble {
        rethrow;
      } catch (e) {
        last = e;
        if (s != null) _drop(dc, s);
        await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
      }
    }
    throw last ?? StateError('Telegram did not send this part');
  }

  Future<DocumentObj> _refetch(String videoId) async {
    final slash = videoId.lastIndexOf('/');
    final key = videoId.substring(0, slash);
    final id = int.parse(videoId.substring(slash + 1));
    final m = await _message(key, id);
    if (m == null || _videoOf(m) == null) throw const TgTrouble("That video isn't in its chat any more.");
    return _docs[videoId]!;
  }

  @override
  Future<String> streamUrl(TgVideo video) async {
    final doc = _docs[video.id] ?? await _refetch(video.id);
    final base = tgNameWithoutEnding(video.fileName).isNotEmpty ? tgNameWithoutEnding(video.fileName) : 'video-${video.messageId}';
    final id = video.id;
    return TelegramRelay.instance.serve(
      id: id,
      size: doc.size,
      mime: doc.mimeType,
      name: '$base.${video.ending}',
      fetch: (offset, limit) => _part(id, offset, limit),
    );
  }

  @override
  void release(TgVideo video) => TelegramRelay.instance.forget(video.id);


  final _thumbs = <String, Future<Uint8List?>>{};
  final _photos = <String, Future<Uint8List?>>{};
  int _picturesComing = 0;
  final _pictureQueue = <Completer<void>>[];

  Future<T> _picture<T>(Future<T> Function() work) async {
    if (_picturesComing >= 4) {
      final turn = Completer<void>();
      _pictureQueue.add(turn);
      await turn.future;
    }
    _picturesComing++;
    try {
      return await work();
    } finally {
      _picturesComing--;
      if (_pictureQueue.isNotEmpty) _pictureQueue.removeAt(0).complete();
    }
  }

  static void _trim<V>(Map<String, V> m, int most) {
    while (m.length > most) {
      m.remove(m.keys.first);
    }
  }

  @override
  Future<Uint8List?> thumbnail(TgVideo video) {
    _trim(_thumbs, 400);
    return _thumbs[video.id] ??= _picture(() async {
      try {
        final doc = _docs[video.id];
        if (doc == null) return null;
        final type = tgThumbType([
          for (final t in doc.thumbs ?? const <PhotoSize>[])
            switch (t) {
              PhotoSizeObj(:final type, :final w) => (type, w),
              PhotoSizeProgressive(:final type, :final w) => (type, w),
              _ => ('', 0),
            },
        ]);
        if (type == null) return null;
        final bytes = await _part(video.id, 0, 512 * 1024, thumb: type);
        return bytes.isEmpty ? null : bytes;
      } catch (_) {
        return null;
      }
    }).then((b) {
      if (b == null) _thumbs.remove(video.id);
      return b;
    });
  }

  @override
  Future<Uint8List?> photo(TgChat chat) {
    _trim(_photos, 300);
    return _photos[chat.key] ??= _picture(() async {
      try {
        final where = _chatPhotos[chat.key];
        final peer = _peers[chat.key];
        if (where == null || peer == null) return null;
        final (photoId, dc) = where;
        for (var attempt = 0; attempt < 2; attempt++) {
          final s = await _sender(dc);
          try {
            final r = await s
                .invoke(UploadGetFileRequest(location: InputPeerPhotoFileLocation(peer: peer, photoId: photoId), offset: 0, limit: 512 * 1024))
                .timeout(const Duration(seconds: 30));
            return r is UploadFileObj && r.bytes.isNotEmpty ? r.bytes : null;
          } on TgError {
            return null;
          } catch (_) {
            _drop(dc, s);
          }
        }
        return null;
      } catch (_) {
        return null;
      }
    });
  }


  DateTime _savedAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void remember(TgVideo video, Duration position, Duration duration, {bool done = false}) {
    if (duration <= Duration.zero && position <= Duration.zero) return;
    final peer = _peers[video.chatKey];
    final place = TgPlace(
      video: video,
      position: position,
      duration: duration,
      at: DateTime.now(),
      peer: switch (peer) {
        InputPeerChannel(:final channelId, :final accessHash) => {'id': channelId, 'h': accessHash},
        InputPeerUser(:final userId, :final accessHash) => {'id': userId, 'h': accessHash},
        InputPeerChat(:final chatId) => {'id': chatId},
        _ => null,
      },
    );
    _places.value = [place, for (final p in _places.value) if (p.video.id != video.id) p].take(40).toList();
    if (done || DateTime.now().difference(_savedAt) > const Duration(seconds: 15)) {
      _savedAt = DateTime.now();
      unawaited(TelegramStore.savePlaces(_places.value));
    }
  }

  @override
  Future<void> forgetPlace(TgVideo video) async {
    _places.value = [for (final p in _places.value) if (p.video.id != video.id) p];
    await TelegramStore.savePlaces(_places.value);
  }
}

class _List implements TgVideoList {
  _List(this._merge);
  final TgMerge<TgVideo> _merge;

  @override
  Future<List<TgVideo>> more() => _merge.more();

  @override
  bool get done => _merge.done;
}

class _Sender {
  _Sender(this.ready);
  final Future<MtpClient> ready;
  MtpClient? client;
}

@visibleForTesting
String? tgThumbType(List<(String, int)> sizes) {
  (String, int)? pick;
  for (final s in sizes) {
    if (s.$1.isEmpty) continue;
    final p = pick;
    if (p == null) {
      pick = s;
    } else if (s.$2 <= 480 && (p.$2 > 480 || s.$2 > p.$2)) {
      pick = s;
    } else if (s.$2 > 480 && p.$2 > 480 && s.$2 < p.$2) {
      pick = s;
    }
  }
  return pick?.$1;
}
