import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:vyse_tv/data/profiles/profiles.dart';
import 'package:vyse_tv/data/translation/local_llama_ffi.dart';
import 'package:vyse_tv/data/translation/local_model_manager.dart';
import 'package:vyse_tv/data/translation/translation_service.dart';
import 'package:vyse_tv/data/translation/translation_settings.dart';
import 'package:vyse_tv/models/translation/translation_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HTML chapter block extraction', () {
    test('extracts headings, paragraphs, images, quotes, lists, and ignores scripts', () {
      const html = '''
        <script>var bad = true;</script>
        <h1>Chapter 1: Awakening</h1>
        <p>First line.<br>Second line.</p>
        <blockquote>Ancient voice echoed.</blockquote>
        <ul><li>Sword</li><li>Shield</li></ul>
        <img data-src="/art/ch1.png" />
        <hr />
        <p>Final paragraph.</p>
      ''';

      final blocks = AiTranslationService.extractChapterBlocks(html, baseSite: 'https://novel.example/read/1');
      expect(blocks.map((b) => b.kind).toList(), [
        NovelBlockKind.heading1,
        NovelBlockKind.paragraph,
        NovelBlockKind.quote,
        NovelBlockKind.listItem,
        NovelBlockKind.listItem,
        NovelBlockKind.image,
        NovelBlockKind.divider,
        NovelBlockKind.paragraph,
      ]);
      expect(blocks[0].text, 'Chapter 1: Awakening');
      expect(blocks[1].text, 'First line.\nSecond line.');
      expect(blocks[5].imageUrl, 'https://novel.example/art/ch1.png');
      expect(blocks[5].isTranslatable, isFalse);
      expect(blocks[6].isTranslatable, isFalse);
    });
  });

  group('XML batch builder & parser', () {
    test('builds indexed XML and parses code-fenced + unescaped output cleanly', () {
      final batch = AiTranslationService.buildXmlPromptBatch(['A & B', '<Hero> smiled']);
      expect(batch, contains('<p i="0">A &amp; B</p>'));
      expect(batch, contains('<p i="1">&lt;Hero&gt; smiled</p>'));

      const response = '''
```xml
<p i="1">&lt;Герой&gt; улыбнулся</p>
<p i="0">А &amp; Б
```''';
      final parsed = AiTranslationService.parseXmlSegmentBatch(response, 2);
      expect(parsed[0], 'А & Б');
      expect(parsed[1], '<Герой> улыбнулся');
    });
  });

  group('Manga Vision response parser', () {
    test('parses box_2d arrays and explicit bounds with clamping', () {
      const raw = '''
```json
{
  "regions": [
    {"box_2d": [120, 80, 240, 360], "text": "Wait right there!"},
    {"ymin": -10, "xmin": 500, "ymax": 1100, "xmax": 1200, "translation": "Nani?!"}
  ]
}
```''';
      final regions = AiTranslationService.parseMangaVisionRegions(raw);
      expect(regions, hasLength(2));
      expect(regions[0].ymin, 120);
      expect(regions[0].xmin, 80);
      expect(regions[0].ymax, 240);
      expect(regions[0].xmax, 360);
      expect(regions[0].text, 'Wait right there!');
      expect(regions[1].ymin, 0);
      expect(regions[1].ymax, 1000);
      expect(regions[1].xmax, 1000);
      expect(regions[1].text, 'Nani?!');
    });
  });

  group('Google GTX & MIME helpers', () {
    test('parses Google Translate nested array JSON cleanly', () {
      final gtx = jsonEncode([
        [
          ['Hello ', 'Привет ', null, null, 1],
          ['world', 'мир', null, null, 1],
        ],
        null,
        'ru',
      ]);
      expect(AiTranslationService.parseGoogleGtxResponse(gtx), 'Hello world');
    });

    test('detects PNG, WebP, and JPEG signatures', () {
      expect(AiTranslationService.detectImageMimeType(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D])), 'image/png');
      expect(
        AiTranslationService.detectImageMimeType(Uint8List.fromList([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50])),
        'image/webp',
      );
      expect(AiTranslationService.detectImageMimeType(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])), 'image/jpeg');
    });
  });

  group('Settings, cache, profile scoping & mocked HTTP dispatch', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AiTranslationSettings.reload();
      await TranslationCache.clearAll();
    });

    test('persists preferences, glossary, and chapter/page cache + Profiles.mine coverage', () async {
      await AiTranslationSettings.setProvider(TranslationProvider.openRouter);
      await AiTranslationSettings.setTargetLanguage('ru');
      await AiTranslationSettings.setStylePreset(TranslationStylePreset.literary);
      await AiTranslationSettings.addGlossaryEntry('Mana Core', 'Ядро Маны');
      await AiTranslationSettings.setApiKey(TranslationProvider.openRouter, 'or-test-key');

      expect(AiTranslationSettings.provider.value, TranslationProvider.openRouter);
      expect(AiTranslationSettings.targetLanguage.value, 'ru');
      expect(AiTranslationSettings.glossary.value.single.target, 'Ядро Маны');
      expect(AiTranslationSettings.apiKeyFor(TranslationProvider.openRouter), 'or-test-key');

      await TranslationCache.putNovelChapter(
        'https://ch/1',
        targetLang: 'ru',
        provider: TranslationProvider.openRouter,
        translatedBlocks: ['Глава 1'],
      );
      final hit = await TranslationCache.getNovelChapter(
        'https://ch/1',
        targetLang: 'ru',
        provider: TranslationProvider.openRouter,
      );
      expect(hit, ['Глава 1']);

      expect(Profiles.mine('ai_trans.provider'), isTrue);
      expect(Profiles.mine('ai_trans.glossary'), isTrue);
    });

    test('translates novel blocks via MockClient (OpenAI-compatible) and manga vision via Gemini', () async {
      await AiTranslationSettings.setApiKey(TranslationProvider.openAi, 'sk-mock');
      await AiTranslationSettings.setApiKey(TranslationProvider.gemini, 'gem-mock');
      await AiTranslationSettings.setTargetLanguage('en');

      final mock = MockClient((req) async {
        if (req.url.path.endsWith('/chat/completions')) {
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': '<p i="0">The hero drew his blade.</p>'},
                },
              ],
            }),
            200,
          );
        }
        if (req.url.path.contains(':generateContent')) {
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': '[{"ymin":50,"xmin":60,"ymax":200,"xmax":350,"text":"Look out!"}]'},
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final svc = AiTranslationService(client: mock);
      final novelOut = await svc.translateBatch(
        const ['勇者は剣を抜いた。'],
        provider: TranslationProvider.openAi,
        targetLang: 'en',
      );
      expect(novelOut, ['The hero drew his blade.']);

      await AiTranslationSettings.setProvider(TranslationProvider.gemini);
      final mangaRes = await svc.translateMangaPage(
        pageUrl: 'https://img.example/page1.png',
        imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]),
      );
      expect(mangaRes, isA<MangaPageTranslationSuccess>());
      final regions = (mangaRes as MangaPageTranslationSuccess).regions;
      expect(regions.single.text, 'Look out!');
    });

    test('offline GGUF provider & LocalModelManager catalog/path dispatch cleanly', () async {
      final tmp = await Directory.systemTemp.createTemp('vysetv_gguf_test_');
      addTearDown(() async {
        LocalLlamaEngine.debugGenerateOverride = null;
        LocalModelManager.instance.setDebugDirectory(null);
        await tmp.delete(recursive: true);
      });

      LocalModelManager.instance.setDebugDirectory(tmp);
      final dir = await LocalModelManager.instance.modelsDirectory();
      final dummyGguf = File('${dir.path}${Platform.pathSeparator}${kRecommendedGgufModels.first.filename}');
      await dummyGguf.writeAsBytes(List.filled(1024 * 1024 + 64, 0));

      await LocalModelManager.instance.refresh();
      expect(LocalModelManager.instance.downloadedPaths.value[kRecommendedGgufModels.first.id], dummyGguf.path);
      expect(LocalModelManager.instance.activePath.value, dummyGguf.path);

      String? capturedPath;
      LocalLlamaEngine.debugGenerateOverride = ({
        required modelPath,
        required systemPrompt,
        required userPrompt,
        required temperature,
        required maxTokens,
      }) async {
        capturedPath = modelPath;
        return '<p i="0">Offline neural translation works!</p>';
      };

      await AiTranslationSettings.setProvider(TranslationProvider.localGguf);
      final out = await AiTranslationService().translateBatch(
        const ['ローカル翻訳テスト'],
        provider: TranslationProvider.localGguf,
        targetLang: 'en',
      );
      expect(capturedPath, dummyGguf.path);
      expect(out, ['Offline neural translation works!']);
    });
  });

  group('Live Google Translate integration', () {
    final runLive = Platform.environment['VYSETV_LIVE_TRANSLATE'] == '1';

    test('translates Japanese and Russian lines via free GTX endpoint', () async {
      final prev = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        SharedPreferences.setMockInitialValues({});
        await AiTranslationSettings.reload();
        final out = await AiTranslationService().translateBatch(
          const ['こんにちは世界', 'Доброе утро'],
          provider: TranslationProvider.google,
          targetLang: 'en',
        );
        expect(out, hasLength(2));
        expect(out[0].toLowerCase(), contains('hello'));
        expect(out[1].toLowerCase(), contains('good morning'));
      } finally {
        HttpOverrides.global = prev;
      }
    }, skip: !runLive);
  });
}
