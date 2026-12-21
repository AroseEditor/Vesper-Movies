import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/translation/translation_models.dart';

class AiTranslationSettings {
  AiTranslationSettings._();

  static const _keyProvider = 'ai_trans.provider';
  static const _keyTargetLang = 'ai_trans.target_lang';
  static const _keySourceLang = 'ai_trans.source_lang';
  static const _keyStyle = 'ai_trans.style';
  static const _keyNovelView = 'ai_trans.novel_view';
  static const _keyAutoNovels = 'ai_trans.auto_novels';
  static const _keyMangaOverlay = 'ai_trans.manga_overlay';
  static const _keyCustomPrompt = 'ai_trans.custom_prompt';
  static const _keyGlossary = 'ai_trans.glossary';
  static const _keyModels = 'ai_trans.models';
  static const _keyBaseUrls = 'ai_trans.base_urls';
  static const _keyTemperature = 'ai_trans.temperature';

  static const _securePrefix = 'vyse.ai_trans.key.';
  static const _secureFallbackPrefix = 'ai_trans.fallback_key.';
  static const _storage = FlutterSecureStorage();

  static final provider = ValueNotifier<TranslationProvider>(TranslationProvider.google);
  static final targetLanguage = ValueNotifier<String>('en');
  static final sourceLanguage = ValueNotifier<String>('auto');
  static final stylePreset = ValueNotifier<TranslationStylePreset>(TranslationStylePreset.professional);
  static final novelViewMode = ValueNotifier<NovelTranslationViewMode>(NovelTranslationViewMode.translated);
  static final autoTranslateNovels = ValueNotifier<bool>(false);
  static final showMangaOverlay = ValueNotifier<bool>(true);
  static final customPrompt = ValueNotifier<String>('');
  static final glossary = ValueNotifier<List<GlossaryEntry>>(const []);
  static final temperature = ValueNotifier<double>(0.25);

  static final configRevision = ValueNotifier<int>(0);

  static Map<String, String> _models = {};
  static Map<String, String> _baseUrls = {};
  static final Map<String, String> _apiKeys = {};
  static bool _loaded = false;
  static Future<void>? _loadingFuture;

  static Future<void> reloadIfNeeded() {
    if (_loaded) return Future.value();
    return _loadingFuture ??= reload();
  }

  static Future<void> reload() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      provider.value = TranslationProvider.fromId(prefs.getString(_keyProvider));
      targetLanguage.value = prefs.getString(_keyTargetLang) ?? 'en';
      sourceLanguage.value = prefs.getString(_keySourceLang) ?? 'auto';
      stylePreset.value = TranslationStylePreset.fromId(prefs.getString(_keyStyle));
      novelViewMode.value = NovelTranslationViewMode.fromName(prefs.getString(_keyNovelView));
      autoTranslateNovels.value = prefs.getBool(_keyAutoNovels) ?? false;
      showMangaOverlay.value = prefs.getBool(_keyMangaOverlay) ?? true;
      customPrompt.value = prefs.getString(_keyCustomPrompt) ?? '';
      glossary.value = decodeGlossaryList(prefs.getString(_keyGlossary));
      temperature.value = (prefs.getDouble(_keyTemperature) ?? 0.25).clamp(0.0, 1.2);
      _models = _decodeStringMap(prefs.getString(_keyModels));
      _baseUrls = _decodeStringMap(prefs.getString(_keyBaseUrls));

