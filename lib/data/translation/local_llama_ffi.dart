import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

typedef _NativeOpenC = Pointer<Void> Function(Pointer<Utf8>, Int32, Int32, Pointer<Utf8>, Int32);
typedef _NativeOpenDart = Pointer<Void> Function(Pointer<Utf8>, int, int, Pointer<Utf8>, int);

typedef _NativeCloseC = Void Function(Pointer<Void>);
typedef _NativeCloseDart = void Function(Pointer<Void>);

typedef _NativeAbortC = Void Function(Pointer<Void>);
typedef _NativeAbortDart = void Function(Pointer<Void>);

typedef _NativeGenerateC = Int32 Function(
  Pointer<Void>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Float,
  Int32,
  Pointer<Utf8>,
  Int32,
  Pointer<Utf8>,
  Int32,
);
typedef _NativeGenerateDart = int Function(
  Pointer<Void>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  double,
  int,
  Pointer<Utf8>,
  int,
  Pointer<Utf8>,
  int,
);

class LocalLlamaEngine {
  LocalLlamaEngine._();
  static final instance = LocalLlamaEngine._();

  @visibleForTesting
  static Future<String> Function({
    required String modelPath,
    required String systemPrompt,
    required String userPrompt,
    required double temperature,
    required int maxTokens,
  })? debugGenerateOverride;

  SendPort? _workerPort;
  Completer<SendPort>? _starting;
  bool _busy = false;

  bool get busy => _busy;

  static DynamicLibrary _openLibrary() {
    if (Platform.isLinux) {
      final bundled = '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}lib${Platform.pathSeparator}libvysetv_llama.so';
      if (File(bundled).existsSync()) {
        return DynamicLibrary.open(bundled);
      }
      return DynamicLibrary.open('libvysetv_llama.so');
    }
    if (Platform.isAndroid) {
      return DynamicLibrary.open('libvysetv_llama.so');
    }
    if (Platform.isWindows) {
      return DynamicLibrary.open('vysetv_llama.dll');
    }
    if (Platform.isMacOS || Platform.isIOS) {
      return DynamicLibrary.process();
    }
    throw UnsupportedError('Embedded GGUF runtime is not available on ${Platform.operatingSystem}');
  }

  static bool get isRuntimeAvailable {
    try {
      final lib = _openLibrary();
      return lib.providesSymbol('vysetv_llama_open') && lib.providesSymbol('vysetv_llama_generate');
    } catch (_) {
      return false;
    }
  }

  Future<SendPort> _ensureWorker() async {
    if (_workerPort != null) return _workerPort!;
    if (_starting != null) return _starting!.future;
    final comp = Completer<SendPort>();
    _starting = comp;

    final rx = ReceivePort();
    await Isolate.spawn(_workerMain, rx.sendPort, debugName: 'vysetv_llama_worker');
    rx.listen((msg) {
      if (msg is SendPort && !comp.isCompleted) {
        _workerPort = msg;
        comp.complete(msg);
      }
    });
    return comp.future;
  }

  Future<String> generate({
    required String modelPath,
    required String systemPrompt,
    required String userPrompt,
    double temperature = 0.2,
    int maxTokens = 1536,
    int nCtx = 4096,
  }) async {
    final override = debugGenerateOverride;
    if (override != null) {
      return override(
        modelPath: modelPath,
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        temperature: temperature,
        maxTokens: maxTokens,
      );
    }

    if (modelPath.trim().isEmpty || !File(modelPath).existsSync()) {
      throw StateError('Offline GGUF model file not found. Download or select a model in Settings > Reading > AI translation.');
    }

    final worker = await _ensureWorker();
    final reply = ReceivePort();
    _busy = true;
    try {
      worker.send({
        'op': 'gen',
        'modelPath': modelPath,
        'systemPrompt': systemPrompt,
        'userPrompt': userPrompt,
        'temperature': temperature,
        'maxTokens': maxTokens,
        'nCtx': nCtx,
        'reply': reply.sendPort,
      });
      final res = await reply.first;
      if (res is Map && res['ok'] == true) {
        return '${res['text'] ?? ''}'.trim();
      }
      final err = res is Map ? '${res['error'] ?? 'Offline inference failed'}' : 'Offline inference failed';
      throw StateError(err);
    } finally {
      _busy = false;
      reply.close();
    }
  }

