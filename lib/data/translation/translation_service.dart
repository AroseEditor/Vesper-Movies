import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../../models/translation/translation_models.dart';
import 'local_llama_ffi.dart';
import 'local_model_manager.dart';
import 'translation_settings.dart';

class AiTranslationService {
  AiTranslationService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static final instance = AiTranslationService();

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  Future<String> translateQuick(
    String text, {
    TranslationProvider? providerOverride,
    String? targetLangOverride,
    String? sourceLangOverride,
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) return '';
    await AiTranslationSettings.reloadIfNeeded();
    final provider = providerOverride ?? AiTranslationSettings.provider.value;
    final targetLang = targetLangOverride ?? AiTranslationSettings.targetLanguage.value;
    final sourceLang = sourceLangOverride ?? AiTranslationSettings.sourceLanguage.value;
    final results = await translateBatch(
      [clean],
      provider: provider,
      targetLang: targetLang,
      sourceLang: sourceLang,
    );
    return results.first.trim();
  }

  Future<List<String>> translateBatch(
    List<String> texts, {
    required TranslationProvider provider,
    required String targetLang,
    String sourceLang = 'auto',
    void Function(int done, int total)? onProgress,
  }) async {
    if (texts.isEmpty) return const [];
    if (!AiTranslationSettings.hasCredentialsFor(provider)) {
      throw StateError('${provider.label} requires an API key in Settings > Reading > AI translation.');
    }

    if (provider == TranslationProvider.localGguf && LocalModelManager.instance.activePath.value.isEmpty) {
      await LocalModelManager.instance.refresh();
    }

    final total = texts.length;
    final out = List<String>.filled(total, '');
    final maxItemsPerChunk = provider == TranslationProvider.localGguf ? 6 : 16;
    final maxCharsPerChunk = provider == TranslationProvider.localGguf ? 1500 : 4200;

    var start = 0;
    while (start < total) {
      var end = start;
      var chars = 0;
      while (end < total && (end - start) < maxItemsPerChunk) {
        final len = texts[end].length;
        if (end > start && chars + len > maxCharsPerChunk) break;
        chars += len;
        end++;
      }
      final chunk = texts.sublist(start, end);
      final translated = await _translateChunk(
        chunk,
        provider: provider,
        targetLang: targetLang,
        sourceLang: sourceLang,
      );
      for (var i = 0; i < chunk.length; i++) {
        final val = (i < translated.length ? translated[i] : '').trim();
        out[start + i] = val.isEmpty ? chunk[i] : val;
      }
      start = end;
      onProgress?.call(start, total);
    }
    return out;
  }

  Future<List<String>> translateNovelBlocks(
    List<NovelBlockItem> blocks, {
    required String chapterUrl,
    TranslationProvider? providerOverride,
    String? targetLangOverride,
    bool forceRefresh = false,
    void Function(int done, int total)? onProgress,
  }) async {
    await AiTranslationSettings.reloadIfNeeded();
    final provider = providerOverride ?? AiTranslationSettings.provider.value;
    final targetLang = targetLangOverride ?? AiTranslationSettings.targetLanguage.value;
    final sourceLang = AiTranslationSettings.sourceLanguage.value;

    final translatable = [for (final b in blocks) if (b.isTranslatable) b.text];
    if (translatable.isEmpty) return const [];

    if (!forceRefresh && chapterUrl.isNotEmpty) {
      final cached = await TranslationCache.getNovelChapter(
        chapterUrl,
        targetLang: targetLang,
        provider: provider,
      );
      if (cached != null && cached.length == translatable.length) {
        onProgress?.call(translatable.length, translatable.length);
        return cached;
      }
    }

    final result = await translateBatch(
      translatable,
      provider: provider,
      targetLang: targetLang,
      sourceLang: sourceLang,
      onProgress: onProgress,
    );

    if (chapterUrl.isNotEmpty && result.length == translatable.length) {
      await TranslationCache.putNovelChapter(
        chapterUrl,
        targetLang: targetLang,
        provider: provider,
        translatedBlocks: result,
      );
    }
    return result;
  }

