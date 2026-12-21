
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import '../../data/app_settings.dart';
import 'tizen_tv.dart';

class TvConverterError implements Exception {
  TvConverterError(this.message);
  final String message;

  @override
  String toString() => 'TV converter: $message';
}

class ConvertedFilm {
  const ConvertedFilm({required this.id, required this.master, required this.media, required this.segments, required this.duration, required this.indexed});

  factory ConvertedFilm.fromJson(Map<String, Object?> j) => ConvertedFilm(
    id: j['id'] as String,
    master: j['url'] as String,
    media: j['media'] as String,
    segments: (j['segments'] as num?)?.toInt() ?? 0,
    duration: (j['duration'] as num?)?.toDouble() ?? 0,
    indexed: j['indexed'] == true,
  );

  final String id;

  final String master;
  final String media;
  final int segments;

  final double duration;

  final bool indexed;
}

abstract class TvConverter {
  static TvConverter? get forThisTv {
    if (!AppSettings.tvConverter.value) return null;
    if (debugInstance != null) return debugInstance;
    if (!TizenTv.isTv) return null;
    final path = _path ??= TizenTv.library(libraryName) ?? '';
    if (path.isEmpty) return null;
    return _ffi ??= _FfiTvConverter(path);
  }

  static const libraryName = 'libvyse_tvconv.so';
  static String? _path;
  static _FfiTvConverter? _ffi;

  @visibleForTesting
  static TvConverter? debugInstance;

  Future<Map<String, Object?>> probe(String url, {String name = '', Duration timeout = const Duration(seconds: 30)});

  Future<ConvertedFilm> open(String url, Map<String, Object?> plan);

  Future<void> close(String id);

  Future<Map<String, Object?>> status(String id);

  Future<Map<String, Object?>> subtitles(String id, int stream, {required int sinceMs, int max = 60});

  Future<List<String>> log();
}

class _FfiTvConverter extends TvConverter {
  _FfiTvConverter(this.path);

  final String path;

  @override
  Future<Map<String, Object?>> probe(String url, {String name = '', Duration timeout = const Duration(seconds: 30)}) async {
    final path = this.path;
    final options = jsonEncode({'name': name, 'timeout_ms': timeout.inMilliseconds});
    return _ok(await Isolate.run(() => _Vtc(path).call2(_Vtc.probe, url, options)));
  }

  @override
  Future<ConvertedFilm> open(String url, Map<String, Object?> plan) async {
    final path = this.path;
    final json = jsonEncode(plan);
    return ConvertedFilm.fromJson(_ok(await Isolate.run(() => _Vtc(path).call2(_Vtc.open, url, json))));
  }

  @override
  Future<void> close(String id) {
    final path = this.path;
    return Isolate.run(() => _Vtc(path).close(id));
  }

  @override
  Future<Map<String, Object?>> status(String id) async {
    final path = this.path;
    return _ok(await Isolate.run(() => _Vtc(path).call1(_Vtc.status, id)));
  }

  @override
  Future<Map<String, Object?>> subtitles(String id, int stream, {required int sinceMs, int max = 60}) async {
    final path = this.path;
    return _ok(await Isolate.run(() => _Vtc(path).subtitles(id, stream, sinceMs, max)));
  }

  @override
  Future<List<String>> log() async {
    final path = this.path;
    final j = await Isolate.run(() => _Vtc(path).log());
    return [for (final l in (j['lines'] as List? ?? const [])) '$l'];
  }

  static Map<String, Object?> _ok(Map<String, Object?> j) {
    if (j['ok'] == true) return j;
    throw TvConverterError('${j['error'] ?? 'no answer'}');
  }
}

typedef _Str1 = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _Str2 = Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>);

class _Vtc {
  _Vtc(String path) : _lib = DynamicLibrary.open(path);

  final DynamicLibrary _lib;

  static const probe = 'vtc_probe';
  static const open = 'vtc_open';
  static const status = 'vtc_status';

  late final _free = _lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('vtc_free');

  Map<String, Object?> _take(Pointer<Utf8> p) {
    if (p == nullptr) return const {'ok': false, 'error': 'no answer (out of memory?)'};
    try {
      final j = jsonDecode(p.toDartString());
      return j is Map ? j.cast<String, Object?>() : const {'ok': false, 'error': 'not an answer'};
    } finally {
      _free(p);
    }
  }

  Map<String, Object?> call1(String fn, String a) {
    final f = _lib.lookupFunction<_Str1, _Str1>(fn);
    final pa = a.toNativeUtf8();
    try {
      return _take(f(pa));
    } finally {
      malloc.free(pa);
    }
  }

  Map<String, Object?> call2(String fn, String a, String b) {
    final f = _lib.lookupFunction<_Str2, _Str2>(fn);
    final pa = a.toNativeUtf8(), pb = b.toNativeUtf8();
    try {
      return _take(f(pa, pb));
    } finally {
      malloc.free(pa);
      malloc.free(pb);
    }
  }

  void close(String id) {
    final f = _lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('vtc_close');
    final p = id.toNativeUtf8();
    try {
      f(p);
    } finally {
      malloc.free(p);
    }
  }

  Map<String, Object?> subtitles(String id, int stream, int sinceMs, int max) {
    final f = _lib.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>, Int32, Int64, Int32), Pointer<Utf8> Function(Pointer<Utf8>, int, int, int)>('vtc_subtitles');
    final p = id.toNativeUtf8();
    try {
      return _take(f(p, stream, sinceMs, max));
    } finally {
      malloc.free(p);
    }
  }

  Map<String, Object?> log() => _take(_lib.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('vtc_log')());
}
