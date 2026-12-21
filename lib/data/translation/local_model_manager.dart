import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_llama_ffi.dart';

class LocalGgufModel {
  const LocalGgufModel({
    required this.id,
    required this.name,
    required this.filename,
    required this.downloadUrl,
    required this.sizeBytes,
    required this.summary,
  });

  final String id;
  final String name;
  final String filename;
  final String downloadUrl;
  final int sizeBytes;
  final String summary;

  String get sizeLabel {
    final mb = sizeBytes / (1024 * 1024);
    return mb >= 1024 ? '${(mb / 1024).toStringAsFixed(2)} GB' : '${mb.round()} MB';
  }
}

const kRecommendedGgufModels = <LocalGgufModel>[
  LocalGgufModel(
    id: 'qwen2.5-0.5b-instruct-q4_k_m',
    name: 'Qwen 2.5 0.5B Instruct (Q4_K_M)',
    filename: 'qwen2.5-0.5b-instruct-q4_k_m.gguf',
    downloadUrl: 'https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf',
    sizeBytes: 491400032,
    summary: 'Ultra-fast, minimal storage (~469 MB) for quick drafts & mobile tests.',
  ),
  LocalGgufModel(
    id: 'gemma-3-1b-it-q4_k_m',
    name: 'Gemma 3 1B Instruct (Q4_K_M)',
    filename: 'gemma-3-1b-it-Q4_K_M.gguf',
    downloadUrl: 'https://huggingface.co/unsloth/gemma-3-1b-it-GGUF/resolve/main/gemma-3-1b-it-Q4_K_M.gguf',
    sizeBytes: 806058272,
    summary: 'Balanced 140-language Google Gemma 3 compact translator (~769 MB).',
  ),
  LocalGgufModel(
    id: 'qwen2.5-1.5b-instruct-q4_k_m',
    name: 'Qwen 2.5 1.5B Instruct (Q4_K_M)',
    filename: 'qwen2.5-1.5b-instruct-q4_k_m.gguf',
    downloadUrl: 'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf',
    sizeBytes: 1117320736,
    summary: 'Recommended balance of CJK/Russian/English fluency & phone speed (~1.04 GB).',
  ),
  LocalGgufModel(
    id: 'qwen2.5-3b-instruct-q4_k_m',
    name: 'Qwen 2.5 3B Instruct (Q4_K_M)',
    filename: 'qwen2.5-3b-instruct-q4_k_m.gguf',
    downloadUrl: 'https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf',
    sizeBytes: 2104932768,
    summary: 'Highest offline literary quality for flagship phones with 8+ GB RAM (~1.96 GB).',
  ),
];

class LocalModelManager {
  LocalModelManager._();
  static final instance = LocalModelManager._();

  static const _keyActivePath = 'ai_trans.local_gguf_path';

  final activePath = ValueNotifier<String>('');
  final downloadedPaths = ValueNotifier<Map<String, String>>({});
  final downloadingModelId = ValueNotifier<String?>(null);
  final downloadProgress = ValueNotifier<double>(0.0);
  final downloadStatus = ValueNotifier<String?>(null);

  bool _cancelRequested = false;
  http.Client? _dlClient;
  Directory? _overrideDir;

  @visibleForTesting
  void setDebugDirectory(Directory? dir) => _overrideDir = dir;

  Future<Directory> modelsDirectory() async {
    final base = _overrideDir ?? await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'gguf_models'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> refresh() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = (prefs.getString(_keyActivePath) ?? '').trim();
      final dir = await modelsDirectory();
      final map = <String, String>{};
      for (final m in kRecommendedGgufModels) {
        final f = File(p.join(dir.path, m.filename));
        if (await f.exists() && await f.length() > 1024 * 1024) {
          map[m.id] = f.path;
        }
      }
      downloadedPaths.value = map;
      if (saved.isNotEmpty && await File(saved).exists()) {
        activePath.value = saved;
      } else if (map.isNotEmpty) {
        activePath.value = map.values.first;
        await prefs.setString(_keyActivePath, activePath.value);
      } else {
        activePath.value = saved;
      }
    } catch (_) {}
  }

  Future<void> setActiveModelPath(String path) async {
    final clean = path.trim();
    if (clean != activePath.value) {
      await LocalLlamaEngine.instance.unload();
    }
    activePath.value = clean;
    final prefs = await SharedPreferences.getInstance();
    if (clean.isEmpty) {
      await prefs.remove(_keyActivePath);
    } else {
      await prefs.setString(_keyActivePath, clean);
    }
  }

  Future<void> downloadModel(LocalGgufModel model) async {
    if (downloadingModelId.value != null) return;
    _cancelRequested = false;
    downloadingModelId.value = model.id;
    downloadProgress.value = 0.0;
    downloadStatus.value = 'Connecting…';

    final dir = await modelsDirectory();
    final target = File(p.join(dir.path, model.filename));
    final part = File('${target.path}.part');
    final client = http.Client();
    _dlClient = client;

    try {
      final req = http.Request('GET', Uri.parse(model.downloadUrl));
      final resp = await client.send(req).timeout(const Duration(seconds: 25));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw Exception('HTTP ${resp.statusCode} downloading ${model.name}');
      }

      final total = resp.contentLength ?? model.sizeBytes;
      var received = 0;
      final sink = part.openWrite();
      try {
        await for (final chunk in resp.stream) {
          if (_cancelRequested) {
            throw StateError('Download cancelled');
          }
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            downloadProgress.value = (received / total).clamp(0.0, 1.0);
            final gotMb = (received / (1024 * 1024)).toStringAsFixed(1);
            final totMb = (total / (1024 * 1024)).toStringAsFixed(0);
            downloadStatus.value = '$gotMb / $totMb MB';
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      await refresh();
      await setActiveModelPath(target.path);
      downloadStatus.value = 'Ready (${model.name})';
    } catch (e) {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      downloadStatus.value = _cancelRequested ? 'Cancelled' : '$e'.replaceFirst('Exception: ', '');
      rethrow;
    } finally {
      client.close();
      _dlClient = null;
      downloadingModelId.value = null;
    }
  }

  void cancelDownload() {
    _cancelRequested = true;
    _dlClient?.close();
  }

  Future<void> deleteModel(LocalGgufModel model) async {
    final dir = await modelsDirectory();
    final f = File(p.join(dir.path, model.filename));
    if (activePath.value == f.path) {
      await setActiveModelPath('');
    }
    if (await f.exists()) await f.delete();
    await refresh();
  }
}
