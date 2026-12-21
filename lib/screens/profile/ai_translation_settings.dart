part of 'profile_page.dart';


class _AiTranslationTab extends StatefulWidget {
  const _AiTranslationTab();

  @override
  State<_AiTranslationTab> createState() => _AiTranslationTabState();
}

class _AiTranslationTabState extends State<_AiTranslationTab> {
  final _keyCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _promptCtrl = TextEditingController();
  final _ggufPathCtrl = TextEditingController();

  bool _showKey = false;
  bool _testing = false;
  String? _statusMsg;
  bool _statusOk = true;

  @override
  void initState() {
    super.initState();
    _syncControllers();
    unawaited(LocalModelManager.instance.refresh().then((_) {
      if (mounted) {
        _ggufPathCtrl.text = LocalModelManager.instance.activePath.value;
      }
    }));
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _modelCtrl.dispose();
    _urlCtrl.dispose();
    _promptCtrl.dispose();
    _ggufPathCtrl.dispose();
    super.dispose();
  }

  void _syncControllers() {
    final p = AiTranslationSettings.provider.value;
    _keyCtrl.text = AiTranslationSettings.apiKeyFor(p);
    _modelCtrl.text = AiTranslationSettings.modelFor(p);
    _urlCtrl.text = AiTranslationSettings.baseUrlFor(p);
    _promptCtrl.text = AiTranslationSettings.customPrompt.value;
    _ggufPathCtrl.text = LocalModelManager.instance.activePath.value;
    _statusMsg = null;
  }

  Future<void> _selectProvider(TranslationProvider p) async {
    await AiTranslationSettings.setProvider(p);
    if (!mounted) return;
    setState(_syncControllers);
  }

  Future<void> _saveProviderConfig() async {
    final p = AiTranslationSettings.provider.value;
    await Future.wait([
      AiTranslationSettings.setApiKey(p, _keyCtrl.text),
      AiTranslationSettings.setModel(p, _modelCtrl.text),
      AiTranslationSettings.setBaseUrl(p, _urlCtrl.text),
    ]);
    if (!mounted) return;
    setState(() {
      _statusOk = true;
      _statusMsg = '${p.label} settings saved.';
    });
  }