  Future<MangaPageTranslationResult> translateMangaPage({
    required String pageUrl,
    Uint8List? imageBytes,
    Map<String, String>? headers,
    bool forceRefresh = false,
  }) async {
    await AiTranslationSettings.reloadIfNeeded();
    final targetLang = AiTranslationSettings.targetLanguage.value;

    if (!forceRefresh && pageUrl.isNotEmpty) {
      final cached = await TranslationCache.getMangaPage(pageUrl, targetLang: targetLang);
      if (cached != null) {
        return MangaPageTranslationSuccess(cached, fromCache: true);
      }
    }

    final endpoint = _resolveVisionEndpoint();
    if (endpoint == null) {
      return const MangaPageTranslationMissingConfig();
    }

    Uint8List bytes;
    if (imageBytes != null && imageBytes.isNotEmpty) {
      bytes = imageBytes;
    } else {
      try {
        final mergedHeaders = <String, String>{
          'User-Agent': _ua,
          ...?headers,
        };
        final resp = await _client
            .get(Uri.parse(pageUrl), headers: mergedHeaders)
            .timeout(const Duration(seconds: 20));
        if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) {
          return MangaPageTranslationFailure('Failed to download page image (HTTP ${resp.statusCode})');
        }
        bytes = resp.bodyBytes;
      } catch (e) {
        return MangaPageTranslationFailure('Could not download page image: $e');
      }
    }

    final mimeType = detectImageMimeType(bytes);
    final b64 = base64Encode(bytes);
    final prompt = buildMangaVisionPrompt(
      targetLanguage: languageNameForCode(targetLang),
      glossary: AiTranslationSettings.glossary.value,
    );

    try {
      final rawText = endpoint.provider == TranslationProvider.gemini
          ? await _callGeminiVision(endpoint, mimeType, b64, prompt)
          : await _callOpenAiVision(endpoint, mimeType, b64, prompt);

      final regions = parseMangaVisionRegions(rawText);
      if (pageUrl.isNotEmpty) {
        await TranslationCache.putMangaPage(pageUrl, targetLang: targetLang, regions: regions);
      }
      return MangaPageTranslationSuccess(regions);
    } catch (e) {
      return MangaPageTranslationFailure('$e'.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', ''));
    }
  }

  Future<String> testConnection({
    required TranslationProvider provider,
    String? apiKey,
    String? model,
    String? baseUrl,
  }) async {
    await AiTranslationSettings.reloadIfNeeded();
    final key = (apiKey ?? AiTranslationSettings.apiKeyFor(provider)).trim();
    if (provider.requiresKey && key.isEmpty) {
      throw StateError('${provider.label} requires an API key.');
    }
    final translated = await _translateChunk(
      const ['Hello world'],
      provider: provider,
      targetLang: AiTranslationSettings.targetLanguage.value,
      sourceLang: 'en',
      apiKeyOverride: key,
      modelOverride: (model ?? '').trim().isEmpty ? null : model!.trim(),
      baseUrlOverride: (baseUrl ?? '').trim().isEmpty ? null : baseUrl!.trim(),
    );
    return translated.first;
  }


