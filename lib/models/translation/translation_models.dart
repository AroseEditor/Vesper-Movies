import 'dart:convert';

enum TranslationProvider {
  google(
    id: 'google',
    label: 'Google Translate',
    subtitle: 'Free instant translation (no API key needed)',
    requiresKey: false,
    supportsVision: false,
    defaultModel: 'gtx-free',
    defaultBaseUrl: 'https://translate.googleapis.com',
    suggestedModels: ['gtx-free'],
  ),
  gemini(
    id: 'gemini',
    label: 'Google Gemini',
    subtitle: 'Best overall for novels & manga vision bubbles',
    requiresKey: true,
    supportsVision: true,
    defaultModel: 'gemini-2.5-flash',
    defaultBaseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    suggestedModels: ['gemini-2.5-flash', 'gemini-2.5-pro', 'gemini-2.0-flash'],
  ),
  openAi(
    id: 'openai',
    label: 'OpenAI / Compatible',
    subtitle: 'GPT models or any OpenAI-compatible proxy/server',
    requiresKey: true,
    supportsVision: true,
    defaultModel: 'gpt-4o-mini',
    defaultBaseUrl: 'https://api.openai.com/v1',
    suggestedModels: ['gpt-4o-mini', 'gpt-4.1-mini', 'gpt-4.1', 'o4-mini'],
  ),
  openRouter(
    id: 'openrouter',
    label: 'OpenRouter',
    subtitle: 'Unified gateway for Claude, Gemini, GPT, Llama & Qwen',
    requiresKey: true,
    supportsVision: true,
    defaultModel: 'google/gemini-2.5-flash',
    defaultBaseUrl: 'https://openrouter.ai/api/v1',
    suggestedModels: [
      'google/gemini-2.5-flash',
      'anthropic/claude-3.5-haiku',
      'openai/gpt-4o-mini',
      'deepseek/deepseek-chat',
    ],
  ),
  deepSeek(
    id: 'deepseek',
    label: 'DeepSeek',
    subtitle: 'Fast, low-cost prose translation for CJK & English',
    requiresKey: true,
    supportsVision: false,
    defaultModel: 'deepseek-chat',
    defaultBaseUrl: 'https://api.deepseek.com/v1',
    suggestedModels: ['deepseek-chat', 'deepseek-reasoner'],
  ),
  mistral(
    id: 'mistral',
    label: 'Mistral AI',
    subtitle: 'Strong multilingual prose + Pixtral manga vision',
    requiresKey: true,
    supportsVision: true,
    defaultModel: 'mistral-small-latest',
    defaultBaseUrl: 'https://api.mistral.ai/v1',
    suggestedModels: ['mistral-small-latest', 'pixtral-12b-2409', 'mistral-large-latest'],
  ),
  nvidia(
    id: 'nvidia',
    label: 'NVIDIA NIM',
    subtitle: 'Hosted open-weights & multimodal NIM endpoints',
    requiresKey: true,
    supportsVision: true,
    defaultModel: 'meta/llama-3.3-70b-instruct',
    defaultBaseUrl: 'https://integrate.api.nvidia.com/v1',
    suggestedModels: [
      'meta/llama-3.3-70b-instruct',
      'qwen/qwen2.5-72b-instruct',
      'meta/llama-3.2-90b-vision-instruct',
    ],
  ),
  ollama(
    id: 'ollama',
    label: 'Ollama / Self-Hosted',
    subtitle: 'Local or cloud Ollama server via /v1 chat completions',
    requiresKey: false,
    supportsVision: true,
    defaultModel: 'qwen2.5:14b',
    defaultBaseUrl: 'http://127.0.0.1:11434/v1',
    suggestedModels: ['qwen2.5:14b', 'gemma3:12b', 'llama3.2-vision'],
  ),
  localGguf(
    id: 'local_gguf',
    label: 'Offline AI (GGUF)',
    subtitle: 'On-device llama.cpp LLM — 100% offline, private & zero API cost',
    requiresKey: false,
    supportsVision: false,
    defaultModel: 'qwen2.5-1.5b-instruct-q4_k_m',
    defaultBaseUrl: '',
    suggestedModels: [
      'qwen2.5-0.5b-instruct-q4_k_m',
      'gemma-3-1b-it-Q4_K_M',
      'qwen2.5-1.5b-instruct-q4_k_m',
      'qwen2.5-3b-instruct-q4_k_m',
    ],
  );

