library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('vyse/usenet');

class UsenetProgram {
  static String get fileName => Platform.isAndroid ? 'libvyse_usenet.so' : (Platform.isWindows ? 'vyse-usenet.exe' : 'vyse-usenet');

  static Future<String?> path() async {
    if (Platform.isAndroid) {
      try {
        final dir = await _channel.invokeMethod<String>('nativeLibraryDir');
        if (dir != null && File('$dir/$fileName').existsSync()) return '$dir/$fileName';
      } catch (_) {}
      return null;
    }
    final exe = File(Platform.resolvedExecutable).parent.path;
    final sep = Platform.pathSeparator;
    final candidates = <String>[
      if (Platform.isWindows) '$exe$sep$fileName',
      if (Platform.isLinux) ...['$exe/lib/$fileName', '$exe/$fileName', '$exe/../lib/$fileName'],
      if (Platform.isMacOS) ...[
        '$exe/../Frameworks/vyse_usenet.framework/Resources/$fileName',
        '$exe/../Frameworks/vyse_usenet.framework/Versions/A/Resources/$fileName',
        '$exe/../Resources/$fileName',
      ],
    ];
    for (final c in candidates) {
      if (File(c).existsSync()) return File(c).absolute.path;
    }
    return null;
  }
}

class UsenetLinked {
  static Future<bool> available() async {
    try {
      return await _channel.invokeMethod<bool>('hasEngine') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<int> start(String bootstrap) async {
    final port = await _channel.invokeMethod<int>('start', bootstrap);
    if (port == null || port <= 0) throw StateError('the Usenet engine did not start');
    return port;
  }

  static Future<void> stop() => _channel.invokeMethod<void>('stop');
}

typedef _StartC = Int32 Function(Pointer<Utf8>);
typedef _StartDart = int Function(Pointer<Utf8>);
typedef _StopC = Void Function();
typedef _StopDart = void Function();
typedef _ErrorC = Pointer<Utf8> Function();
typedef _ErrorDart = Pointer<Utf8> Function();

class UsenetLibrary {
  UsenetLibrary(String path) : this._(DynamicLibrary.open(path));

  UsenetLibrary._(DynamicLibrary lib)
    : _start = lib.lookupFunction<_StartC, _StartDart>('VyseUsenetStart'),
      _stop = lib.lookupFunction<_StopC, _StopDart>('VyseUsenetStop'),
      _error = lib.lookupFunction<_ErrorC, _ErrorDart>('VyseUsenetError');

  final _StartDart _start;
  final _StopDart _stop;
  final _ErrorDart _error;

  int start(String bootstrap) {
    final b = bootstrap.toNativeUtf8();
    try {
      final port = _start(b);
      if (port > 0) return port;
      final e = _error();
      throw StateError(e == nullptr ? 'the Usenet engine did not start' : e.toDartString());
    } finally {
      malloc.free(b);
    }
  }

  void stop() => _stop();
}
