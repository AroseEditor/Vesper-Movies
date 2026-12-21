import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/platform/apple_tv.dart';
import '../../core/platform/tizen_tv.dart' show LinuxTv;
import '../../core/theme.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/translation/translation_service.dart';
import '../../data/translation/translation_settings.dart';
import '../../dpad/dpad_navigator.dart' show DpadKeyExtension;
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_root.dart' show backBindings;
import '../../dpad/dpad_traversal.dart';
import '../../models/novel/novel.dart';
import '../../models/translation/translation_models.dart';
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart' show FilterChipPill, NetImage;
import '../profile/profile_page.dart';
import '../shell/shell.dart' show WindowBar;
import '../../core/look.dart';

class NovelReaderPage extends StatefulWidget {
  const NovelReaderPage({
    super.key,
    required this.novel,
    required this.source,
    required this.chapters,
    this.initialChapterIndex = 0,
    this.initialScrollFraction = 0.0,
    this.initialScrollOffset,
  });

  final Novel novel;
  final NovelSource source;
  final List<NovelChapter> chapters;
  final int initialChapterIndex;
  final double initialScrollFraction;
  final double? initialScrollOffset;

  @override
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage> {
  final _scroll = ScrollController();
  AppLifecycleListener? _lifecycle;
  late int _chapterIndex = widget.initialChapterIndex.clamp(0, widget.chapters.isEmpty ? 0 : widget.chapters.length - 1);
  bool _loading = true;
  String? _error;
  List<NovelBlockItem> _blocks = const [];
  List<String>? _translatedBlocks;
  NovelTranslationViewMode _viewMode = AiTranslationSettings.novelViewMode.value;
  bool _translating = false;
  int _transDone = 0;
  int _transTotal = 0;
  String? _transError;
  int _transGen = 0;
  bool _showHud = true;
  Timer? _saveDebounce;
  double _pendingRestore = 0.0;
  double? _pendingOffset;
  bool _restoringScroll = false;
  bool _autoScrolling = false;
  bool _awake = false;
  Timer? _autoTimer;
  double _lastFraction = 0.0;
  double _lastOffset = 0.0;
  double _downScrollAccum = 0.0;
  int _loadGen = 0;
  String? _translatedTitle;

  late final _picture = DpadPicture(
    debugLabel: 'novel reader',
    ownsKey: (key) =>
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  final _chaptersButton = FocusNode(debugLabel: 'chapters');

  NovelChapter get _chapter => widget.chapters[_chapterIndex];
  bool get _hasPrev => _chapterIndex > 0;
  bool get _hasNext => _chapterIndex + 1 < widget.chapters.length;

  void _syncWakelock(bool on) {
    if (on == _awake) return;
    _awake = on;
    if (LinuxTv.isTv) return;
    if (AppleTv.isTv) return unawaited(AppleTv.keepAwake(on));
    unawaited((on ? WakelockPlus.enable() : WakelockPlus.disable()).catchError((Object _) {}));
  }

  void _onSettingsChanged() => _syncWakelock(NovelReaderSettings.current.value.keepScreenAwake);

  @override
  void initState() {
    super.initState();
    _picture.attach();
    FocusManager.instance.addEarlyKeyEventHandler(_earlyKey);
    _pendingRestore = widget.initialScrollFraction.clamp(0.0, 1.0);
    _pendingOffset = widget.initialScrollOffset;
    _lastFraction = _pendingRestore;
    _lastOffset = _pendingOffset ?? 0.0;
    _scroll.addListener(_onScroll);
    NovelReaderSettings.current.addListener(_onSettingsChanged);
    _syncWakelock(NovelReaderSettings.current.value.keepScreenAwake);
    _lifecycle = AppLifecycleListener(
      onPause: () => unawaited(_persistProgressNow()),
      onHide: () => unawaited(_persistProgressNow()),
      onDetach: () => unawaited(_persistProgressNow()),
    );
    unawaited(AiTranslationSettings.reloadIfNeeded().then((_) {
      if (mounted) setState(() => _viewMode = AiTranslationSettings.novelViewMode.value);
    }));
    _loadChapter(_chapterIndex, restoreFraction: _pendingRestore, restoreOffset: _pendingOffset);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_earlyKey);
    _saveDebounce?.cancel();
    _autoTimer?.cancel();
    NovelReaderSettings.current.removeListener(_onSettingsChanged);
    _syncWakelock(false);
    _lifecycle?.dispose();
    unawaited(_persistProgressNow());
    _scroll.dispose();
    _chaptersButton.dispose();
    _picture.dispose();
    super.dispose();
  }


  void _setHud(bool show) {
    if (show == _showHud) return;
    if (!show) _picture.toPicture();
    setState(() {
      _showHud = show;
      _downScrollAccum = 0.0;
    });
  }

  void _enterControls() {
    if (!DpadPicture.dpad) return _setHud(!_showHud);
    _setHud(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showHud && _picture.onPicture) _chaptersButton.requestFocus();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  bool _okDown = false;

  KeyEventResult _earlyKey(KeyEvent e) {
    if (!mounted) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (!k.isSelectKey && !k.isContextMenuKey) return KeyEventResult.ignored;
    if (_okDown && e is! KeyDownEvent) {
      if (e is KeyUpEvent) _okDown = false;
      return KeyEventResult.handled;
    }
    if (e is! KeyDownEvent || !_picture.onPicture || !(ModalRoute.of(context)?.isCurrent ?? false)) return KeyEventResult.ignored;
    _okDown = true;
    _enterControls();
    return KeyEventResult.handled;
  }

  void _backKey() {
    if (_showHud && _picture.backToPicture()) {
      _setHud(false);
      return;
    }
    Navigator.of(context).maybePop();
  }


  void _stopAutoScroll() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (_autoScrolling && mounted) setState(() => _autoScrolling = false);
  }

  void _toggleAutoScroll() {
    if (_loading || _error != null || !_scroll.hasClients) return;
    if (_autoScrolling) {
      _stopAutoScroll();
      unawaited(_persistProgressNow());
      return;
    }
    setState(() => _autoScrolling = true);
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted || !_scroll.hasClients || _loading || _error != null) {
        _stopAutoScroll();
        return;
      }
      final pos = _scroll.position;
      if (!pos.hasContentDimensions) return;
      final next = pos.pixels + NovelReaderSettings.current.value.autoScrollSpeed * 0.016;
      if (next >= pos.maxScrollExtent) {
        _scroll.jumpTo(pos.maxScrollExtent);
        _stopAutoScroll();
        unawaited(_persistProgressNow());
        return;
      }
      _scroll.jumpTo(next);
    });
  }


  void _onScroll() {
    if (_loading || _restoringScroll || !_scroll.hasClients) return;
    final offset = _scroll.offset;
    final delta = offset - _lastOffset;
    if (delta > 0) {
      _downScrollAccum += delta;
    } else if (delta < -4) {
      _downScrollAccum = 0.0;
    }
    var hudHidden = false;
    if (!_autoScrolling && _showHud && !_picture.onControls && _downScrollAccum >= 24 && offset > 24) {
      _showHud = false;
      _downScrollAccum = 0.0;
      hudHidden = true;
    }
    final next = _currentFraction();
    final changedPct = (next - _lastFraction).abs() >= 0.005;
    _lastFraction = next;
    _lastOffset = offset;
    if ((hudHidden || changedPct) && mounted) setState(() {});
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 250), _persistProgressNow);
  }

  double _currentFraction() {
    if (!_scroll.hasClients) return _lastFraction;
    final pos = _scroll.position;
    if (!pos.hasContentDimensions) return _lastFraction;
    final max = pos.maxScrollExtent;
    if (max <= 0) return 0.0;
    return (_scroll.offset / max).clamp(0.0, 1.0);
  }

  Future<void> _persistProgressNow() async {
    if (widget.chapters.isEmpty || _loading || _error != null || _blocks.isEmpty) return;
    final hasLive = _scroll.hasClients && _scroll.position.hasContentDimensions;
    final fraction = hasLive ? _currentFraction() : _lastFraction;
    final offset = hasLive ? _scroll.offset : _lastOffset;
    _lastFraction = fraction;
    _lastOffset = offset;
    await NovelHistory.save(widget.novel, _chapterIndex, fraction, widget.chapters, scrollOffset: offset);
  }

  void _restoreScrollPosition(int gen, double fraction, double? offset) {
    if (fraction <= 0 && (offset == null || offset <= 0)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _loadGen || !_scroll.hasClients) return;
      final pos = _scroll.position;
      if (!pos.hasContentDimensions) return;
      final max = pos.maxScrollExtent;
      if (max <= 0) return;
      final target = (offset != null && offset > 0 && offset <= max && (fraction <= 0 || ((offset / max) - fraction).abs() < 0.08))
          ? offset
          : (max * fraction).clamp(0.0, max);
      _restoringScroll = true;
      _scroll.jumpTo(target);
      _lastOffset = target;
      _lastFraction = (target / max).clamp(0.0, 1.0);
      _restoringScroll = false;
    });
  }

  void _goChapter(int index) {
    if (index < 0 || index >= widget.chapters.length) return;
    _stopAutoScroll();
    _loadChapter(index);
  }

  Future<void> _loadChapter(int index, {double restoreFraction = 0.0, double? restoreOffset, bool refresh = false}) async {
    if (index < 0 || index >= widget.chapters.length) return;
    _saveDebounce?.cancel();
    final gen = ++_loadGen;
    _transGen++;
    setState(() {
      _chapterIndex = index;
      _loading = true;
      _error = null;
      _blocks = const [];
      _translatedBlocks = null;
      _translatedTitle = null;
      _translating = false;
      _transDone = 0;
      _transTotal = 0;
      _transError = null;
      _pendingRestore = restoreFraction;
      _pendingOffset = restoreOffset;
      _lastFraction = restoreFraction;
      _lastOffset = restoreOffset ?? 0.0;
      _downScrollAccum = 0.0;
    });
    if (_scroll.hasClients) {
      _restoringScroll = true;
      _scroll.jumpTo(0);
      _restoringScroll = false;
    }

    try {
      final html = await NovelPlugins.chapterHtml(widget.source, widget.chapters[index], refresh: refresh);
      if (!mounted || gen != _loadGen) return;
      final parsedBlocks = AiTranslationService.extractChapterBlocks(html, baseSite: widget.source.site);
      setState(() {
        _blocks = parsedBlocks;
        _loading = false;
      });
      await NovelHistory.save(widget.novel, index, restoreFraction, widget.chapters, scrollOffset: restoreOffset);

      _restoreScrollPosition(gen, restoreFraction, restoreOffset);

      if (index + 1 < widget.chapters.length) {
        unawaited(NovelPlugins.chapterHtml(widget.source, widget.chapters[index + 1]).catchError((Object _) => ''));
      }

      unawaited(_maybeRestoreOrAutoTranslate(gen, index, parsedBlocks));
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _error = '$e'.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
        _loading = false;
      });
    }
  }


  Future<void> _maybeRestoreOrAutoTranslate(int loadGen, int chapterIdx, List<NovelBlockItem> blocks) async {
    await AiTranslationSettings.reloadIfNeeded();
    if (!mounted || loadGen != _loadGen) return;
    final chUrl = '${widget.source.site}:${widget.chapters[chapterIdx].path}';
    final translatableCount = blocks.where((b) => b.isTranslatable).length;
    if (translatableCount == 0) return;

    final cached = await TranslationCache.getNovelChapter(
      chUrl,
      targetLang: AiTranslationSettings.targetLanguage.value,
      provider: AiTranslationSettings.provider.value,
    );
    if (!mounted || loadGen != _loadGen) return;
    if (cached != null && cached.length == translatableCount) {
      setState(() => _translatedBlocks = cached);
      _restoreScrollPosition(loadGen, _lastFraction, null);
      return;
    }
    if (AiTranslationSettings.autoTranslateNovels.value && _viewMode != NovelTranslationViewMode.original) {
      await _translateChapter();
    }
  }

  Future<void> _translateChapter({bool forceRefresh = false}) async {
    final blocks = _blocks;
    final translatableTotal = blocks.where((b) => b.isTranslatable).length;
    if (translatableTotal == 0) return;

    final gen = ++_transGen;
    setState(() {
      _translating = true;
      _transDone = 0;
      _transTotal = translatableTotal;
      _transError = null;
    });

    try {
      final results = await AiTranslationService.instance.translateNovelBlocks(
        blocks,
        chapterUrl: '${widget.source.site}:${_chapter.path}',
        forceRefresh: forceRefresh,
        onProgress: (done, total) {
          if (!mounted || gen != _transGen) return;
          setState(() {
            _transDone = done;
            _transTotal = total;
          });
        },
      );
      String? titleOut;
      try {
        titleOut = await AiTranslationService.instance.translateQuick(_chapter.name);
      } catch (_) {}
      if (!mounted || gen != _transGen) return;
      setState(() {
        _translatedBlocks = results;
        _translatedTitle = titleOut;
        if (_viewMode == NovelTranslationViewMode.original) _viewMode = NovelTranslationViewMode.translated;
        _translating = false;
      });
    } catch (e) {
      if (!mounted || gen != _transGen) return;
      final msg = '$e'.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
      setState(() {
        _translating = false;
        _transError = msg;
      });
      showToast(
        context,
        Text(msg.contains('API key') ? '$msg Tap to open AI Translation settings.' : msg),
        icon: Icons.translate_rounded,
        onTap: msg.contains('API key') ? _openAiSettings : null,
      );
    }
  }

  void _openAiSettings() => Navigator.of(context).push(ShellRoute(child: const ProfilePage(translation: true)));

  Future<void> _quickTranslate(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: VesperColors.surfaceHi,
      isScrollControlled: true,
      builder: (_) => _QuickTranslateSheet(text: clean),
    );
  }


  Future<void> _openTranslationSheet() => showModalBottomSheet<void>(
    context: context,
    backgroundColor: VesperColors.surfaceHi,
    isScrollControlled: true,
    builder: (_) => _TranslationSheet(
      viewMode: _viewMode,
      translating: _translating,
      translated: _translatedBlocks != null,
      progress: (_transDone, _transTotal),
      error: _transError,
      onViewMode: (m) {
        setState(() => _viewMode = m);
        unawaited(AiTranslationSettings.setNovelViewMode(m));
      },
      onTranslate: () => _translateChapter(forceRefresh: _translatedBlocks != null),
      onSettings: _openAiSettings,
    ),
  );

  Future<void> _openChapterSheet() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: VesperColors.surfaceHi,
      isScrollControlled: true,
      builder: (_) => _ChapterSheet(chapters: widget.chapters, current: _chapterIndex),
    );
    if (picked != null && mounted && picked != _chapterIndex) _goChapter(picked);
  }

  Future<void> _openSettingsSheet() => showModalBottomSheet<void>(
    context: context,
    backgroundColor: VesperColors.surfaceHi,
    isScrollControlled: true,
    builder: (_) => const _ReaderSettingsSheet(),
  );


  void _stepPage(double dir) {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final next = (p.pixels + dir * p.viewportDimension * 0.85).clamp(0.0, p.maxScrollExtent);
    if (NovelReaderSettings.current.value.pageTurnAnimation) {
      _scroll.animateTo(next, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    } else {
      _scroll.jumpTo(next);
    }
  }

  void _fontStep(double by) {
    final s = NovelReaderSettings.current.value;
    NovelReaderSettings.save(s.copyWith(fontSize: s.fontSize + by));
  }

  Map<ShortcutActivator, VoidCallback> _bindings(NovelReaderSettings s) => {
    ...backBindings(_backKey),
    const SingleActivator(LogicalKeyboardKey.pageDown): () => _stepPage(1),
    const SingleActivator(LogicalKeyboardKey.pageUp): () => _stepPage(-1),
    if (_picture.onPicture) ...{
      const SingleActivator(LogicalKeyboardKey.arrowDown): () => _stepPage(1),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () => _stepPage(-1),
      const SingleActivator(LogicalKeyboardKey.space): () => _stepPage(1),
      const SingleActivator(LogicalKeyboardKey.arrowRight, includeRepeats: false): () => _goChapter(_chapterIndex + 1),
      const SingleActivator(LogicalKeyboardKey.arrowLeft, includeRepeats: false): () => _goChapter(_chapterIndex - 1),
      const SingleActivator(LogicalKeyboardKey.keyA, includeRepeats: false): _toggleAutoScroll,
      const SingleActivator(LogicalKeyboardKey.bracketLeft): () => _fontStep(-1),
      const SingleActivator(LogicalKeyboardKey.bracketRight): () => _fontStep(1),
      if (s.volumeKeyTurn) ...{
        const SingleActivator(LogicalKeyboardKey.audioVolumeDown): () => _stepPage(1),
        const SingleActivator(LogicalKeyboardKey.audioVolumeUp): () => _stepPage(-1),
      },
    },
  };


  @override
  Widget build(BuildContext context) => ValueListenableBuilder<NovelReaderSettings>(
    valueListenable: NovelReaderSettings.current,
    builder: (context, settings, _) => PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_persistProgressNow());
      },
      child: CallbackShortcuts(
        bindings: _bindings(settings),
        child: Focus(
          focusNode: _picture.node,
          autofocus: true,
          child: Scaffold(
            backgroundColor: settings.backgroundColor,
            body: _body(settings),
          ),
        ),
      ),
    ),
  );

  Widget _body(NovelReaderSettings settings) {
    final top = Layout.windowChrome(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTapUp: (d) {
          if (settings.tapToScroll && !_loading && _error == null && constraints.maxWidth > 0) {
            final x = d.localPosition.dx / constraints.maxWidth;
            if (x < 0.25) return _stepPage(-1);
            if (x > 0.75) return _stepPage(1);
          }
          _setHud(!_showHud);
        },
        child: Stack(children: [
          if (_loading)
            Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.4, color: VesperColors.accent)),
                const SizedBox(height: 14),
                Text('Loading ${_chapter.name}…', textAlign: TextAlign.center, style: TextStyle(color: settings.mutedColor, fontSize: 13)),
              ]),
            )
          else if (_error != null)
            _failed(settings)
          else
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: settings.maxWidth),
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(settings.horizontalPadding, top + 78, settings.horizontalPadding, bottom + 120),
                  child: ExcludeFocus(child: _chapterText(settings)),
                ),
              ),
            ),
          if (_showHud) Positioned(top: 0, left: 0, right: 0, child: _topBar(settings, top))
          else if (settings.showProgressBar && !_loading && _error == null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(
                value: _lastFraction.clamp(0.0, 1.0),
                minHeight: 2,
                backgroundColor: Colors.transparent,
                valueColor: AlwaysStoppedAnimation(VesperColors.accent.withValues(alpha: .7)),
              ),
            ),
          if (_showHud) Positioned(left: 0, right: 0, bottom: 0, child: _bottomBar(settings, bottom)),
          if (settings.brightness < 0.99)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(color: Colors.black.withValues(alpha: (1.0 - settings.brightness).clamp(0.0, 0.65))),
              ),
            ),
          if (isDesktopNative) Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
        ]),
      ),
    );
  }

  Widget _failed(NovelReaderSettings settings) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.wifi_off_rounded, size: 32, color: settings.mutedColor),
          const SizedBox(height: 12),
          Text("Couldn't load this chapter", style: TextStyle(color: settings.textColor, fontWeight: FontWeight.w800, fontSize: 17)),
          const SizedBox(height: 6),
          Text(_error!, textAlign: TextAlign.center, maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(color: settings.mutedColor, fontSize: 13)),
          const SizedBox(height: 18),
          PillButton(label: 'Try again', icon: Icons.refresh_rounded, primary: true, onTap: () => _loadChapter(_chapterIndex, refresh: true)),
        ]),
      ),
    ),
  );

  Widget _chapterText(NovelReaderSettings settings) {
    final title = _translatedBlocks != null && _viewMode != NovelTranslationViewMode.original && (_translatedTitle?.isNotEmpty ?? false)
        ? _translatedTitle!
        : _chapter.name;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(widget.novel.title, style: TextStyle(color: settings.mutedColor, fontSize: 12.5, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text(title, style: TextStyle(color: settings.textColor, fontSize: settings.fontSize + 5, fontWeight: FontWeight.w800, height: 1.25)),
      if (_translating) ...[
        const SizedBox(height: 10),
        LinearProgressIndicator(
          value: _transTotal > 0 ? (_transDone / _transTotal).clamp(0.0, 1.0) : null,
          minHeight: 3,
          color: VesperColors.accent,
          backgroundColor: settings.mutedColor.withValues(alpha: .2),
          borderRadius: BorderRadius.circular(999),
        ),
        const SizedBox(height: 4),
        Text(
          'Translating $_transDone of $_transTotal passages (${AiTranslationSettings.provider.value.label})…',
          style: TextStyle(color: settings.mutedColor, fontSize: 11.5),
        ),
      ],
      const SizedBox(height: 18),
      Divider(color: settings.mutedColor.withValues(alpha: .25), height: 1),
      const SizedBox(height: 20),
      ..._NovelBlockRenderer.buildWidgets(
        _blocks,
        translated: _translatedBlocks,
        viewMode: _viewMode,
        settings: settings,
        onLongPressBlock: _quickTranslate,
      ),
      const SizedBox(height: 32),
      Divider(color: settings.mutedColor.withValues(alpha: .25), height: 1),
      const SizedBox(height: 22),
      Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [
        if (_hasPrev) PillButton(label: 'Previous chapter', icon: Icons.chevron_left_rounded, onTap: () => _goChapter(_chapterIndex - 1)),
        if (_hasNext)
          PillButton(label: 'Next chapter', icon: Icons.chevron_right_rounded, primary: true, onTap: () => _goChapter(_chapterIndex + 1))
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text("You're all caught up.", style: TextStyle(color: settings.mutedColor, fontSize: 13.5, fontWeight: FontWeight.w600)),
          ),
      ]),
    ]);
  }

  Widget _topBar(NovelReaderSettings s, double top) => Container(
    padding: EdgeInsets.fromLTRB(10, top + 6, 10, 6),
    decoration: BoxDecoration(
      color: s.backgroundColor.withValues(alpha: .96),
    ),
    child: DpadRail(
      onEdge: _picture.toWindowBar,
      child: Row(children: [
        _HudButton(icon: Icons.arrow_back_rounded, label: 'Back', color: s.textColor, onTap: () => Navigator.of(context).maybePop()),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(_chapter.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: s.textColor, fontWeight: FontWeight.w700, fontSize: 14)),
            Text(
              '${widget.novel.title} · ${_chapterIndex + 1} of ${widget.chapters.length}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: s.mutedColor, fontSize: 11.5),
            ),
          ]),
        ),
        const SizedBox(width: 8),
        _HudButton(
          icon: Icons.translate_rounded,
          label: 'AI translation',
          color: s.textColor,
          lit: _translatedBlocks != null && _viewMode != NovelTranslationViewMode.original,
          busy: _translating,
          onTap: _openTranslationSheet,
        ),
        _HudButton(icon: Icons.refresh_rounded, label: 'Load the chapter again', color: s.textColor, onTap: () => _loadChapter(_chapterIndex, refresh: true)),
        _HudButton(icon: Icons.format_list_bulleted_rounded, label: 'Chapters', color: s.textColor, focusNode: _chaptersButton, onTap: _openChapterSheet),
        _HudButton(icon: Icons.text_fields_rounded, label: 'Reader settings', color: s.textColor, onTap: _openSettingsSheet),
      ]),
    ),
  );

  Widget _bottomBar(NovelReaderSettings s, double bottom) => Container(
    padding: EdgeInsets.fromLTRB(10, 4, 10, bottom + 8),
    decoration: BoxDecoration(
      color: s.backgroundColor.withValues(alpha: .96),
    ),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      if (!_loading && _error == null)
        Row(children: [
          const SizedBox(width: 6),
          SizedBox(
            width: 40,
            child: Text('${(_lastFraction * 100).round()}%', style: TextStyle(color: s.mutedColor, fontSize: 11.5, fontWeight: FontWeight.w700)),
          ),
          Expanded(
            child: ExcludeFocus(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: VesperColors.accent,
                  inactiveTrackColor: s.mutedColor.withValues(alpha: .25),
                  thumbColor: VesperColors.accent,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                ),
                child: Slider(
                  value: _lastFraction.clamp(0.0, 1.0),
                  onChanged: (v) {
                    if (!_scroll.hasClients) return;
                    final max = _scroll.position.maxScrollExtent;
                    if (max <= 0) return;
                    final target = (max * v).clamp(0.0, max);
                    _restoringScroll = true;
                    _scroll.jumpTo(target);
                    _restoringScroll = false;
                    setState(() {
                      _lastFraction = v;
                      _lastOffset = target;
                    });
                  },
                  onChangeEnd: (_) => unawaited(_persistProgressNow()),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
        ]),
      DpadRail(
        child: Row(children: [
          _HudButton(icon: Icons.skip_previous_rounded, label: 'Previous chapter', color: s.textColor, onTap: _hasPrev ? () => _goChapter(_chapterIndex - 1) : null),
          Expanded(
            child: Text(
              'Chapter ${_chapterIndex + 1} of ${widget.chapters.length}',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: s.mutedColor, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
          if (_autoScrolling) ...[
            _HudButton(
              icon: Icons.remove_rounded,
              label: 'Slower',
              color: s.textColor,
              onTap: () => NovelReaderSettings.save(s.copyWith(autoScrollSpeed: s.autoScrollSpeed - 8)),
            ),
            SizedBox(
              width: 34,
              child: Text('${s.autoScrollSpeed.round()}', textAlign: TextAlign.center, style: TextStyle(color: VesperColors.accent, fontSize: 12, fontWeight: FontWeight.w700)),
            ),
            _HudButton(
              icon: Icons.add_rounded,
              label: 'Faster',
              color: s.textColor,
              onTap: () => NovelReaderSettings.save(s.copyWith(autoScrollSpeed: s.autoScrollSpeed + 8)),
            ),
          ],
          _HudButton(
            icon: _autoScrolling ? Icons.pause_rounded : Icons.play_arrow_rounded,
            label: _autoScrolling ? 'Stop scrolling' : 'Scroll by itself (A)',
            color: s.textColor,
            lit: _autoScrolling,
            onTap: _toggleAutoScroll,
          ),
          _HudButton(icon: Icons.skip_next_rounded, label: 'Next chapter', color: s.textColor, onTap: _hasNext ? () => _goChapter(_chapterIndex + 1) : null),
        ]),
      ),
    ]),
  );
}

class _HudButton extends StatelessWidget {
  const _HudButton({required this.icon, required this.label, required this.color, required this.onTap, this.lit = false, this.busy = false, this.focusNode});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final bool lit;
  final bool busy;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: label,
    onTap: onTap,
    focusNode: focusNode,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 42,
      height: 42,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: hovered ? .16 : (lit ? .08 : 0))),
      child: Center(
        child: busy
            ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent))
            : Icon(icon, size: 21, color: onTap == null ? color.withValues(alpha: .3) : (lit ? VesperColors.accent : color)),
      ),
    ),
  );
}