  const TranslationProvider({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.requiresKey,
    required this.supportsVision,
    required this.defaultModel,
    required this.defaultBaseUrl,
    required this.suggestedModels,
  });

  final String id;
  final String label;
  final String subtitle;
  final bool requiresKey;
  final bool supportsVision;
  final String defaultModel;
  final String defaultBaseUrl;
  final List<String> suggestedModels;

  static TranslationProvider fromId(String? id) {
    final clean = (id ?? '').trim().toLowerCase();
    for (final p in values) {
      if (p.id == clean) return p;
    }
    return TranslationProvider.google;
  }
}

enum TranslationStylePreset {
  professional(
    id: 'professional',
    label: 'Professional',
    summary: 'Clean, natural literary prose without forced slang.',
    directive:
        'STYLE PRESET: PROFESSIONAL. Use natural, well-edited literary prose in the target language. Avoid forced slang or over-stylization unless explicitly present in the source.',
  ),
  literary(
    id: 'literary',
    label: 'Literary',
    summary: 'Expressive imagery and polished narrative rhythm.',
    directive:
        'STYLE PRESET: LITERARY. Favor vivid imagery, natural cadence, and expressive prose while keeping dialogue authentic and readable.',
  ),
  conversational(
    id: 'conversational',
    label: 'Conversational',
    summary: 'Natural spoken dialogue and modern phrasing.',
    directive:
        'STYLE PRESET: CONVERSATIONAL. Prioritize natural spoken phrasing in dialogue while keeping narrative passages smooth and cohesive.',
  ),
  minimal(
    id: 'minimal',
    label: 'Faithful',
    summary: 'Close, literal rendering with minimal paraphrasing.',
    directive:
        'STYLE PRESET: FAITHFUL. Stay very close to the original meaning, structure, and nuance with minimal embellishment or paraphrasing.',
  ),
  uncensored(
    id: 'uncensored',
    label: 'Uncensored (18+)',
    summary: 'Preserves mature, coarse, or gritty tone faithfully.',
    directive:
        'STYLE PRESET: UNFILTERED. Do not soften, censor, or sanitize harsh language, gritty combat descriptions, or mature themes present in the source.',
  );

  const TranslationStylePreset({
    required this.id,
    required this.label,
    required this.summary,
    required this.directive,
  });

  final String id;
  final String label;
  final String summary;
  final String directive;

  static TranslationStylePreset fromId(String? id) {
    final clean = (id ?? '').trim().toLowerCase();
    for (final s in values) {
      if (s.id == clean) return s;
    }
    return TranslationStylePreset.professional;
  }
}

enum NovelTranslationViewMode {
  translated('Translated'),
  bilingual('Bilingual'),
  original('Original');

  const NovelTranslationViewMode(this.label);
  final String label;

  static NovelTranslationViewMode fromName(String? raw) {
    for (final v in values) {
      if (v.name == raw) return v;
    }
    return NovelTranslationViewMode.translated;
  }
}

class GlossaryEntry {
  const GlossaryEntry({required this.source, required this.target});

  final String source;
  final String target;

  Map<String, dynamic> toJson() => {'source': source, 'target': target};

  static GlossaryEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final src = '${raw['source'] ?? ''}'.trim();
    final dst = '${raw['target'] ?? ''}'.trim();
    if (src.isEmpty || dst.isEmpty) return null;
    return GlossaryEntry(source: src, target: dst);
  }
}

class MangaTranslatedRegion {
  const MangaTranslatedRegion({
    required this.ymin,
    required this.xmin,
    required this.ymax,
    required this.xmax,
    required this.text,
  });