  Future<void> _runTest() async {
    final p = AiTranslationSettings.provider.value;
    if (_testing) return;
    setState(() {
      _testing = true;
      _statusMsg = null;
    });
    try {
      await _saveProviderConfig();
      final out = await AiTranslationService.instance.testConnection(
        provider: p,
        apiKey: _keyCtrl.text,
        model: _modelCtrl.text,
        baseUrl: _urlCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        _statusOk = true;
        _statusMsg = 'Connected (${p.label}): "Hello world" → "$out"';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusOk = false;
        _statusMsg = '$e'.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _addGlossaryDialog() async {
    final srcCtrl = TextEditingController();
    final dstCtrl = TextEditingController();
    final added = await showDialog<GlossaryEntry>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: const Text('Add a term', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 360,
          child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: srcCtrl,
              decoration: const InputDecoration(labelText: 'Term or name', hintText: '鬼滅の刃, Sung Jin-Woo'),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: dstCtrl,
              decoration: const InputDecoration(labelText: 'Always translated as', hintText: 'Demon Slayer'),
            ),
          ],
        ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final s = srcCtrl.text.trim();
              final d = dstCtrl.text.trim();
              if (s.isEmpty || d.isEmpty) return;
              Navigator.of(ctx).pop(GlossaryEntry(source: s, target: d));
            },
            child: const Text('Add', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    srcCtrl.dispose();
    dstCtrl.dispose();
    if (added != null) {
      await AiTranslationSettings.addGlossaryEntry(added.source, added.target);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        AiTranslationSettings.provider,
        AiTranslationSettings.targetLanguage,
        AiTranslationSettings.sourceLanguage,
        AiTranslationSettings.stylePreset,
        AiTranslationSettings.novelViewMode,
        AiTranslationSettings.autoTranslateNovels,
        AiTranslationSettings.showMangaOverlay,
        AiTranslationSettings.glossary,
        AiTranslationSettings.temperature,
        AiTranslationSettings.configRevision,
      ]),
      builder: (context, _) {
        final active = AiTranslationSettings.provider.value;
        final gloss = AiTranslationSettings.glossary.value;
        final keyed = active != TranslationProvider.google && active != TranslationProvider.localGguf;
        final target = kTranslationLanguages.any((l) => l.code == AiTranslationSettings.targetLanguage.value) ? AiTranslationSettings.targetLanguage.value : 'en';
        final temperature = AiTranslationSettings.temperature.value.clamp(0.0, 1.0);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Section(
              title: 'Engine',
              subtitle: 'Google Translate is free and needs no key. Gemini, OpenAI, OpenRouter, DeepSeek, Mistral, NVIDIA or your own Ollama read whole chapters in context, and those marked Vision read manga speech bubbles.',
              children: [
                _Row(
                  title: active.label,
                  subtitle: active.subtitle,
                  below: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in TranslationProvider.values)
                        _fitChip(FilterChipPill(label: p.supportsVision ? '${p.label} · Vision' : p.label, selected: p == active, onTap: () => _selectProvider(p))),
                    ],
                  ),
                ),
                if (active == TranslationProvider.localGguf)
                  _Row(
                    title: 'Model on this device',
                    below: _OfflineGgufSection(
                      pathCtrl: _ggufPathCtrl,
                      onStatus: (ok, msg) => setState(() {
                        _statusOk = ok;
                        _statusMsg = msg;
                      }),
                    ),
                  )
                else if (keyed) ...[
                  _Row(
                    title: active.requiresKey ? 'API key' : 'API key (if it needs one)',
                    subtitle: 'Kept in this device\'s keychain',
                    below: Row(children: [
                      Expanded(
                        child: TextField(
                          controller: _keyCtrl,
                          obscureText: !_showKey,
                          autocorrect: false,
                          enableSuggestions: false,
                          cursorColor: VesperColors.accent,
                          decoration: InputDecoration(hintText: 'Paste the key', hintStyle: TextStyle(color: VesperColors.textFaint)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _SmallButton(label: _showKey ? 'Hide' : 'Show', onTap: () => setState(() => _showKey = !_showKey)),
                    ]),
                  ),
                  _Row(
                    title: 'Model',
                    subtitle: 'Left empty: ${active.defaultModel}',
                    below: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      TextField(
                        controller: _modelCtrl,
                        autocorrect: false,
                        cursorColor: VesperColors.accent,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(hintText: active.defaultModel, hintStyle: TextStyle(color: VesperColors.textFaint)),
                      ),
                      if (active.suggestedModels.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final m in active.suggestedModels)
                              _fitChip(FilterChipPill(label: m, selected: _modelCtrl.text == m, onTap: () => setState(() => _modelCtrl.text = m))),
                          ],
                        ),
                      ],
                    ]),
                  ),
                  _Row(
                    title: 'Address',
                    subtitle: 'Where its API answers',
                    below: Row(children: [
                      Expanded(
                        child: TextField(
                          controller: _urlCtrl,
                          autocorrect: false,
                          keyboardType: TextInputType.url,
                          cursorColor: VesperColors.accent,
                          decoration: InputDecoration(hintText: active.defaultBaseUrl, hintStyle: TextStyle(color: VesperColors.textFaint)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _SmallButton(label: 'Default', onTap: () => setState(() => _urlCtrl.text = active.defaultBaseUrl)),
                    ]),
                  ),
                ],
                _Row(
                  title: 'Try it',
                  subtitleWidget: _statusMsg == null
                      ? null
                      : Text(
                          _statusMsg!,
                          style: TextStyle(fontSize: 13, height: 1.35, fontWeight: FontWeight.w600, color: _statusOk ? const Color(0xFF4BE39E) : _danger),
                        ),
                  subtitle: 'Translates "Hello world" with these settings',
                  below: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      _SmallButton(
                        label: _testing ? 'Testing…' : 'Test',
                        icon: Icons.network_check_rounded,
                        primary: true,
                        onTap: () {
                          if (!_testing) _runTest();
                        },
                      ),
                      if (keyed) _SmallButton(label: 'Save', icon: Icons.save_outlined, onTap: _saveProviderConfig),
                    ],
                  ),
                ),
              ],
            ),
            _Section(
              title: 'Languages and style',
              subtitle: 'For novel chapters, a paragraph you hold, manga speech bubbles and synopses.',
              children: [
                _Row(
                  title: 'Translate into',
                  trailing: _PickMenu<String>(
                    value: target,
                    options: [for (final l in kTranslationLanguages) l.code],
                    label: languageNameForCode,
                    onChanged: AiTranslationSettings.setTargetLanguage,
                  ),
                ),
                _Row(
                  title: 'Translate from',
                  subtitle: 'Auto: worked out for each chapter',
                  trailing: _PickMenu<String>(
                    value: AiTranslationSettings.sourceLanguage.value,
                    options: ['auto', for (final l in kTranslationLanguages) l.code],
                    label: (c) => c == 'auto' ? 'Auto' : languageNameForCode(c),
                    onChanged: AiTranslationSettings.setSourceLanguage,
                  ),
                ),
                _Row(
                  title: 'Writing style',
                  subtitle: AiTranslationSettings.stylePreset.value.summary,
                  below: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final s in TranslationStylePreset.values)
                        FilterChipPill(label: s.label, selected: s == AiTranslationSettings.stylePreset.value, onTap: () => AiTranslationSettings.setStylePreset(s)),
                    ],
                  ),
                ),
                _Row(
                  title: 'Creativity',
                  subtitle: 'Lower keeps close to the original; higher reads more freely',
                  trailing: DpadRail(
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      _SmallButton(label: '−', onTap: () => AiTranslationSettings.setTemperature(((temperature - .05) * 20).roundToDouble() / 20)),
                      SizedBox(
                        width: 58,
                        child: Text(temperature.toStringAsFixed(2), textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                      ),
                      _SmallButton(label: '+', onTap: () => AiTranslationSettings.setTemperature(((temperature + .05) * 20).roundToDouble() / 20)),
                    ]),
                  ),
                ),
                _Row(
                  title: 'Your own instructions',
                  subtitle: 'Added to every translation, if you like',
                  below: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    TextField(
                      controller: _promptCtrl,
                      maxLines: 3,
                      cursorColor: VesperColors.accent,
                      decoration: InputDecoration(hintText: 'Keep honorifics (-san, -sama). Use metric units.', hintStyle: TextStyle(color: VesperColors.textFaint)),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _SmallButton(
                        label: 'Save',
                        icon: Icons.check_rounded,
                        onTap: () {
                          AiTranslationSettings.setCustomPrompt(_promptCtrl.text);
                          showToast(context, const Text('Instructions saved'), icon: Icons.check_rounded);
                        },
                      ),
                    ),
                  ]),
                ),
              ],
            ),
            _Section(
              title: 'Reading',
              children: [
                _Row(
                  title: 'Translated novels show',
                  below: _Choice<NovelTranslationViewMode>(
                    value: AiTranslationSettings.novelViewMode.value,
                    options: NovelTranslationViewMode.values,
                    label: (m) => m.label,
                    onChanged: AiTranslationSettings.setNovelViewMode,
                  ),
                ),
                _Row(
                  title: 'Translate novel chapters as they open',
                  subtitle: 'Each new chapter, by itself',
                  trailing: _Switch(value: AiTranslationSettings.autoTranslateNovels.value, onChanged: AiTranslationSettings.setAutoTranslateNovels),
                ),
                _Row(
                  title: 'Translated bubbles over the manga page',
                  subtitle: 'After a page is translated',
                  trailing: _Switch(value: AiTranslationSettings.showMangaOverlay.value, onChanged: AiTranslationSettings.setShowMangaOverlay),
                ),
                _Row(
                  title: 'Clear saved translations',
                  subtitle: 'The novel chapters and manga bubbles kept on this device',
                  trailing: _SmallButton(
                    label: 'Clear',
                    onTap: () async {
                      await TranslationCache.clearAll();
                      if (context.mounted) showToast(context, const Text('Saved translations cleared'), icon: Icons.cleaning_services_rounded);
                    },
                  ),
                ),
              ],
            ),
            _Section(
              title: 'Glossary',
              subtitle: 'Names, sects and skills always translated the same way, in every chapter.',
              children: [
                _Row(
                  title: gloss.isEmpty ? 'No terms yet' : '${gloss.length} ${gloss.length == 1 ? 'term' : 'terms'}',
                  subtitle: 'Holding a paragraph in the reader can pin one too',
                  trailing: _SmallButton(label: 'Add', icon: Icons.add_rounded, onTap: _addGlossaryDialog),
                ),
                for (final g in gloss)
                  _Row(
                    title: '${g.source}  →  ${g.target}',
                    trailing: _SmallButton(label: 'Remove', icon: Icons.close_rounded, onTap: () => AiTranslationSettings.removeGlossaryEntry(g.source)),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

Widget _fitChip(Widget chip) => FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: chip);

class _PickMenu<T> extends StatelessWidget {
  const _PickMenu({required this.value, required this.options, required this.label, required this.onChanged});
  final T value;
  final List<T> options;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
    tooltip: '',
    color: VesperColors.surfaceHi,
    initialValue: value,
    onSelected: onChanged,
    itemBuilder: (_) => [for (final o in options) PopupMenuItem(value: o, height: 38, child: Text(label(o)))],
    child: Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      decoration: BoxDecoration(color: VesperColors.ink.withValues(alpha: .07), borderRadius: BorderRadius.circular(14)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label(value), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
        const SizedBox(width: 6),
        Icon(Icons.expand_more_rounded, size: 18, color: VesperColors.textDim),
      ]),
    ),
  );
}