class _SheetHead extends StatelessWidget {
  const _SheetHead({required this.title, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(_sheetPad(context), 18, _sheetPad(context), 12),
    child: Row(children: [
      Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
      ?trailing,
    ]),
  );
}

double _sheetPad(BuildContext context) => Layout.isPhone(context) ? 18 : 26;

Widget _label(String text) => Padding(
  padding: const EdgeInsets.only(bottom: 8),
  child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VesperColors.textSoft)),
);

class _ChapterSheet extends StatefulWidget {
  const _ChapterSheet({required this.chapters, required this.current});
  final List<NovelChapter> chapters;
  final int current;

  @override
  State<_ChapterSheet> createState() => _ChapterSheetState();
}

class _ChapterSheetState extends State<_ChapterSheet> {
  static const _rowH = 54.0;
  late final _list = ScrollController(initialScrollOffset: (widget.current - 2).clamp(0, widget.chapters.length) * _rowH);

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .72,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _SheetHead(title: 'Chapters · ${widget.chapters.length}'),
        Divider(height: 1, color: VesperColors.stroke),
        Expanded(
          child: DpadRail(
            axis: Axis.vertical,
            child: ListView.builder(
              controller: _list,
              itemExtent: _rowH,
              padding: EdgeInsets.symmetric(horizontal: _sheetPad(context) - 8, vertical: 8),
              itemCount: widget.chapters.length,
              itemBuilder: (context, i) {
                final c = widget.chapters[i];
                final here = i == widget.current;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Pressable(
                    autofocus: here,
                    focusRadius: 10,
                    onTap: () => Navigator.of(context).pop(i),
                    builder: (context, hovered, _) => AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: here ? VesperColors.accent.withValues(alpha: .14) : VesperColors.ink.withValues(alpha: hovered ? .08 : 0),
                      ),
                      child: Row(children: [
                        SizedBox(
                          width: 44,
                          child: Text('${i + 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: here ? VesperColors.accent : VesperColors.textFaint)),
                        ),
                        Expanded(
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(
                              c.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13.5, fontWeight: here ? FontWeight.w800 : FontWeight.w600, color: here ? VesperColors.accent : VesperColors.text),
                            ),
                            if (c.releaseTime.isNotEmpty)
                              Text(c.releaseTime, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: VesperColors.textFaint)),
                          ]),
                        ),
                        if (here) Icon(Icons.auto_stories_rounded, size: 16, color: VesperColors.accent),
                      ]),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ]),
    ),
  );
}

