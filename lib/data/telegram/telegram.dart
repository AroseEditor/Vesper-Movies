
import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart';

import 'telegram_models.dart';
import 'telegram_service.dart';
import 'telegram_store.dart';

export 'telegram_models.dart';
export 'telegram_store.dart' show TgPlace;

enum TgStep {
  noKey,

  signedOut,

  starting,

  qr,

  phone,

  code,

  password,

  signedIn,
}

class TgAuth {
  const TgAuth(this.step, {this.qr, this.phone, this.codeVia, this.hint, this.name, this.username});
  final TgStep step;

  final String? qr;
  final String? phone;

  final String? codeVia;

  final String? hint;
  final String? name;
  final String? username;

  bool get signedIn => step == TgStep.signedIn;

  bool get signingIn => step == TgStep.qr || step == TgStep.phone || step == TgStep.code || step == TgStep.password;
}

class TgTrouble implements Exception {
  const TgTrouble(this.message);
  final String message;

  @override
  String toString() => message;
}

abstract class TgVideoList {
  Future<List<TgVideo>> more();
  bool get done;
}

abstract class TelegramBackend {
  ValueListenable<TgAuth> get auth;

  ValueListenable<String?> get problem;

  ValueListenable<bool> get busy;

  ValueListenable<TgProxy?> get proxy;

  ValueListenable<bool> get ownKey;

  ValueListenable<List<TgPlace>> get places;

  Future<void> start();

  Future<void> signInWithQr();

  void signInWithPhone();
  Future<void> sendCode(String phone);
  Future<void> submitCode(String code);
  Future<void> submitPassword(String password);

  Future<void> cancelSignIn();
  Future<void> signOut();

  Future<void> setProxy(TgProxy? proxy);

  Future<void> setAppKey((int, String)? key);

  Future<List<TgChat>> chats({bool more = false});
  bool get moreChats;

  TgVideoList videos(TgChat chat, {String query = ''});

  TgVideoList searchAll(String query);

  Future<TgVideo> resolve(TgLink link);

  Future<TgVideo> reopen(TgPlace place);

  Future<Uint8List?> thumbnail(TgVideo video);
  Future<Uint8List?> photo(TgChat chat);

  Future<String> streamUrl(TgVideo video);

  void release(TgVideo video);

  void remember(TgVideo video, Duration position, Duration duration, {bool done = false});

  Future<void> forgetPlace(TgVideo video);
}

abstract final class Telegram {
  static TelegramBackend? _debug;

  static TelegramBackend get i => _debug ?? TelegramService.instance;

  @visibleForTesting
  static set debugBackend(TelegramBackend? b) => _debug = b;

  static String say(Object e) => tgSay(e);
}

String tgSay(Object e) {
  if (e is TgTrouble) return e.message;
  if (e is TimeoutException || e is SocketException) {
    return "Telegram can't be reached. Check the connection; if Telegram is blocked where you are, add a proxy.";
  }
  final text = e.toString();
  String? code;
  final m = RegExp(r'\[([A-Z0-9_]+)\]').firstMatch(text) ?? RegExp(r'\b([A-Z][A-Z0-9]+(?:_[A-Z0-9]+)+)\b').firstMatch(text);
  code = m?.group(1);
  if (code != null) {
    final wait = RegExp(r'_(\d+)$').firstMatch(code);
    if (code.startsWith('FLOOD_WAIT') || code.startsWith('FLOOD_PREMIUM_WAIT')) {
      final s = int.tryParse(wait?.group(1) ?? '') ?? 0;
      return s > 90 ? 'Telegram asks to wait ${(s / 60).ceil()} minutes before trying again.' : 'Telegram asks to wait ${s > 0 ? '$s seconds' : 'a moment'} before trying again.';
    }
    switch (code) {
      case 'PHONE_NUMBER_INVALID':
        return "That phone number isn't right. Put it with the country code, as +44 7700 900123.";
      case 'PHONE_NUMBER_BANNED':
        return 'Telegram has blocked this phone number.';
      case 'PHONE_NUMBER_FLOOD':
        return 'Telegram asked for too many codes for this number. Try again later.';
      case 'PHONE_CODE_INVALID':
      case 'PHONE_CODE_EMPTY':
        return "That code isn't right. Check it and try again.";
      case 'PHONE_CODE_EXPIRED':
        return 'That code expired. Go back and ask for a new one.';
      case 'PASSWORD_HASH_INVALID':
        return "That password isn't right.";
      case 'AUTH_TOKEN_EXPIRED':
      case 'AUTH_TOKEN_INVALID':
        return 'The QR code expired before it was scanned. A new one is up.';
      case 'API_ID_INVALID':
      case 'API_ID_PUBLISHED_FLOOD':
        return 'Telegram refused this app key. Check the api_id and api_hash.';
      case 'AUTH_KEY_UNREGISTERED':
      case 'SESSION_REVOKED':
      case 'SESSION_EXPIRED':
      case 'USER_DEACTIVATED':
      case 'USER_DEACTIVATED_BAN':
        return 'Your Telegram sign-in ended (signed out from another device?). Sign in again.';
      case 'CHANNEL_PRIVATE':
      case 'CHANNEL_INVALID':
      case 'CHAT_FORBIDDEN':
        return "You can't open this chat: join it in Telegram first.";
      case 'USERNAME_NOT_OCCUPIED':
      case 'USERNAME_INVALID':
        return 'No chat or channel has that name.';
      case 'MSG_ID_INVALID':
        return "That post doesn't exist (any more).";
      case 'SEARCH_QUERY_EMPTY':
        return 'Type something to search for.';
      case 'FILE_REFERENCE_EXPIRED':
        return 'Telegram moved this file. Open it again from its chat.';
    }
  }
  if (text.contains('Not connected') || text.contains('Connection') || text.contains('timed out') || text.contains('reconnect') || text.contains('proxy')) {
    return "Telegram can't be reached. Check the connection; if Telegram is blocked where you are, add a proxy.";
  }
  return code != null ? 'Telegram said $code.' : 'Something went wrong with Telegram.';
}

Future<void> forgetTelegram() async {
  await Telegram.i.signOut();
  await Telegram.i.setProxy(null);
  await Telegram.i.setAppKey(null);
}