class _OfflineGgufSection extends StatelessWidget {
  const _OfflineGgufSection({required this.pathCtrl, required this.onStatus});
  final TextEditingController pathCtrl;
  final void Function(bool ok, String msg) onStatus;

  @override
  Widget build(BuildContext context) {
    final mgr = LocalModelManager.instance;
    final runtimeOk = LocalLlamaEngine.isRuntimeAvailable;

    return ListenableBuilder(
      listenable: Listenable.merge([
        mgr.activePath,
        mgr.downloadedPaths,
        mgr.downloadingModelId,
        mgr.downloadProgress,
        mgr.downloadStatus,
      ]),
      builder: (context, _) {
        final activePath = mgr.activePath.value;
        final downloaded = mgr.downloadedPaths.value;
        final busyId = mgr.downloadingModelId.value;
        final progress = mgr.downloadProgress.value;
        final statusText = mgr.downloadStatus.value;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: (runtimeOk ? const Color(0xFF3DDC97) : _danger).withValues(alpha: .14),
                border: Border.all(color: (runtimeOk ? const Color(0xFF3DDC97) : _danger).withValues(alpha: .4)),
              ),
              child: Row(
                children: [
                  Icon(runtimeOk ? Icons.memory_rounded : Icons.warning_amber_rounded,
                      size: 16, color: runtimeOk ? const Color(0xFF3DDC97) : _danger),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      runtimeOk
                          ? 'Native llama.cpp engine loaded on-device.'
                          : 'Native libvysetv_llama runtime not found on this OS build.',
                      style: TextStyle(fontSize: 12, color: runtimeOk ? const Color(0xFF9BF6CE) : _danger),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            for (final m in kRecommendedGgufModels)
              Builder(builder: (context) {
                final savedPath = downloaded[m.id];
                final isDl = busyId == m.id;
                final isSelected = savedPath != null && activePath == savedPath;

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: VesperColors.surfaceHi.withValues(alpha: isSelected ? .95 : .6),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${m.name} · ${m.sizeLabel}', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                                const SizedBox(height: 2),
                                Text(m.summary, style: TextStyle(fontSize: 11.5, color: VesperColors.textDim)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (isDl)
                            _SmallButton(label: 'Cancel', icon: Icons.close_rounded, onTap: mgr.cancelDownload)
                          else if (savedPath != null) ...[
                            if (!isSelected)
                              _SmallButton(
                                label: 'Use',
                                onTap: () {
                                  mgr.setActiveModelPath(savedPath);
                                  pathCtrl.text = savedPath;
                                },
                              )
                            else
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  color: VesperColors.accent.withValues(alpha: .2),
                                ),
                                child: Text('Active', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: VesperColors.accent)),
                              ),
                            const SizedBox(width: 8),
                            _SmallButton(label: 'Delete', icon: Icons.delete_outline_rounded, danger: true, onTap: () => mgr.deleteModel(m)),
                          ] else
                            _SmallButton(
                              label: 'Download',
                              icon: Icons.download_rounded,
                              onTap: () async {
                                if (busyId != null) return;
                                try {
                                  await mgr.downloadModel(m);
                                  pathCtrl.text = mgr.activePath.value;
                                  onStatus(true, 'Downloaded & activated ${m.name}');
                                } catch (e) {
                                  onStatus(false, '$e');
                                }
                              },
                            ),
                        ],
                      ),
                      if (isDl) ...[
                        const SizedBox(height: 8),
                        LinearProgressIndicator(value: progress > 0 ? progress : null, minHeight: 4, borderRadius: BorderRadius.circular(999)),
                        if (statusText != null) ...[
                          const SizedBox(height: 4),
                          Text(statusText, style: TextStyle(fontSize: 11.5, color: VesperColors.textDim)),
                        ],
                      ],
                    ],
                  ),
                );
              }),
            const SizedBox(height: 6),
            TextField(
              controller: pathCtrl,
              decoration: const InputDecoration(
                labelText: 'Custom local .gguf file path',
                hintText: '/storage/emulated/0/Download/qwen2.5.gguf',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _SmallButton(
                  label: 'Use Path',
                  icon: Icons.folder_open_rounded,
                  onTap: () async {
                    await mgr.setActiveModelPath(pathCtrl.text);
                    onStatus(true, 'Custom GGUF path updated');
                  },
                ),
                _SmallButton(
                  label: 'Unload RAM',
                  icon: Icons.eject_rounded,
                  onTap: () async {
                    await LocalLlamaEngine.instance.unload();
                    onStatus(true, 'Unloaded offline model from RAM');
                  },
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