class _ReaderSettingsSheet extends StatefulWidget {
  const _ReaderSettingsSheet();

  @override
  State<_ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends State<_ReaderSettingsSheet> {
  bool _controls = false;

  void _save(NovelReaderSettings s) => unawaited(NovelReaderSettings.save(s));

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
      child: ValueListenableBuilder<NovelReaderSettings>(
        valueListenable: NovelReaderSettings.current,
        builder: (context, s, _) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _SheetHead(
            title: 'Reader settings',
            trailing: PillButton(label: 'Reset', icon: Icons.restart_alt_rounded, onTap: () => unawaited(NovelReaderSettings.reset())),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(_sheetPad(context), 0, _sheetPad(context), 12),
            child: DpadRail(
              child: Row(children: [
                FilterChipPill(label: 'Look', icon: Icons.text_fields_rounded, selected: !_controls, tab: true, onTap: () => setState(() => _controls = false)),
                const SizedBox(width: 8),
                FilterChipPill(label: 'Controls', icon: Icons.tune_rounded, selected: _controls, tab: true, onTap: () => setState(() => _controls = true)),
              ]),
            ),
          ),
          Divider(height: 1, color: VesperColors.stroke),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(_sheetPad(context), 16, _sheetPad(context), 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _controls ? _controlsPart(s) : _lookPart(s)),
            ),
          ),
        ]),
      ),
    ),
  );

  List<Widget> _lookPart(NovelReaderSettings s) => [
    _label('Theme'),
    Wrap(spacing: 8, runSpacing: 8, children: [
      for (final t in NovelReaderTheme.values) _ThemeSwatch(settings: s.copyWith(theme: t), label: t.label, selected: s.theme == t, onTap: () => _save(s.copyWith(theme: t))),
    ]),
    const SizedBox(height: 18),
    _label('Type'),
    Wrap(spacing: 8, runSpacing: 8, children: [
      for (final f in NovelFontFamily.values) FilterChipPill(label: f.label, selected: s.fontFamily == f, onTap: () => _save(s.copyWith(fontFamily: f))),
    ]),
    const SizedBox(height: 10),
    _Stepper(label: 'Text size', value: '${s.fontSize.round()}', onLess: () => _save(s.copyWith(fontSize: s.fontSize - 1)), onMore: () => _save(s.copyWith(fontSize: s.fontSize + 1))),
    _Stepper(
      label: 'Line spacing',
      value: s.lineHeight.toStringAsFixed(2),
      onLess: () => _save(s.copyWith(lineHeight: s.lineHeight - .05)),
      onMore: () => _save(s.copyWith(lineHeight: s.lineHeight + .05)),
    ),
    _Stepper(
      label: 'Space between paragraphs',
      value: '${s.paragraphSpacing.round()}',
      onLess: () => _save(s.copyWith(paragraphSpacing: s.paragraphSpacing - 2)),
      onMore: () => _save(s.copyWith(paragraphSpacing: s.paragraphSpacing + 2)),
    ),
    _Stepper(
      label: 'Side margins',
      value: '${s.horizontalPadding.round()}',
      onLess: () => _save(s.copyWith(horizontalPadding: s.horizontalPadding - 4)),
      onMore: () => _save(s.copyWith(horizontalPadding: s.horizontalPadding + 4)),
    ),
    _Stepper(
      label: 'Column width',
      value: '${s.maxWidth.round()}',
      onLess: () => _save(s.copyWith(maxWidth: s.maxWidth - 40)),
      onMore: () => _save(s.copyWith(maxWidth: s.maxWidth + 40)),
    ),
    _Stepper(
      label: 'Brightness',
      value: '${(s.brightness * 100).round()}%',
      onLess: () => _save(s.copyWith(brightness: s.brightness - .05)),
      onMore: () => _save(s.copyWith(brightness: s.brightness + .05)),
    ),
    _SwitchRow(title: 'Justify paragraphs', subtitle: 'Both edges of each line even', value: s.justifyText, onChanged: (v) => _save(s.copyWith(justifyText: v))),
  ];

  List<Widget> _controlsPart(NovelReaderSettings s) => [
    _SwitchRow(
      title: 'Tap the edges to scroll',
      subtitle: 'The left quarter scrolls up, the right quarter down, the middle shows the bars',
      value: s.tapToScroll,
      onChanged: (v) => _save(s.copyWith(tapToScroll: v)),
    ),
    _SwitchRow(title: 'Smooth scrolling', subtitle: 'A screenful glides instead of jumping', value: s.pageTurnAnimation, onChanged: (v) => _save(s.copyWith(pageTurnAnimation: v))),
    _SwitchRow(
      title: 'Volume keys scroll',
      subtitle: 'Volume up and down move a screenful',
      value: s.volumeKeyTurn,
      onChanged: (v) => _save(s.copyWith(volumeKeyTurn: v)),
    ),
    _SwitchRow(title: 'Keep the screen on', subtitle: 'While a chapter is open', value: s.keepScreenAwake, onChanged: (v) => _save(s.copyWith(keepScreenAwake: v))),
    _SwitchRow(
      title: 'Progress line',
      subtitle: 'A thin line at the foot of the screen while the bars are hidden',
      value: s.showProgressBar,
      onChanged: (v) => _save(s.copyWith(showProgressBar: v)),
    ),
    _Stepper(
      label: 'Auto-scroll speed',
      value: '${s.autoScrollSpeed.round()}',
      onLess: () => _save(s.copyWith(autoScrollSpeed: s.autoScrollSpeed - 8)),
      onMore: () => _save(s.copyWith(autoScrollSpeed: s.autoScrollSpeed + 8)),
    ),
  ];
}

