import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import 'webos.dart';

abstract final class TizenTv {
  static const _build = bool.fromEnvironment('VYSE_TIZEN');

  @visibleForTesting
  static bool? debugIs;

  static bool get isTv => debugIs ?? _build;

  static const packageId = 'com.vyse.vysetv';

  static const packageApi = String.fromEnvironment('VYSE_TIZEN_API', defaultValue: '6.5');

  static String? library(String name) {
    for (final dir in _libraryDirs()) {
      final path = '$dir/$name';
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  static List<String>? _dirs;

  static void playWav(String path) {
    try {
      final sm = DynamicLibrary.open('libcapi-media-sound-manager.so.0');
      final wav = DynamicLibrary.open('libcapi-media-wav-player.so.0');
      final createInfo = sm.lookupFunction<Int32 Function(Int32, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>), int Function(int, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>)>(
        'sound_manager_create_stream_information',
      );
      final start = wav.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Int32>), int Function(Pointer<Utf8>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Int32>)>(
        'wav_player_start_new',
      );
      final file = path.toNativeUtf8();
      final id = malloc<Int32>();
      final info = malloc<Pointer<Void>>();
      try {
        for (final type in const [3, 1]) {
          _streams[type] ??= () {
            info.value = nullptr;
            return createInfo(type, nullptr, nullptr, info) == 0 ? info.value : null;
          }();
          final stream = _streams[type];
          if (stream != null && start(file, stream, nullptr, nullptr, id) == 0) return;
        }
      } finally {
        malloc.free(file);
        malloc.free(id);
        malloc.free(info);
      }
    } catch (_) {
    }
  }

  static final _streams = <int, Pointer<Void>?>{};

  static List<String> _libraryDirs() => _dirs ??= [
    if (_resourceDir() case final res?) '${Directory(res).parent.path}/lib',
    '/opt/usr/globalapps/$packageId/lib',
    '/opt/usr/apps/$packageId/lib',
    '/usr/apps/$packageId/lib',
  ];

  static String? get modelName {
    if (!isTv) return null;
    final known = _model;
    if (known != null) return known.isEmpty ? null : known;
    String found = '';
    try {
      final lib = DynamicLibrary.open('libcapi-system-info.so.0');
      final get = lib.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Pointer<Utf8>>), int Function(Pointer<Utf8>, Pointer<Pointer<Utf8>>)>('system_info_get_platform_string');
      final key = 'http://tizen.org/system/model_name'.toNativeUtf8();
      final out = malloc<Pointer<Utf8>>()..value = nullptr;
      try {
        if (get(key, out) == 0 && out.value != nullptr) {
          found = out.value.toDartString().trim();
          malloc.free(out.value);
        }
      } finally {
        malloc.free(key);
        malloc.free(out);
      }
    } catch (_) {
    }
    _model = found;
    return found.isEmpty ? null : found;
  }

  static String? _model;

  static String? _resourceDir() {
    try {
      final lib = DynamicLibrary.open('libcapi-appfw-app-common.so.0');
      final get = lib.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('app_get_resource_path');
      final p = get();
      if (p == nullptr) return null;
      final path = p.toDartString();
      malloc.free(p);
      return path.endsWith('/') ? path.substring(0, path.length - 1) : path;
    } catch (_) {
      return null;
    }
  }
}

abstract final class LinuxTv {
  static bool get isTv => WebOS.isTv || TizenTv.isTv;
}