      _apiKeys.clear();
      for (final p in TranslationProvider.values) {
        String? secret;
        try {
          secret = await _storage.read(key: '$_securePrefix${p.id}');
        } catch (_) {
        }
        secret ??= prefs.getString('$_secureFallbackPrefix${p.id}');
        if (secret != null && secret.trim().isNotEmpty) {
          _apiKeys[p.id] = secret.trim();
        }
      }
      _loaded = true;
      configRevision.value++;
    } catch (_) {}
  }

  static Future<void> _ensureLoaded() async {
    if (!_loaded) await reload();
  }

  static String modelFor(TranslationProvider p) {
    final v = _models[p.id]?.trim();
    return (v == null || v.isEmpty) ? p.defaultModel : v;
  }

  static String baseUrlFor(TranslationProvider p) {
    final v = _baseUrls[p.id]?.trim();
    return (v == null || v.isEmpty) ? p.defaultBaseUrl : v;
  }

  static String apiKeyFor(TranslationProvider p) => _apiKeys[p.id] ?? '';

  static bool hasCredentialsFor(TranslationProvider p) => !p.requiresKey || apiKeyFor(p).isNotEmpty;

  static Future<void> setProvider(TranslationProvider p) async {
    await _ensureLoaded();
    provider.value = p;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyProvider, p.id);
    configRevision.value++;
  }

  static Future<void> setTargetLanguage(String code) async {
    await _ensureLoaded();
    final c = code.trim().isEmpty ? 'en' : code.trim();
    targetLanguage.value = c;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyTargetLang, c);
  }

  static Future<void> setSourceLanguage(String code) async {
    await _ensureLoaded();
    final c = code.trim().isEmpty ? 'auto' : code.trim();
    sourceLanguage.value = c;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySourceLang, c);
  }

  static Future<void> setStylePreset(TranslationStylePreset style) async {
    await _ensureLoaded();
    stylePreset.value = style;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyStyle, style.id);
  }

  static Future<void> setNovelViewMode(NovelTranslationViewMode mode) async {
    await _ensureLoaded();
    novelViewMode.value = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyNovelView, mode.name);
  }

  static Future<void> setAutoTranslateNovels(bool enabled) async {
    await _ensureLoaded();
    autoTranslateNovels.value = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyAutoNovels, enabled);
  }

  static Future<void> setShowMangaOverlay(bool enabled) async {
    await _ensureLoaded();
    showMangaOverlay.value = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyMangaOverlay, enabled);
  }

  static Future<void> setCustomPrompt(String text) async {
    await _ensureLoaded();
    customPrompt.value = text.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyCustomPrompt, customPrompt.value);
  }

  static Future<void> setTemperature(double value) async {
    await _ensureLoaded();
    temperature.value = value.clamp(0.0, 1.2);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyTemperature, temperature.value);
  }

  static Future<void> setModel(TranslationProvider p, String model) async {
    await _ensureLoaded();
    final clean = model.trim();
    if (clean.isEmpty) {
      _models.remove(p.id);
    } else {
      _models[p.id] = clean;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyModels, jsonEncode(_models));
    configRevision.value++;
  }

  static Future<void> setBaseUrl(TranslationProvider p, String url) async {
    await _ensureLoaded();
    final clean = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (clean.isEmpty) {
      _baseUrls.remove(p.id);
    } else {
      _baseUrls[p.id] = clean;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyBaseUrls, jsonEncode(_baseUrls));
    configRevision.value++;
  }

  static Future<void> setApiKey(TranslationProvider p, String key) async {
    await _ensureLoaded();
    final clean = key.trim();
    if (clean.isEmpty) {
      _apiKeys.remove(p.id);
    } else {
      _apiKeys[p.id] = clean;
    }
    try {
      if (clean.isEmpty) {
        await _storage.delete(key: '$_securePrefix${p.id}');
      } else {
        await _storage.write(key: '$_securePrefix${p.id}', value: clean);
      }
    } catch (_) {
      final prefs = await SharedPreferences.getInstance();
      if (clean.isEmpty) {
        await prefs.remove('$_secureFallbackPrefix${p.id}');
      } else {
        await prefs.setString('$_secureFallbackPrefix${p.id}', clean);
      }
    }
    configRevision.value++;
  }

  static Future<void> addGlossaryEntry(String source, String target) async {
    await _ensureLoaded();
    final src = source.trim();
    final dst = target.trim();
    if (src.isEmpty || dst.isEmpty) return;
    final next = [
      GlossaryEntry(source: src, target: dst),
      for (final e in glossary.value)
        if (e.source.toLowerCase() != src.toLowerCase()) e,
    ];
    glossary.value = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyGlossary, encodeGlossaryList(next));
  }

  static Future<void> removeGlossaryEntry(String source) async {
    await _ensureLoaded();
    final next = glossary.value.where((e) => e.source != source).toList();
    glossary.value = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyGlossary, encodeGlossaryList(next));
  }

  static Future<Map<String, dynamic>> exportPreferences() async {
    await _ensureLoaded();
    return {
      'provider': provider.value.id,
      'targetLanguage': targetLanguage.value,
      'sourceLanguage': sourceLanguage.value,
      'stylePreset': stylePreset.value.id,
      'novelViewMode': novelViewMode.value.name,
      'autoTranslateNovels': autoTranslateNovels.value,
      'showMangaOverlay': showMangaOverlay.value,
      'customPrompt': customPrompt.value,
      'temperature': temperature.value,
      'glossary': encodeGlossaryList(glossary.value),
      'models': Map<String, String>.from(_models),
      'baseUrls': Map<String, String>.from(_baseUrls),
    };
  }

  static Future<void> importPreferences(Map<String, dynamic> data, {bool replaceGlossary = false}) async {
    await _ensureLoaded();
    final prefs = await SharedPreferences.getInstance();
    if (data['provider'] is String) await setProvider(TranslationProvider.fromId(data['provider'] as String));
    if (data['targetLanguage'] is String) await setTargetLanguage(data['targetLanguage'] as String);
    if (data['sourceLanguage'] is String) await setSourceLanguage(data['sourceLanguage'] as String);
    if (data['stylePreset'] is String) await setStylePreset(TranslationStylePreset.fromId(data['stylePreset'] as String));
    if (data['novelViewMode'] is String) await setNovelViewMode(NovelTranslationViewMode.fromName(data['novelViewMode'] as String));
    if (data['autoTranslateNovels'] is bool) await setAutoTranslateNovels(data['autoTranslateNovels'] as bool);
    if (data['showMangaOverlay'] is bool) await setShowMangaOverlay(data['showMangaOverlay'] as bool);
    if (data['customPrompt'] is String) await setCustomPrompt(data['customPrompt'] as String);
    if (data['temperature'] is num) await setTemperature((data['temperature'] as num).toDouble());

    if (data['glossary'] is String) {
      final incoming = decodeGlossaryList(data['glossary'] as String);
      if (replaceGlossary) {
        glossary.value = incoming;
      } else {
        final merged = <String, GlossaryEntry>{
          for (final e in glossary.value) e.source.toLowerCase(): e,
          for (final e in incoming) e.source.toLowerCase(): e,
        };
        glossary.value = merged.values.toList();
      }
      await prefs.setString(_keyGlossary, encodeGlossaryList(glossary.value));
    }

    if (data['models'] is Map) {
      final incomingModels = {
        for (final e in (data['models'] as Map).entries)
          if ('${e.value}'.trim().isNotEmpty) '${e.key}': '${e.value}'.trim(),
      };
      _models = replaceGlossary ? incomingModels : {..._models, ...incomingModels};
      await prefs.setString(_keyModels, jsonEncode(_models));
    }
    if (data['baseUrls'] is Map) {
      final incomingUrls = {
        for (final e in (data['baseUrls'] as Map).entries)
          if ('${e.value}'.trim().isNotEmpty) '${e.key}': '${e.value}'.trim(),
      };
      _baseUrls = replaceGlossary ? incomingUrls : {..._baseUrls, ...incomingUrls};
      await prefs.setString(_keyBaseUrls, jsonEncode(_baseUrls));
    }
    configRevision.value++;
  }

  static Future<Map<String, String>> exportApiKeys() async {
    await _ensureLoaded();
    return {
      for (final e in _apiKeys.entries)
        if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
    };
  }

  static Future<void> importApiKeys(Map<String, dynamic> keys, {bool replaceMissing = false}) async {
    await _ensureLoaded();
    for (final p in TranslationProvider.values) {
      final raw = keys[p.id];
      if (raw is String && raw.trim().isNotEmpty) {
        await setApiKey(p, raw);
      } else if (replaceMissing && _apiKeys.containsKey(p.id)) {
        await setApiKey(p, '');
      }
    }
  }

  static Map<String, String> _decodeStringMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return {};
      return {
        for (final e in m.entries)
          if ('${e.value}'.trim().isNotEmpty) '${e.key}': '${e.value}'.trim(),
      };
    } catch (_) {
      return {};
    }
  }
}