class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch({required this.settings, required this.label, required this.selected, required this.onTap});
  final NovelReaderSettings settings;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusRadius: 12,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 96,
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: settings.backgroundColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: selected ? VesperColors.accent : Colors.transparent, width: 2),
      ),
      child: Column(children: [
        Text('Aa', style: TextStyle(color: settings.textColor, fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(label, style: TextStyle(color: settings.mutedColor, fontSize: 11.5, fontWeight: FontWeight.w600)),
      ]),
    ),
  );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, required this.value, required this.onLess, required this.onMore});
  final String label;
  final String value;
  final VoidCallback onLess;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(children: [
      Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
      DpadRail(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _RoundStep(icon: Icons.remove_rounded, label: 'Less', onTap: onLess),
          SizedBox(
            width: 64,
            child: Text(value, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
          ),
          _RoundStep(icon: Icons.add_rounded, label: 'More', onTap: onMore),
        ]),
      ),
    ]),
  );
}

class _RoundStep extends StatelessWidget {
  const _RoundStep({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: label,
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: 38,
      height: 38,
      decoration: BoxDecoration(shape: BoxShape.circle, color: VesperColors.ink.withValues(alpha: hovered ? .18 : .08)),
      child: Icon(icon, size: 18, color: VesperColors.text),
    ),
  );
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({required this.title, required this.subtitle, required this.value, required this.onChanged});
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Pressable(
      onTap: () => onChanged(!value),
      focusRadius: 10,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: VesperColors.ink.withValues(alpha: hovered ? .06 : 0)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(subtitle, style: TextStyle(fontSize: 12, color: VesperColors.textDim, height: 1.3)),
            ]),
          ),
          const SizedBox(width: 14),
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 46,
            height: 26,
            padding: const EdgeInsets.all(3),
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(17), color: value ? VesperColors.accent : VesperColors.ink.withValues(alpha: .14)),
            child: Container(width: 20, height: 20, decoration: BoxDecoration(shape: BoxShape.circle, color: value ? VesperColors.onAccent : Colors.white)),
          ),
        ]),
      ),
    ),
  );
}