  Future<List<String>> _translateChunk(
    List<String> chunk, {
    required TranslationProvider provider,
    required String targetLang,
    required String sourceLang,
    String? apiKeyOverride,
    String? modelOverride,
    String? baseUrlOverride,
  }) async {
    if (provider == TranslationProvider.google) {
      return _translateGoogleChunk(chunk, sourceLang: sourceLang, targetLang: targetLang);
    }

    final systemPrompt = buildNovelSystemPrompt(
      targetLanguage: languageNameForCode(targetLang),
      sourceLanguage: sourceLang == 'auto' ? null : languageNameForCode(sourceLang),
      style: AiTranslationSettings.stylePreset.value,
      glossary: AiTranslationSettings.glossary.value,
      customPrompt: AiTranslationSettings.customPrompt.value,
    );
    final userPrompt = buildXmlPromptBatch(chunk);
    final apiKey = apiKeyOverride ?? AiTranslationSettings.apiKeyFor(provider);
    final model = modelOverride ?? AiTranslationSettings.modelFor(provider);
    final rawBaseUrl = baseUrlOverride ?? AiTranslationSettings.baseUrlFor(provider);

    final String raw;
    if (provider == TranslationProvider.localGguf) {
      raw = await LocalLlamaEngine.instance.generate(
        modelPath: LocalModelManager.instance.activePath.value,
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        temperature: AiTranslationSettings.temperature.value,
        maxTokens: 2048,
      );
    } else if (provider == TranslationProvider.gemini) {
      raw = await _callGeminiText(
        apiKey: apiKey,
        model: model,
        baseUrl: normalizeGeminiBaseUrl(rawBaseUrl),
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        temperature: AiTranslationSettings.temperature.value,
      );
    } else {
      raw = await _callOpenAiText(
        provider: provider,
        apiKey: apiKey,
        model: model,
        baseUrl: normalizeOpenAiBaseUrl(provider, rawBaseUrl),
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        temperature: AiTranslationSettings.temperature.value,
      );
    }

    final parsed = parseXmlSegmentBatch(raw, chunk.length);
    final out = <String>[];
    for (var i = 0; i < chunk.length; i++) {
      final candidate = parsed[i]?.trim() ?? '';
      if (candidate.isNotEmpty) {
        out.add(candidate);
      } else if (chunk.length == 1 && raw.trim().isNotEmpty) {
        out.add(stripCodeFences(raw).trim());
      } else {
        out.add(chunk[i]);
      }
    }
    return out;
  }


  Future<List<String>> _translateGoogleChunk(
    List<String> chunk, {
    required String sourceLang,
    required String targetLang,
  }) async {
    if (chunk.length <= 4) {
      return Future.wait([
        for (final item in chunk) _googleSingle(item, sourceLang: sourceLang, targetLang: targetLang),
      ]);
    }

    final buf = StringBuffer();
    for (var i = 0; i < chunk.length; i++) {
      if (i > 0) buf.write('\n[[#$i#]]\n');
      buf.write(chunk[i]);
    }
    final combined = await _googleSingle(buf.toString(), sourceLang: sourceLang, targetLang: targetLang);
    final markers = RegExp(r'\[\[\s*#\s*(\d+)\s*#\s*\]\]').allMatches(combined).toList();
    if (markers.length == chunk.length - 1) {
      final out = <String>[];
      var cursor = 0;
      for (final m in markers) {
        out.add(combined.substring(cursor, m.start).trim());
        cursor = m.end;
      }
      out.add(combined.substring(cursor).trim());
      if (out.length == chunk.length && out.every((s) => s.isNotEmpty)) {
        return out;
      }
    }

    final out = List<String>.filled(chunk.length, '');
    const batch = 4;
    for (var i = 0; i < chunk.length; i += batch) {
      final end = math.min(i + batch, chunk.length);
      final part = await Future.wait([
        for (var j = i; j < end; j++) _googleSingle(chunk[j], sourceLang: sourceLang, targetLang: targetLang),
      ]);
      for (var j = 0; j < part.length; j++) {
        out[i + j] = part[j];
      }
    }
    return out;
  }

  Future<String> _googleSingle(
    String text, {
    required String sourceLang,
    required String targetLang,
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) return text;
    final sl = sourceLang.trim().isEmpty ? 'auto' : sourceLang.trim();
    final tl = targetLang.trim().isEmpty ? 'en' : targetLang.trim();

    final uri = Uri.https('translate.googleapis.com', '/translate_a/single', {
      'client': 'gtx',
      'sl': sl,
      'tl': tl,
      'dt': 't',
    });

    final resp = await _client
        .post(
          uri,
          headers: const {
            'User-Agent': _ua,
            'Content-Type': 'application/x-www-form-urlencoded; charset=utf-8',
          },
          body: {'q': clean},
        )
        .timeout(const Duration(seconds: 15));

    if (resp.statusCode != 200) {
      throw Exception('Google Translate HTTP ${resp.statusCode}');
    }
    final parsed = parseGoogleGtxResponse(resp.body);
    return parsed.isEmpty ? clean : parsed;
  }


