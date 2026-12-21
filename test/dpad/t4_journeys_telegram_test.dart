
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show FocusManager, FocusNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/core/platform/platform_detector.dart';
import 'package:vyse_tv/data/telegram/telegram.dart';
import 'package:vyse_tv/screens/player/player_page.dart';
import 'package:vyse_tv/screens/telegram/telegram_chat_page.dart';
import 'package:vyse_tv/screens/telegram/telegram_page.dart';

import 'harness.dart';

class _FakeTelegram implements TelegramBackend {
  _FakeTelegram(TgStep step) : _auth = ValueNotifier(TgAuth(step, name: step == TgStep.signedIn ? 'Sam Rivera' : null, username: step == TgStep.signedIn ? 'samr' : null));

  final ValueNotifier<TgAuth> _auth;
  final _problem = ValueNotifier<String?>(null);
  final _busy = ValueNotifier(false);
  final _proxy = ValueNotifier<TgProxy?>(null);
  final _own = ValueNotifier(false);
  final _places = ValueNotifier<List<TgPlace>>(const []);
  final played = <String>[];

  @override
  ValueListenable<TgAuth> get auth => _auth;
  @override
  ValueListenable<String?> get problem => _problem;
  @override
  ValueListenable<bool> get busy => _busy;
  @override
  ValueListenable<TgProxy?> get proxy => _proxy;
  @override
  ValueListenable<bool> get ownKey => _own;
  @override
  ValueListenable<List<TgPlace>> get places => _places;

  static final chatList = [
    const TgChat(key: 'c1', kind: TgChatKind.channel, title: 'Cinema Club 4K', username: 'cinemaclub', unread: 12),
    const TgChat(key: 'c2', kind: TgChatKind.channel, title: 'Anime Archive', username: 'animearchive'),
    const TgChat(key: 'c3', kind: TgChatKind.group, title: 'Movie Night Friends', unread: 3),
    const TgChat(key: 'me', kind: TgChatKind.saved, title: 'Saved Messages'),
    const TgChat(key: 'u4', kind: TgChatKind.person, title: 'Alex Morgan'),
    const TgChat(key: 'c5', kind: TgChatKind.channel, title: 'Documentaries', username: 'docs'),
    const TgChat(key: 'u6', kind: TgChatKind.bot, title: 'File Bot', username: 'filebot'),
  ];

  static List<TgVideo> videosOf(TgChat c) => [
        for (var i = 0; i < 9; i++)
          TgVideo(
            chatKey: c.key,
            chatTitle: c.title,
            messageId: 900 - i,
            size: (700 + i * 230) * 1024 * 1024,
            date: DateTime(2026, 12, 9 - i),
            fileName: ['The.Long.Night.2024.1080p.WEB-DL.mkv', 'Dune.Part.Two.2024.2160p.mkv', 'Spirited Away (2001).mp4'][i % 3],
            caption: i.isEven ? '' : 'Episode ${i + 1}: The Return\n#series',
            mime: 'video/x-matroska',
            duration: Duration(minutes: 40 + i * 9),
            width: i % 3 == 1 ? 3840 : 1920,
            height: i % 3 == 1 ? 2160 : 1080,
          ),
      ];

  @override
  Future<void> start() async {}
  @override
  Future<void> signInWithQr() async => _auth.value = const TgAuth(TgStep.qr, qr: 'tg://login?token=AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA');
  @override
  void signInWithPhone() => _auth.value = const TgAuth(TgStep.phone);
  @override
  Future<void> sendCode(String phone) async => _auth.value = TgAuth(TgStep.code, phone: phone, codeVia: 'in your Telegram app');
  @override
  Future<void> submitCode(String code) async => _auth.value = const TgAuth(TgStep.signedIn, name: 'Sam Rivera');
  @override
  Future<void> submitPassword(String password) async => _auth.value = const TgAuth(TgStep.signedIn, name: 'Sam Rivera');
  @override
  Future<void> cancelSignIn() async => _auth.value = const TgAuth(TgStep.signedOut);
  @override
  Future<void> signOut() async => _auth.value = const TgAuth(TgStep.signedOut);
  @override
  Future<void> setProxy(TgProxy? proxy) async => _proxy.value = proxy;
  @override
  Future<void> setAppKey((int, String)? key) async => _own.value = key != null;
  @override
  Future<List<TgChat>> chats({bool more = false}) async => chatList;
  @override
  bool get moreChats => false;
  @override
  TgVideoList videos(TgChat chat, {String query = ''}) => _OnePage(videosOf(chat));
  @override
  TgVideoList searchAll(String query) => _OnePage(videosOf(chatList.first));
  @override
  Future<TgVideo> resolve(TgLink link) async => videosOf(chatList.first).first;
  @override
  Future<TgVideo> reopen(TgPlace place) async => place.video;
  @override
  Future<Uint8List?> thumbnail(TgVideo video) async => null;
  @override
  Future<Uint8List?> photo(TgChat chat) async => null;
  @override
  Future<String> streamUrl(TgVideo video) async {
    played.add(video.id);
    return 'http://127.0.0.1:9/tg/${video.messageId}.mkv';
  }