class _TranslationSheet extends StatefulWidget {
  const _TranslationSheet({
    required this.viewMode,
    required this.translating,
    required this.translated,
    required this.progress,
    required this.error,
    required this.onViewMode,
    required this.onTranslate,
    required this.onSettings,
  });

  final NovelTranslationViewMode viewMode;
  final bool translating;
  final bool translated;
  final (int, int) progress;
  final String? error;
  final ValueChanged<NovelTranslationViewMode> onViewMode;
  final VoidCallback onTranslate;
  final VoidCallback onSettings;

  @override
  State<_TranslationSheet> createState() => _TranslationSheetState();
}

class _TranslationSheetState extends State<_TranslationSheet> {
  late var _mode = widget.viewMode;

  Future<void> _pickLanguage(BuildContext anchor) async {
    final box = anchor.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(anchor).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final at = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    final code = await showMenu<String>(
      context: anchor,
      color: VesperColors.surfaceHi,
      position: RelativeRect.fromRect(at, Offset.zero & overlay.size),
      initialValue: AiTranslationSettings.targetLanguage.value,
      items: [for (final l in kTranslationLanguages) PopupMenuItem(value: l.code, height: 40, child: Text(l.name))],
    );
    if (code != null) await AiTranslationSettings.setTargetLanguage(code);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
      child: ListenableBuilder(
        listenable: Listenable.merge([AiTranslationSettings.provider, AiTranslationSettings.targetLanguage, AiTranslationSettings.configRevision]),
        builder: (context, _) {
          final provider = AiTranslationSettings.provider.value;
          final lang = AiTranslationSettings.targetLanguage.value;
          final (done, total) = widget.progress;
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _SheetHead(
              title: 'AI translation',
              trailing: PillButton(
                label: 'AI settings',
                icon: Icons.settings_outlined,
                onTap: () {
                  Navigator.of(context).pop();
                  widget.onSettings();
                },
              ),
            ),
            Divider(height: 1, color: VesperColors.stroke),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(_sheetPad(context), 16, _sheetPad(context), 22),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _label('Engine'),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final p in TranslationProvider.values)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: FilterChipPill(label: p.label, selected: p == provider, onTap: () => unawaited(AiTranslationSettings.setProvider(p))),
                      ),
                  ]),
                  const SizedBox(height: 18),
                  _label('Into'),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Builder(
                      builder: (anchor) => Pressable(
                        onTap: () => _pickLanguage(anchor),
                        builder: (context, hovered, _) => AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
                          decoration: BoxDecoration(color: VesperColors.ink.withValues(alpha: hovered ? .14 : .07), borderRadius: BorderRadius.circular(14)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(languageNameForCode(lang), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                            const SizedBox(width: 6),
                            Icon(Icons.expand_more_rounded, size: 18, color: VesperColors.textDim),
                          ]),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  _label('Show'),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final m in NovelTranslationViewMode.values)
                      FilterChipPill(
                        label: m.label,
                        selected: m == _mode,
                        onTap: () {
                          setState(() => _mode = m);
                          widget.onViewMode(m);
                        },
                      ),
                  ]),
                  if (widget.error != null) ...[
                    const SizedBox(height: 14),
                    Text(widget.error!, style: TextStyle(color: VesperColors.alert, fontSize: 12.5)),
                  ],
                  const SizedBox(height: 20),
                  PillButton(
                    label: widget.translating
                        ? 'Translating ($done of $total)…'
                        : widget.translated
                        ? 'Translate this chapter again'
                        : 'Translate this chapter',
                    icon: widget.translated ? Icons.refresh_rounded : Icons.auto_awesome_rounded,
                    primary: true,
                    expand: true,
                    onTap: widget.translating
                        ? () {}
                        : () {
                            Navigator.of(context).pop();
                            widget.onTranslate();
                          },
                  ),
                ]),
              ),
            ),
          ]);
        },
      ),
    ),
  );
}