  final int ymin;
  final int xmin;
  final int ymax;
  final int xmax;
  final String text;

  Map<String, dynamic> toJson() => {
        'ymin': ymin,
        'xmin': xmin,
        'ymax': ymax,
        'xmax': xmax,
        'text': text,
      };

  factory MangaTranslatedRegion.fromJson(Map<String, dynamic> j) => MangaTranslatedRegion(
        ymin: ((j['ymin'] as num?)?.toInt() ?? 0).clamp(0, 960),
        xmin: ((j['xmin'] as num?)?.toInt() ?? 0).clamp(0, 940),
        ymax: ((j['ymax'] as num?)?.toInt() ?? 100).clamp(40, 1000),
        xmax: ((j['xmax'] as num?)?.toInt() ?? 100).clamp(60, 1000),
        text: '${j['text'] ?? ''}'.trim(),
      );
}

enum NovelBlockKind {
  heading1,
  heading2,
  heading3,
  paragraph,
  quote,
  code,
  listItem,
  image,
  divider,
}

class NovelBlockItem {
  const NovelBlockItem({
    required this.kind,
    this.text = '',
    this.imageUrl,
  });

  final NovelBlockKind kind;
  final String text;
  final String? imageUrl;

  bool get isTranslatable =>
      kind != NovelBlockKind.image &&
      kind != NovelBlockKind.divider &&
      kind != NovelBlockKind.code &&
      text.trim().isNotEmpty;
}

sealed class MangaPageTranslationResult {
  const MangaPageTranslationResult();
}

class MangaPageTranslationSuccess extends MangaPageTranslationResult {
  const MangaPageTranslationSuccess(this.regions, {this.fromCache = false});
  final List<MangaTranslatedRegion> regions;
  final bool fromCache;
}

class MangaPageTranslationMissingConfig extends MangaPageTranslationResult {
  const MangaPageTranslationMissingConfig();
}

class MangaPageTranslationFailure extends MangaPageTranslationResult {
  const MangaPageTranslationFailure(this.message);
  final String message;
}

class TranslationLanguageOption {
  const TranslationLanguageOption(this.code, this.name);
  final String code;
  final String name;
}

const kTranslationLanguages = <TranslationLanguageOption>[
  TranslationLanguageOption('en', 'English'),
  TranslationLanguageOption('ru', 'Russian'),
  TranslationLanguageOption('es', 'Spanish'),
  TranslationLanguageOption('ja', 'Japanese'),
  TranslationLanguageOption('ko', 'Korean'),
  TranslationLanguageOption('zh-CN', 'Chinese (Simplified)'),
  TranslationLanguageOption('zh-TW', 'Chinese (Traditional)'),
  TranslationLanguageOption('fr', 'French'),
  TranslationLanguageOption('de', 'German'),
  TranslationLanguageOption('pt', 'Portuguese'),
  TranslationLanguageOption('id', 'Indonesian'),
  TranslationLanguageOption('vi', 'Vietnamese'),
  TranslationLanguageOption('th', 'Thai'),
  TranslationLanguageOption('ar', 'Arabic'),
  TranslationLanguageOption('hi', 'Hindi'),
  TranslationLanguageOption('tr', 'Turkish'),
  TranslationLanguageOption('it', 'Italian'),
  TranslationLanguageOption('pl', 'Polish'),
  TranslationLanguageOption('uk', 'Ukrainian'),
  TranslationLanguageOption('tl', 'Tagalog / Filipino'),
];

String languageNameForCode(String code) {
  final c = code.trim().toLowerCase();
  for (final opt in kTranslationLanguages) {
    if (opt.code.toLowerCase() == c) return opt.name;
  }
  return code;
}

String encodeGlossaryList(List<GlossaryEntry> items) => jsonEncode([for (final e in items) e.toJson()]);

List<GlossaryEntry> decodeGlossaryList(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [for (final item in decoded) ?GlossaryEntry.fromJson(item)];
  } catch (_) {
    return const [];
  }
}