  @override
  void release(TgVideo video) {}
  @override
  void remember(TgVideo video, Duration position, Duration duration, {bool done = false}) {}
  @override
  Future<void> forgetPlace(TgVideo video) async => _places.value = [for (final p in _places.value) if (p.video.id != video.id) p];

  void watched(TgVideo v, double part) =>
      _places.value = [TgPlace(video: v, position: v.duration! * part, duration: v.duration!, at: DateTime(2026, 12, 10))];
}

class _OnePage implements TgVideoList {
  _OnePage(this._all);
  final List<TgVideo> _all;
  bool _given = false;

  @override
  bool get done => _given;

  @override
  Future<List<TgVideo>> more() async {
    if (_given) return const [];
    _given = true;
    return _all;
  }
}

Future<List<String>> _walk(WidgetTester t, List<Future<void> Function(WidgetTester)> steps) async {
  final seen = <String>[Bed.focused()];
  for (final s in steps) {
    await s(t);
    seen.add(Bed.focused());
    expect(Bed.focusInView(), isTrue, reason: 'the ring stays on screen: ${seen.last}');
  }
  return seen;
}

Future<void> _downTo(WidgetTester t, String text, {int most = 12}) async {
  final path = [Bed.focused()];
  for (var i = 0; i < most && !Bed.focused().contains(text); i++) {
    await Bed.down(t);
    path.add(Bed.focused());
  }
  expect(Bed.focused(), contains(text), reason: 'Down reaches "$text": ${path.join(' -> ')}');
}