class TranslationCache {
  TranslationCache._();

  static const _novelCacheKey = 'ai_trans.cache_novels';
  static const _mangaCacheKey = 'ai_trans.cache_manga';
  static const _maxNovelEntries = 30;
  static const _maxMangaEntries = 60;

  static Future<List<String>?> getNovelChapter(
    String chapterUrl, {
    required String targetLang,
    required TranslationProvider provider,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = _readMap(prefs.getString(_novelCacheKey));
      final key = '$chapterUrl|${provider.id}|$targetLang';
      final entry = map[key];
      if (entry is List) return [for (final s in entry) '$s'];
    } catch (_) {}
    return null;
  }

  static Future<void> putNovelChapter(
    String chapterUrl, {
    required String targetLang,
    required TranslationProvider provider,
    required List<String> translatedBlocks,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = _readMap(prefs.getString(_novelCacheKey));
      final key = '$chapterUrl|${provider.id}|$targetLang';
      map.remove(key);
      map[key] = translatedBlocks;
      while (map.length > _maxNovelEntries) {
        map.remove(map.keys.first);
      }
      await prefs.setString(_novelCacheKey, jsonEncode(map));
    } catch (_) {}
  }

  static Future<List<MangaTranslatedRegion>?> getMangaPage(
    String pageUrl, {
    required String targetLang,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = _readMap(prefs.getString(_mangaCacheKey));
      final key = '$pageUrl|$targetLang';
      final raw = map[key];
      if (raw is List) {
        return [
          for (final item in raw)
            if (item is Map) MangaTranslatedRegion.fromJson(Map<String, dynamic>.from(item)),
        ];
      }
    } catch (_) {}
    return null;
  }

  static Future<void> putMangaPage(
    String pageUrl, {
    required String targetLang,
    required List<MangaTranslatedRegion> regions,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final map = _readMap(prefs.getString(_mangaCacheKey));
      final key = '$pageUrl|$targetLang';
      map.remove(key);
      map[key] = [for (final r in regions) r.toJson()];
      while (map.length > _maxMangaEntries) {
        map.remove(map.keys.first);
      }
      await prefs.setString(_mangaCacheKey, jsonEncode(map));
    } catch (_) {}
  }

  static Future<void> clearAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_novelCacheKey);
      await prefs.remove(_mangaCacheKey);
    } catch (_) {}
  }

  static Map<String, dynamic> _readMap(String? raw) {
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      final d = jsonDecode(raw);
      return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }
}