class _QuickTranslateSheet extends StatefulWidget {
  const _QuickTranslateSheet({required this.text});
  final String text;

  @override
  State<_QuickTranslateSheet> createState() => _QuickTranslateSheetState();
}

class _QuickTranslateSheetState extends State<_QuickTranslateSheet> {
  late final Future<String> _out = AiTranslationService.instance.translateQuick(widget.text);

  Future<void> _pin(String? translated) async {
    final term = TextEditingController(text: widget.text.length > 48 ? '' : widget.text);
    final means = TextEditingController(text: translated ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: const Text('Pin to the glossary', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: term, decoration: const InputDecoration(labelText: 'Term')),
            const SizedBox(height: 8),
            TextField(controller: means, decoration: const InputDecoration(labelText: 'Always translated as')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Pin')),
        ],
      ),
    );
    if (ok == true) await AiTranslationSettings.addGlossaryEntry(term.text, means.text);
    term.dispose();
    means.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FutureBuilder<String>(
      future: _out,
      builder: (context, snap) => Padding(
        padding: EdgeInsets.fromLTRB(_sheetPad(context), 0, _sheetPad(context), 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.only(top: 18, bottom: 10),
            child: Row(children: [
              Expanded(
                child: Text(
                  'Translated into ${languageNameForCode(AiTranslationSettings.targetLanguage.value)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
              PillButton(label: 'Glossary', icon: Icons.bookmark_add_outlined, onTap: () => _pin(snap.data)),
            ]),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 110),
            child: SingleChildScrollView(child: SelectableText(widget.text, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim))),
          ),
          Divider(height: 22, color: VesperColors.stroke),
          if (snap.connectionState != ConnectionState.done)
            Row(children: [
              SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent)),
              const SizedBox(width: 10),
              Text('Translating…', style: TextStyle(color: VesperColors.textDim)),
            ])
          else if (snap.hasError)
            Text('${snap.error}'.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', ''), style: TextStyle(color: VesperColors.alert, fontSize: 13))
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(child: SelectableText(snap.data ?? '', style: const TextStyle(fontSize: 14.5, height: 1.45))),
            ),
        ]),
      ),
    ),
  );
}