  Future<String> _callGeminiText({
    required String apiKey,
    required String model,
    required String baseUrl,
    required String systemPrompt,
    required String userPrompt,
    required double temperature,
  }) async {
    final body = jsonEncode({
      'systemInstruction': {
        'parts': [
          {'text': systemPrompt},
        ],
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': userPrompt},
          ],
        },
      ],
      'generationConfig': {
        'temperature': temperature,
        'maxOutputTokens': 8192,
      },
    });
    final uri = Uri.parse('$baseUrl/models/$model:generateContent');
    final resp = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': apiKey,
          },
          body: body,
        )
        .timeout(const Duration(seconds: 45));

    return _parseGeminiTextResponse(resp);
  }

  Future<String> _callGeminiVision(
    _VisionEndpoint endpoint,
    String mimeType,
    String base64Data,
    String prompt,
  ) async {
    final body = jsonEncode({
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': prompt},
            {
              'inlineData': {
                'mimeType': mimeType,
                'data': base64Data,
              },
            },
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.2,
        'maxOutputTokens': 4096,
      },
    });
    final baseUrl = normalizeGeminiBaseUrl(endpoint.baseUrl);
    final uri = Uri.parse('$baseUrl/models/${endpoint.model}:generateContent');
    final resp = await _client
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': endpoint.apiKey,
          },
          body: body,
        )
        .timeout(const Duration(seconds: 45));

    return _parseGeminiTextResponse(resp);
  }

  String _parseGeminiTextResponse(http.Response resp) {
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('Gemini HTTP ${resp.statusCode}: ${_extractHttpError(resp.body)}');
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map) throw Exception('Invalid Gemini response');
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      throw Exception('Gemini returned no translation candidates');
    }
    final first = candidates.first;
    final content = first is Map ? first['content'] : null;
    final parts = content is Map ? content['parts'] : null;
    if (parts is! List) return '';
    return [
      for (final p in parts)
        if (p is Map && p['text'] is String) p['text'] as String,
    ].join('\n').trim();
  }


  Future<String> _callOpenAiText({
    required TranslationProvider provider,
    required String apiKey,
    required String model,
    required String baseUrl,
    required String systemPrompt,
    required String userPrompt,
    required double temperature,
  }) async {
    final body = jsonEncode({
      'model': model,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': userPrompt},
      ],
      'temperature': temperature,
      'stream': false,
    });
    final resp = await _client
        .post(
          Uri.parse('$baseUrl/chat/completions'),
          headers: _openAiHeaders(provider, apiKey),
          body: body,
        )
        .timeout(const Duration(seconds: 45));

    return _parseOpenAiResponse(provider, resp);
  }

  Future<String> _callOpenAiVision(
    _VisionEndpoint endpoint,
    String mimeType,
    String base64Data,
    String prompt,
  ) async {
    final baseUrl = normalizeOpenAiBaseUrl(endpoint.provider, endpoint.baseUrl);
    final body = jsonEncode({
      'model': endpoint.model,
      'messages': [
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': prompt},
            {
              'type': 'image_url',
              'image_url': {'url': 'data:$mimeType;base64,$base64Data'},
            },
          ],
        },
      ],
      'temperature': 0.2,
      'max_tokens': 4096,
      'stream': false,
    });
    final resp = await _client
        .post(
          Uri.parse('$baseUrl/chat/completions'),
          headers: _openAiHeaders(endpoint.provider, endpoint.apiKey),
          body: body,
        )
        .timeout(const Duration(seconds: 45));

    return _parseOpenAiResponse(endpoint.provider, resp);
  }

  Map<String, String> _openAiHeaders(TranslationProvider provider, String apiKey) => {
        'Content-Type': 'application/json',
        if (apiKey.trim().isNotEmpty) 'Authorization': 'Bearer ${apiKey.trim()}',
        if (provider == TranslationProvider.openRouter) ...{
          'HTTP-Referer': 'https://vysetv.cc',
          'X-Title': 'Vesper Movies AI Translation',
        },
      };

  String _parseOpenAiResponse(TranslationProvider provider, http.Response resp) {
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('${provider.label} HTTP ${resp.statusCode}: ${_extractHttpError(resp.body)}');
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map) throw Exception('Invalid JSON response from ${provider.label}');
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) {
      throw Exception('${provider.label} returned no choices');
    }
    final msg = choices.first is Map ? (choices.first as Map)['message'] : null;
    final content = msg is Map ? msg['content'] : null;
    if (content is String) return content.trim();
    if (content is List) {
      return [
        for (final item in content)
          if (item is Map && item['text'] is String) item['text'] as String,
      ].join('\n').trim();
    }
    return '';
  }

  _VisionEndpoint? _resolveVisionEndpoint() {
    final preferred = AiTranslationSettings.provider.value;
    final order = <TranslationProvider>[
      preferred,
      TranslationProvider.gemini,
      TranslationProvider.openAi,
      TranslationProvider.openRouter,
      TranslationProvider.mistral,
      TranslationProvider.nvidia,
      TranslationProvider.ollama,
    ];
    final seen = <TranslationProvider>{};
    for (final p in order) {
      if (!seen.add(p) || !p.supportsVision) continue;
      if (p == TranslationProvider.ollama && preferred != TranslationProvider.ollama) continue;
      if (!AiTranslationSettings.hasCredentialsFor(p)) continue;
      return _VisionEndpoint(
        provider: p,
        apiKey: AiTranslationSettings.apiKeyFor(p),
        model: AiTranslationSettings.modelFor(p),
        baseUrl: AiTranslationSettings.baseUrlFor(p),
      );
    }
    return null;
  }

  static String _extractHttpError(String body) {
    final clean = body.trim();
    if (clean.isEmpty) return 'Empty response';
    try {
      final decoded = jsonDecode(clean);
      if (decoded is Map) {
        final err = decoded['error'];
        if (err is Map && err['message'] != null) return '${err['message']}';
        if (err is String) return err;
        if (decoded['message'] != null) return '${decoded['message']}';
      }
    } catch (_) {}
    return clean.length > 220 ? '${clean.substring(0, 220)}…' : clean;
  }


  static List<NovelBlockItem> extractChapterBlocks(String html, {String baseSite = ''}) {
    final clean = html.trim();
    if (clean.isEmpty) return const [];
    final doc = html_parser.parse(clean);
    final root = doc.body;
    if (root == null) return const [];

    final blocks = <NovelBlockItem>[];
    final inlineBuf = StringBuffer();

    void flushInline() {
      final txt = inlineBuf.toString().replaceAll(RegExp(r'[ \t]+\n|\n[ \t]+'), '\n').trim();
      inlineBuf.clear();
      if (txt.isNotEmpty) {
        blocks.add(NovelBlockItem(kind: NovelBlockKind.paragraph, text: txt));
      }
    }

    String extractInlineText(dom.Node node) {
      if (node is dom.Text) return node.text.replaceAll(RegExp(r'\s+'), ' ');
      if (node is! dom.Element) return '';
      final tag = node.localName?.toLowerCase() ?? '';
      if (tag == 'script' || tag == 'style' || tag == 'noscript') return '';
      if (tag == 'br') return '\n';
      return [for (final c in node.nodes) extractInlineText(c)].join();
    }

    void visit(dom.Node node) {
      if (node is dom.Text) {
        final t = node.text.replaceAll(RegExp(r'\s+'), ' ');
        if (t.trim().isNotEmpty || inlineBuf.isNotEmpty) {
          inlineBuf.write(t);
        }
        return;
      }
      if (node is! dom.Element) return;
      final tag = node.localName?.toLowerCase() ?? '';
      if (tag == 'script' || tag == 'style' || tag == 'noscript') return;

      if (tag == 'img') {
        flushInline();
        final rawSrc = (node.attributes['src'] ?? node.attributes['data-src'] ?? '').trim();
        if (rawSrc.isNotEmpty) {
          final resolved = baseSite.isNotEmpty ? (Uri.tryParse(baseSite)?.resolve(rawSrc).toString() ?? rawSrc) : rawSrc;
          blocks.add(NovelBlockItem(kind: NovelBlockKind.image, imageUrl: resolved));
        }
        return;
      }

      if (tag == 'hr') {
        flushInline();
        blocks.add(const NovelBlockItem(kind: NovelBlockKind.divider));
        return;
      }

      if (tag == 'h1' || tag == 'h2' || tag == 'h3' || tag == 'h4' || tag == 'h5' || tag == 'h6') {
        flushInline();
        final t = extractInlineText(node).trim();
        if (t.isNotEmpty) {
          final kind = tag == 'h1'
              ? NovelBlockKind.heading1
              : (tag == 'h2' ? NovelBlockKind.heading2 : NovelBlockKind.heading3);
          blocks.add(NovelBlockItem(kind: kind, text: t));
        }
        return;
      }

      if (tag == 'blockquote') {
        flushInline();
        final q = extractInlineText(node).trim();
        if (q.isNotEmpty) blocks.add(NovelBlockItem(kind: NovelBlockKind.quote, text: q));
        return;
      }

      if (tag == 'pre') {
        flushInline();
        final code = node.text.trimRight();
        if (code.isNotEmpty) blocks.add(NovelBlockItem(kind: NovelBlockKind.code, text: code));
        return;
      }

      if (tag == 'ul' || tag == 'ol') {
        flushInline();
        var num = 1;
        for (final li in node.children.where((c) => c.localName?.toLowerCase() == 'li')) {
          final txt = extractInlineText(li).trim();
          if (txt.isEmpty) continue;
          final prefix = tag == 'ol' ? '${num++}. ' : '• ';
          blocks.add(NovelBlockItem(kind: NovelBlockKind.listItem, text: '$prefix$txt'));
        }
        return;
      }

      if (tag == 'p' || tag == 'div' || tag == 'section' || tag == 'article') {
        const containerTags = {'p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'blockquote', 'pre', 'ul', 'ol', 'hr', 'img'};
        final hasNested = node.children.any((c) => containerTags.contains(c.localName?.toLowerCase()));
        if (hasNested) {
          flushInline();
          for (final child in node.nodes) {
            visit(child);
          }
          flushInline();
        } else {
          flushInline();
          final txt = extractInlineText(node).trim();
          if (txt.isNotEmpty) {
            blocks.add(NovelBlockItem(kind: NovelBlockKind.paragraph, text: txt));
          }
        }
        return;
      }

      inlineBuf.write(extractInlineText(node));
    }

    for (final child in root.nodes) {
      visit(child);
    }
    flushInline();

    if (blocks.isEmpty && clean.isNotEmpty) {
      final fallback = clean.replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (fallback.isNotEmpty) {
        blocks.add(NovelBlockItem(kind: NovelBlockKind.paragraph, text: fallback));
      }
    }
    return blocks;
  }

  static String buildNovelSystemPrompt({
    required String targetLanguage,
    String? sourceLanguage,
    required TranslationStylePreset style,
    List<GlossaryEntry> glossary = const [],
    String customPrompt = '',
  }) {
    final buf = StringBuffer()
      ..writeln('You are an expert literary translator specializing in light novels and web fiction.')
      ..writeln(
        sourceLanguage == null || sourceLanguage.isEmpty
            ? 'Translate each numbered XML segment accurately and naturally into $targetLanguage.'
            : 'Translate each numbered XML segment from $sourceLanguage accurately and naturally into $targetLanguage.',
      )
      ..writeln(style.directive)
      ..writeln('Preserve tone, paragraph breaks, emphasis, and dialogue formatting.')
      ..writeln('CRITICAL OUTPUT FORMAT: Return ONLY the translated segments inside matching `<p i="N">...</p>` tags using the exact same `i` indices. Do not add commentary or markdown fences.');

    if (glossary.isNotEmpty) {
      buf.writeln('GLOSSARY (always translate these terms consistently):');
      for (final g in glossary.take(60)) {
        buf.writeln('- ${g.source} => ${g.target}');
      }
    }
    if (customPrompt.trim().isNotEmpty) {
      buf.writeln('USER INSTRUCTIONS: ${customPrompt.trim()}');
    }
    return buf.toString().trim();
  }

  static String buildXmlPromptBatch(List<String> segments) {
    final buf = StringBuffer();
    for (var i = 0; i < segments.length; i++) {
      final escaped = segments[i]
          .replaceAll('&', '&amp;')
          .replaceAll('<', '&lt;')
          .replaceAll('>', '&gt;');
      buf.writeln('<p i="$i">$escaped</p>');
    }
    return buf.toString().trim();
  }

  static List<String?> parseXmlSegmentBatch(String rawResponse, int expectedCount) {
    if (expectedCount <= 0) return const [];
    final cleaned = stripCodeFences(rawResponse);
    final out = List<String?>.filled(expectedCount, null);

    final tagRegex = RegExp(
      r'''<\s*([a-z][\w:-]*)\b(?=[^>]*\bi\s*=\s*['"]?(\d+)['"]?)[^>]*>([\s\S]*?)</\s*\1\s*>''',
      caseSensitive: false,
    );
    for (final m in tagRegex.allMatches(cleaned)) {
      final idx = int.tryParse(m.group(2) ?? '');
      if (idx == null || idx < 0 || idx >= expectedCount) continue;
      out[idx] = _unescapeBasicXml((m.group(3) ?? '').trim());
    }

    final startRegex = RegExp(
      r'''<\s*[a-z][\w:-]*\b(?=[^>]*\bi\s*=\s*['"]?(\d+)['"]?)[^>]*>''',
      caseSensitive: false,
    );
    final starts = startRegex.allMatches(cleaned).toList();
    for (var sIdx = 0; sIdx < starts.length; sIdx++) {
      final idx = int.tryParse(starts[sIdx].group(1) ?? '');
      if (idx == null || idx < 0 || idx >= expectedCount || out[idx] != null) continue;
      final contentStart = starts[sIdx].end;
      final contentEnd = sIdx + 1 < starts.length ? starts[sIdx + 1].start : cleaned.length;
      final slice = cleaned
          .substring(contentStart, contentEnd)
          .replaceAll(RegExp(r'</\s*[a-z][\w:-]*\s*>', caseSensitive: false), '')
          .trim();
      if (slice.isNotEmpty) {
        out[idx] = _unescapeBasicXml(slice);
      }
    }
    return out;
  }

  static String parseGoogleGtxResponse(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! List || decoded.isEmpty) return '';
    final sentences = decoded.first;
    if (sentences is! List) return '';
    final buf = StringBuffer();
    for (final seg in sentences) {
      if (seg is List && seg.isNotEmpty && seg.first is String) {
        buf.write(seg.first as String);
      }
    }
    return buf.toString().trim();
  }

  static String buildMangaVisionPrompt({
    required String targetLanguage,
    List<GlossaryEntry> glossary = const [],
  }) {
    final buf = StringBuffer()
      ..writeln('You are an expert manga/manhwa/manhua typesetter and translator.')
      ..writeln(
        'Detect every speech bubble, caption box, and readable narration or important SFX in this page image, and translate each naturally into $targetLanguage.',
      )
      ..writeln(
        'Return ONLY a valid JSON array with normalized coordinates from 0 to 1000 and no markdown or commentary:',
      )
      ..writeln('[{"ymin":0,"xmin":0,"ymax":100,"xmax":100,"text":"Translated text"}]')
      ..writeln('If there is no readable text on the page, return [].');

    if (glossary.isNotEmpty) {
      buf.writeln('Glossary terms to preserve:');
      for (final g in glossary.take(30)) {
        buf.writeln('- ${g.source} => ${g.target}');
      }
    }
    return buf.toString().trim();
  }

  static List<MangaTranslatedRegion> parseMangaVisionRegions(String rawText) {
    if (rawText.trim().isEmpty) return const [];
    final payload = _extractJsonPayloadSubstring(rawText);
    try {
      final decoded = jsonDecode(payload);
      final List<dynamic> list;
      if (decoded is List) {
        list = decoded;
      } else if (decoded is Map) {
        final inner = decoded['regions'] ?? decoded['bubbles'] ?? decoded['items'] ?? decoded['translations'];
        if (inner is! List) return const [];
        list = inner;
      } else {
        return const [];
      }

      final out = <MangaTranslatedRegion>[];
      for (final item in list) {
        if (item is! Map) continue;
        final text = '${item['text'] ?? item['translation'] ?? item['translated_text'] ?? item['translated'] ?? ''}'.trim();
        if (text.isEmpty) continue;

        int? ymin, xmin, ymax, xmax;
        final box2d = item['box_2d'];
        if (box2d is List && box2d.length >= 4) {
          ymin = _coord(box2d[0]);
          xmin = _coord(box2d[1]);
          ymax = _coord(box2d[2]);
          xmax = _coord(box2d[3]);
        } else {
          ymin = _coord(item['ymin']);
          xmin = _coord(item['xmin']);
          ymax = _coord(item['ymax']);
          xmax = _coord(item['xmax']);
        }
        if (ymin == null || xmin == null || ymax == null || xmax == null) continue;

        final cYmin = math.min(ymin, ymax).clamp(0, 960);
        final cXmin = math.min(xmin, xmax).clamp(0, 940);
        final cYmax = math.max(math.max(ymin, ymax), cYmin + 40).clamp(0, 1000);
        final cXmax = math.max(math.max(xmin, xmax), cXmin + 60).clamp(0, 1000);

        out.add(MangaTranslatedRegion(
          ymin: cYmin,
          xmin: cXmin,
          ymax: cYmax,
          xmax: cXmax,
          text: text,
        ));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static int? _coord(Object? v) {
    if (v is num) return v.round().clamp(0, 1000);
    if (v is String) return double.tryParse(v.trim())?.round().clamp(0, 1000);
    return null;
  }

  static String stripCodeFences(String raw) {
    final t = raw.trim();
    if (!t.startsWith('```')) return t;
    final nl = t.indexOf('\n');
    final start = nl >= 0 ? nl + 1 : 3;
    final end = t.lastIndexOf('```');
    return (end > start ? t.substring(start, end) : t.substring(start)).trim();
  }

  static String _extractJsonPayloadSubstring(String raw) {
    final cleaned = stripCodeFences(raw);
    final arrStart = cleaned.indexOf('[');
    final arrEnd = cleaned.lastIndexOf(']');
    final objStart = cleaned.indexOf('{');
    final objEnd = cleaned.lastIndexOf('}');
    if (objStart >= 0 && objStart < arrStart && objEnd > objStart) {
      return cleaned.substring(objStart, objEnd + 1);
    }
    if (arrStart >= 0 && arrEnd > arrStart) {
      return cleaned.substring(arrStart, arrEnd + 1);
    }
    if (objStart >= 0 && objEnd > objStart) {
      return cleaned.substring(objStart, objEnd + 1);
    }
    return cleaned;
  }

  static String _unescapeBasicXml(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');

  static String normalizeGeminiBaseUrl(String? raw) {
    var s = (raw ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    if (s.isEmpty) return TranslationProvider.gemini.defaultBaseUrl;
    if (!s.endsWith('/v1beta') && !s.endsWith('/v1')) {
      s = '$s/v1beta';
    }
    return s;
  }

  static String normalizeOpenAiBaseUrl(TranslationProvider provider, String? raw) {
    var s = (raw ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    if (s.isEmpty) return provider.defaultBaseUrl;
    if (s.endsWith('/chat/completions')) {
      s = s.substring(0, s.length - '/chat/completions'.length);
    }
    return s;
  }

  static String detectImageMimeType(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    return 'image/jpeg';
  }
}

class _VisionEndpoint {
  const _VisionEndpoint({
    required this.provider,
    required this.apiKey,
    required this.model,
    required this.baseUrl,
  });

  final TranslationProvider provider;
  final String apiKey;
  final String model;
  final String baseUrl;
}