void main() {
  setUpAll(() async {
    await Bed.boot(as: TargetPlatform.android);
    await TvDetectionService.getInstance(forceTv: true);
  });
  tearDown(() => Telegram.debugBackend = null);
  final tv = OnScreens([Screens.tv]);
  final phone = OnScreens([Screens.phone]);

  testWidgets('signed out on a TV: it opens on a QR code, and every button is a stop', (t) async {
    final tg = Telegram.debugBackend = _FakeTelegram(TgStep.signedOut);
    await Bed.pumpShell(t);
    final problems = await Bed.overflows(() async {
      await Bed.push(t, const TelegramPage());
      await Bed.dpadMode(t);
    });
    expect(problems, isEmpty);
    expect(tg.auth.value.step, TgStep.qr, reason: 'a TV starts on the QR code: nothing to type');
    expect(find.text('Scan with your phone'), findsOneWidget);
    await _downTo(t, 'Use phone number');
    final seen = await _walk(t, [Bed.right, Bed.down, Bed.up]);
    expect(seen[1], contains('Cancel'), reason: 'Right goes along the buttons: $seen');
    expect(seen[2], contains('Add proxy'), reason: 'Down reaches the proxy: $seen');
    await Bed.picture(t, 'telegram/qr');
    if (!Bed.focused().contains('Use phone number')) await Bed.left(t);
    expect(Bed.focused(), contains('Use phone number'));
    await Bed.ok(t);
    expect(tg.auth.value.step, TgStep.phone);
    expect(find.text('Your phone number'), findsOneWidget);
    await Bed.picture(t, 'telegram/phone_step');
    await Bed.back(t);
  }, variant: tv);

  testWidgets('signed in on a TV: Continue watching, the chips, the chats; a chat opens on its videos and one plays', (t) async {
    final tg = _FakeTelegram(TgStep.signedIn);
    Telegram.debugBackend = tg;
    tg.watched(_FakeTelegram.videosOf(_FakeTelegram.chatList[1])[1], .4);
    await Bed.pumpShell(t);
    final problems = await Bed.overflows(() async {
      await Bed.push(t, const TelegramPage());
      await Bed.dpadMode(t);
    });
    expect(problems, isEmpty);
    expect(find.text('Continue watching'), findsOneWidget);
    await Bed.picture(t, 'telegram/chats');
    await _downTo(t, 'FilterChipPill');
    for (var i = 0; i < 4 && !Bed.focused().contains("'All'"); i++) {
      await Bed.left(t);
    }
    expect(Bed.focused(), contains("'All'"));
    final along = await _walk(t, [Bed.right, Bed.right]);
    expect(along.last, contains('Groups'), reason: 'Right goes along the chips: $along');
    await Bed.ok(t);
    await _downTo(t, "TgChatTile in PageScrollbar 'MF'", most: 3);
    expect(find.text('Cinema Club 4K'), findsNothing, reason: 'Groups shows only groups');
    await Bed.picture(t, 'telegram/groups');
    await Bed.up(t);
    for (var i = 0; i < 4 && !Bed.focused().contains("'All'"); i++) {
      await Bed.left(t);
    }
    await Bed.ok(t);
    await _downTo(t, "TgChatTile in PageScrollbar 'C4'");
    await Bed.picture(t, 'telegram/chats_lower');
    await Bed.ok(t);
    expect(find.byType(TelegramChatPage), findsOneWidget);
    await Bed.dpadMode(t);
    await _downTo(t, 'TgVideoCard');
    final cards = <FocusNode?>{FocusManager.instance.primaryFocus};
    for (final arrow in [Bed.right, Bed.down, Bed.left]) {
      await arrow(t);
      expect(Bed.focusInView(), isTrue);
      expect(Bed.focused(), contains('TgVideoCard'));
      cards.add(FocusManager.instance.primaryFocus);
    }
    expect(cards.length, 4, reason: 'Right, Down, Left go round four cards of the grid');
    await Bed.picture(t, 'telegram/chat_videos');
    await Bed.ok(t);
    expect(tg.played, isNotEmpty, reason: 'OK plays the video');
    expect(find.byType(PlayerPage), findsOneWidget);
    await Bed.closePlayer(t);
    await Bed.back(t);
    expect(find.byType(TelegramChatPage), findsNothing);
    await Bed.back(t);
  }, variant: tv);

  testWidgets('no app key: the card says what to do and its buttons are stops', (t) async {
    Telegram.debugBackend = _FakeTelegram(TgStep.noKey);
    await Bed.pumpShell(t);
    await Bed.push(t, const TelegramPage());
    await Bed.dpadMode(t);
    await _downTo(t, 'Enter your app key');
    await Bed.right(t);
    expect(Bed.focused(), contains('my.telegram.org'));
    await Bed.picture(t, 'telegram/no_key');
    await Bed.back(t);
  }, variant: tv);

  testWidgets('on a phone: it opens on the phone number, nothing overflows', (t) async {
    TvDetectionService.setForceTVSync(false);
    addTearDown(() => TvDetectionService.setForceTVSync(true));
    final tg = Telegram.debugBackend = _FakeTelegram(TgStep.signedOut);
    await Bed.pumpShell(t);
    final problems = await Bed.overflows(() async {
      await Bed.push(t, const TelegramPage());
    });
    expect(problems, isEmpty);
    expect(tg.auth.value.step, TgStep.signedOut, reason: 'a phone can not scan its own screen: no QR code by itself');
    expect(find.text('Use phone number'), findsOneWidget);
    await Bed.picture(t, 'telegram/signed_out');
    Telegram.debugBackend = _FakeTelegram(TgStep.signedIn)..watched(_FakeTelegram.videosOf(_FakeTelegram.chatList.first).first, .7);
    await Bed.back(t);
    final more = await Bed.overflows(() async {
      await Bed.push(t, const TelegramPage());
      await Bed.picture(t, 'telegram/chats');
      await Bed.push(t, TelegramChatPage(chat: _FakeTelegram.chatList.first));
      await Bed.picture(t, 'telegram/chat_videos');
    });
    expect(more, isEmpty);
    await Bed.back(t);
    await Bed.back(t);
  }, variant: phone);
}