abstract final class _NovelBlockRenderer {
  static List<Widget> buildWidgets(
    List<NovelBlockItem> blocks, {
    required List<String>? translated,
    required NovelTranslationViewMode viewMode,
    required NovelReaderSettings settings,
    required ValueChanged<String> onLongPressBlock,
  }) {
    final baseStyle = TextStyle(
      color: settings.textColor,
      fontSize: settings.fontSize,
      height: settings.lineHeight,
      fontFamily: settings.fontFamily.cssName,
    );
    if (blocks.isEmpty) {
      return [
        Text(
          'This chapter returned empty content.',
          style: TextStyle(color: settings.mutedColor, fontSize: settings.fontSize, height: settings.lineHeight),
        ),
      ];
    }

    final out = <Widget>[];
    var transIdx = 0;

    for (final b in blocks) {
      if (b.kind == NovelBlockKind.image) {
        final src = b.imageUrl ?? '';
        if (src.isNotEmpty) {
          out.add(Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 520),
                child: NetImage(url: src, fit: BoxFit.contain, fallback: Icons.image_not_supported_rounded),
              ),
            ),
          ));
        }
        continue;
      }

      if (b.kind == NovelBlockKind.divider) {
        out.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Divider(color: settings.mutedColor.withValues(alpha: .35), thickness: 1),
        ));
        continue;
      }

      if (b.kind == NovelBlockKind.code) {
        out.add(Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: settings.mutedColor.withValues(alpha: .12),
          ),
          child: Text(b.text, style: baseStyle.copyWith(fontFamily: 'monospace', fontSize: settings.fontSize * 0.86)),
        ));
        continue;
      }

      String? trans;
      if (b.isTranslatable && translated != null && transIdx < translated.length) {
        trans = translated[transIdx++];
      } else if (b.isTranslatable) {
        transIdx++;
      }

      final showOrig = viewMode == NovelTranslationViewMode.original || viewMode == NovelTranslationViewMode.bilingual || trans == null;
      final showTrans = trans != null && viewMode != NovelTranslationViewMode.original;
      final primary = showTrans ? trans : b.text;

      Widget buildStyledText(String text, {bool secondaryOrig = false}) {
        final effStyle = secondaryOrig
            ? baseStyle.copyWith(fontSize: settings.fontSize * 0.86, color: settings.mutedColor, height: settings.lineHeight * 0.94)
            : baseStyle;
        return switch (b.kind) {
          NovelBlockKind.heading1 || NovelBlockKind.heading2 || NovelBlockKind.heading3 => Padding(
              padding: EdgeInsets.only(top: secondaryOrig ? 2 : 10, bottom: secondaryOrig ? 4 : 12),
              child: Text(
                text,
                style: effStyle.copyWith(
                  fontSize: (effStyle.fontSize ?? settings.fontSize) + (b.kind == NovelBlockKind.heading1 ? 5 : 3),
                  fontWeight: FontWeight.w800,
                  height: 1.3,
                ),
              ),
            ),
          NovelBlockKind.quote => Container(
              margin: EdgeInsets.only(bottom: secondaryOrig ? 6 : 14),
              padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
              decoration: BoxDecoration(
                border: Border(left: BorderSide(color: secondaryOrig ? settings.mutedColor.withValues(alpha: .4) : VesperColors.accent, width: 3)),
                color: settings.mutedColor.withValues(alpha: .08),
              ),
              child: Text(text, style: effStyle.copyWith(fontStyle: FontStyle.italic)),
            ),
          NovelBlockKind.listItem => Padding(
              padding: EdgeInsets.only(left: 12, bottom: secondaryOrig ? 4 : 8),
              child: Text(text, style: effStyle),
            ),
          _ => Padding(
              padding: EdgeInsets.only(bottom: secondaryOrig ? 4 : settings.paragraphSpacing),
              child: Text(
                text,
                textAlign: settings.justifyText ? TextAlign.justify : TextAlign.start,
                style: effStyle,
              ),
            ),
        };
      }

      out.add(
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPress: () => onLongPressBlock(b.text),
          child: showOrig && showTrans
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    buildStyledText(b.text, secondaryOrig: true),
                    Container(
                      padding: const EdgeInsets.only(left: 10),
                      decoration: BoxDecoration(
                        color: Look.fill,
                      ),
                      child: buildStyledText(trans),
                    ),
                  ],
                )
              : buildStyledText(primary),
        ),
      );
    }
    return out;
  }
}