  Future<void> unload() async {
    final port = _workerPort;
    if (port == null) return;
    final reply = ReceivePort();
    port.send({'op': 'unload', 'reply': reply.sendPort});
    await reply.first.timeout(const Duration(seconds: 5), onTimeout: () => null);
    reply.close();
  }

  static void _workerMain(SendPort mainPort) {
    final rx = ReceivePort();
    mainPort.send(rx.sendPort);

    DynamicLibrary? lib;
    _NativeOpenDart? fnOpen;
    _NativeCloseDart? fnClose;
    _NativeGenerateDart? fnGen;

    Pointer<Void> handle = nullptr;
    String loadedPath = '';
    int loadedCtx = 0;

    bool bind() {
      if (fnOpen != null && fnClose != null && fnGen != null) return true;
      try {
        lib = _openLibrary();
        fnOpen = lib!.lookupFunction<_NativeOpenC, _NativeOpenDart>('vysetv_llama_open');
        fnClose = lib!.lookupFunction<_NativeCloseC, _NativeCloseDart>('vysetv_llama_close');
        lib!.lookupFunction<_NativeAbortC, _NativeAbortDart>('vysetv_llama_abort');
        fnGen = lib!.lookupFunction<_NativeGenerateC, _NativeGenerateDart>('vysetv_llama_generate');
        return true;
      } catch (_) {
        return false;
      }
    }

    void closeCurrent() {
      if (handle != nullptr && fnClose != null) {
        fnClose!(handle);
      }
      handle = nullptr;
      loadedPath = '';
      loadedCtx = 0;
    }

    rx.listen((msg) {
      if (msg is! Map) return;
      final op = msg['op'];
      final reply = msg['reply'] as SendPort?;

      if (op == 'unload') {
        closeCurrent();
        reply?.send({'ok': true});
        return;
      }

      if (op == 'gen') {
        if (!bind()) {
          reply?.send({'ok': false, 'error': 'libvysetv_llama runtime not available on this build'});
          return;
        }
        final path = '${msg['modelPath'] ?? ''}';
        final nCtx = (msg['nCtx'] as num?)?.toInt() ?? 4096;

        final errPtr = calloc<Uint8>(512).cast<Utf8>();
        try {
          if (handle == nullptr || loadedPath != path || loadedCtx != nCtx) {
            closeCurrent();
            final pPtr = path.toNativeUtf8();
            try {
              handle = fnOpen!(pPtr, nCtx, 0, errPtr, 512);
            } finally {
              calloc.free(pPtr);
            }
            if (handle == nullptr) {
              reply?.send({'ok': false, 'error': errPtr.toDartString()});
              return;
            }
            loadedPath = path;
            loadedCtx = nCtx;
          }

          final sysPtr = '${msg['systemPrompt'] ?? ''}'.toNativeUtf8();
          final usrPtr = '${msg['userPrompt'] ?? ''}'.toNativeUtf8();
          const outCap = 131072;
          final outPtr = calloc<Uint8>(outCap).cast<Utf8>();
          try {
            final len = fnGen!(
              handle,
              sysPtr,
              usrPtr,
              (msg['temperature'] as num?)?.toDouble() ?? 0.2,
              (msg['maxTokens'] as num?)?.toInt() ?? 1536,
              outPtr,
              outCap,
              errPtr,
              512,
            );
            if (len < 0) {
              reply?.send({'ok': false, 'error': errPtr.toDartString()});
            } else {
              reply?.send({'ok': true, 'text': outPtr.toDartString(length: len)});
            }
          } finally {
            calloc.free(sysPtr);
            calloc.free(usrPtr);
            calloc.free(outPtr);
          }
        } catch (e) {
          reply?.send({'ok': false, 'error': '$e'});
        } finally {
          calloc.free(errPtr);
        }
      }
    });
  }
}
