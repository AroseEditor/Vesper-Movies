import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/baked_gradient.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/nav.dart';
import '../../core/nav_sections.dart';
import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/discover.dart';
import '../../data/discord/discord_status.dart';
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/updates/updater.dart';
import '../../dpad/covered_route_focus_boundary.dart';
import '../../dpad/dpad_reveal.dart';
import '../../dpad/dpad_root.dart' show DpadBackScope;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/input_mode_tracker.dart';
import '../../dpad/key_event_utils.dart';
import '../../core/platform/apple_tv.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/platform/tizen_tv.dart' show LinuxTv;
import '../../widgets/dialogs/update_dialog.dart';
import '../../widgets/common.dart';
import '../../widgets/tv.dart';
import '../../widgets/audiobook_widgets.dart';
import '../anime/anime_page.dart';
import '../discover/discover_page.dart';
import '../downloads/downloads_page.dart';
import '../home/home_page.dart';
import '../live_tv/live_tv_page.dart';
import '../library/history_page.dart';
import '../library/my_list_page.dart';
import '../profile/lan_sync_settings.dart' show showBubbleOfferDialogIfPending;
import 'floating.dart';
import '../manga/manga_page.dart';
import '../novel/novels_page.dart';
import '../audiobooks/audiobooks_page.dart';
import '../music/music_shell.dart';
import '../radio/radio_page.dart';
import '../profile/profile_page.dart';
import '../search/search_page.dart';
import '../servers/servers_page.dart';

bool _updateOffered = false;

Widget _tabRoot(NavItem item) => switch (item.id) {
      'home' => const HomePage(),
      'discover' => const DiscoverPage(),
      'search' => const SearchPage(),
      'movies' => const DiscoverPage(
          title: 'Movies',
          subtitle: 'Every film on TMDB',
          initial: DiscoverQuery(type: MediaType.movie),
        ),
      'tv' => const DiscoverPage(
          title: 'TV Shows',
          subtitle: 'Series from around the world',
          initial: DiscoverQuery(type: MediaType.tv),
        ),
      'anime' => const AnimePage(),
      'shorts' => const DiscoverPage(
          title: 'Shorts',
          subtitle: 'Vertical short dramas and micro-series',
          initial: DiscoverQuery(type: MediaType.shorts),
        ),
      'top' => const DiscoverPage(
          title: 'Top Rated',
          subtitle: 'The highest-rated titles of all time',
          initial: DiscoverQuery(sort: SortBy.topRated),
        ),
      'list' => const MyListPage(),
      'downloads' => const DownloadsPage(),
      'history' => const HistoryPage(),
      'servers' => const ServersPage(),
      'manga' => const MangaPage(),
      'novels' => const NovelsPage(),
      'music' => const MusicShell(),
      'audiobooks' => const AudiobooksPage(),
      'radio' => const RadioPage(),
      'live' => const LiveTvPage(),
      _ => _PlaceholderPage(item: item),
    };

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();

  static NavigatorState? uncover() {
    final s = _AppShellState._live;
    if (s == null || !s.mounted) return null;
    final route = s._route;
    if (route != null && route.isActive) rootNavigatorKey.currentState?.popUntil((r) => r == route);
    return s._nav(s._current).currentState;
  }
}

class _AppShellState extends State<AppShell> {
  static _AppShellState? _live;

  ModalRoute<Object?>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  String _current = NavLayout.visible.first.id;

  late final List<String> _visited = [_current];

  bool _inBar = true;

  final _settingsCounts = <String, int>{};
  int get _settingsOpen => _settingsCounts[_current] ?? 0;
  bool _railOpen = false;

  void _updateChanged() {
    final u = Updater.instance.newer;
    if (u == null || Updater.instance.stage != UpdateStage.available || _updateOffered || !Updater.instance.shouldOffer(u)) return;
    _updateOffered = true;
    void offer([int tries = 0]) {
      if (!mounted || Updater.instance.shownThisRun || Updater.instance.newer == null || Updater.instance.busy) return;
      if (Navigator.of(context, rootNavigator: true).canPop()) {
        if (tries < 40) Timer(const Duration(minutes: 3), () => offer(tries + 1));
        return;
      }
      showUpdateDialog(context);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => offer());
    WidgetsBinding.instance.scheduleFrame();
  }

  void _pairOfferChanged() {
    if (!mounted || LanBubbleSync.instance.pendingPairOffer.value == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(showBubbleOfferDialogIfPending(context, LanBubbleSync.instance));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  static const _deepLinkChannel = MethodChannel('vyse/deep_link');

  Future<void> _handleIncomingDeepLink(String? raw) async {
    if (!mounted || raw == null || raw.trim().isEmpty) return;
    final bubbleId = await LanBubbleSync.instance.handleDeepLinkUri(raw);
    if (!mounted || bubbleId == null) return;
    showToast(
      context,
      Text(
        'Joined LAN Bubble $bubbleId',
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.hub_rounded,
    );
  }

  late final _navRegion = DpadRegionNode(debugLabel: 'navbar', onExit: _leaveNav);
  late final _pageRegion = DpadRegionNode(debugLabel: 'page', onExit: _leavePage);
  late final _windowRegion = DpadRegionNode(debugLabel: 'window buttons', onExit: _leaveWindow);

  final _navNodes = <String, FocusNode>{};
  FocusNode _navNode(String id) => _navNodes.putIfAbsent(id, () => FocusNode(debugLabel: 'navbar: $id'));

  late final _section = ValueNotifier<String>(_current);

  bool get _phone => Layout.isPhone(context);
  bool get _dpad => InputModeTracker.currentMode == InputMode.keyboard;

  bool _leavePage(TraversalDirection d) {
    if (d == TraversalDirection.down && _intoNowPlaying()) return true;
    return d == (_phone ? TraversalDirection.down : TraversalDirection.left) && _focusNav();
  }

  late final _nowRegion = DpadRegionNode(debugLabel: 'now playing', onExit: _leaveNowPlaying);

  bool _intoNowPlaying() => _nowRegion.context != null && Dpad.stopsUnder(_nowRegion).isNotEmpty && Dpad.enter(_nowRegion);

  bool _leaveNowPlaying(TraversalDirection d) => switch (d) {
        TraversalDirection.up => _focusPage(),
        TraversalDirection.down => _phone && _focusNav(),
        TraversalDirection.left => !_phone && _focusNav(),
        _ => false,
      };

  bool _leaveNav(TraversalDirection d) {
    if (_phone && d == TraversalDirection.up && _intoNowPlaying()) return true;
    if (d == (_phone ? TraversalDirection.up : TraversalDirection.right)) return _focusPage();
    if (!_phone && d == TraversalDirection.up) return Dpad.enter(_windowRegion);
    return false;
  }

  bool _leaveWindow(TraversalDirection d) => (d == TraversalDirection.down || d == TraversalDirection.left) && _focusNav();

  bool _focusNav() => Dpad.enter(_navRegion, prefer: _navNodes[_current]);

  late final _barHiders = ValueNotifier<int>(hideBottomBar.value);

  void _barAsked() {
    void follow() => _barHiders.value = hideBottomBar.value;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => follow());
    } else {
      follow();
    }
  }

  bool _focusPage() => Dpad.enter(_pageRegion);

  @override
  void initState() {
    super.initState();
    _live = this;
    DiscordStatus.section.value = _current;
    WidgetsBinding.instance.addPostFrameCallback((_) => FloatingLayer.attach());
    NavLayout.changes.addListener(_layoutChanged);
    hideBottomBar.addListener(_barAsked);
    FloatingLayer.onLeave = () => Dpad.enter(_navRegion);
    Updater.instance.addListener(_updateChanged);
    LanBubbleSync.instance.pendingPairOffer.addListener(_pairOfferChanged);
    _deepLinkChannel.setMethodCallHandler((call) async {
      if (call.method == 'onLink') {
        unawaited(_handleIncomingDeepLink(call.arguments as String?));
      }
    });
    unawaited(
      _deepLinkChannel
          .invokeMethod<String>('getInitialLink')
          .then(_handleIncomingDeepLink)
          .catchError((Object _) {}),
    );
    unawaited(Updater.instance.initialize());
    if (AppleTv.isTv) FocusManager.instance.addListener(_menuToSystem);
  }

  @override
  void dispose() {
    if (_live == this) _live = null;
    FloatingLayer.onLeave = null;
    FloatingLayer.detach();
    NavLayout.changes.removeListener(_layoutChanged);
    hideBottomBar.removeListener(_barAsked);
    Updater.instance.removeListener(_updateChanged);
    LanBubbleSync.instance.pendingPairOffer.removeListener(_pairOfferChanged);
    _deepLinkChannel.setMethodCallHandler(null);
    if (AppleTv.isTv) {
      FocusManager.instance.removeListener(_menuToSystem);
      AppleTv.setMenuToSystem(false);
    }
    _navRegion.dispose();
    _pageRegion.dispose();
    _windowRegion.dispose();
    _nowRegion.dispose();
    for (final n in _navNodes.values) {
      n.dispose();
    }
    _section.dispose();
    super.dispose();
  }

  final _navigators = <String, GlobalKey<NavigatorState>>{};
  GlobalKey<NavigatorState> _nav(String id) => _navigators.putIfAbsent(id, GlobalKey<NavigatorState>.new);

  void _menuToSystem() {
    if (!mounted) return;
    final top =
        _current == NavLayout.visible.first.id &&
        _navRegion.hasFocus &&
        !FloatingLayer.region.hasFocus &&
        !(_nav(_current).currentState?.canPop() ?? false) &&
        !(rootNavigatorKey.currentState?.canPop() ?? false);
    AppleTv.setMenuToSystem(top);
  }

  void _closeProfileIn(String tabId) {
    if ((_settingsCounts[tabId] ?? 0) <= 0) return;
    final nav = _nav(tabId).currentState;
    if (nav == null) return;
    var closedProfile = false;
    nav.popUntil((r) {
      if (closedProfile || r.isFirst) return true;
      closedProfile = r.settings.name == ProfilePage.route;
      return false;
    });
  }

  void _go(String id) {
    final prev = _current;
    if (prev != id) {
      _closeProfileIn(prev);
      _closeProfileIn(id);
    }
    setState(() {
      _current = id;
      if (!_visited.contains(id)) _visited.add(id);
      _inBar = NavLayout.shows(id);
    });
    _section.value = id;
    DiscordStatus.section.value = id;
    DiscordStatus.inSettings.value = _settingsOpen > 0;
  }

  void _select(String id) {
    if (id == _current) {
      _nav(id).currentState?.popUntil((r) => r.isFirst);
    } else {
      _go(id);
    }
    if (_dpad) _focusPage();
  }

  void _layoutChanged() {
    if (!mounted) return;
    setState(() {});
    _settle();
  }

  void _settle() {
    if (!mounted) return;
    if (NavLayout.shows(_current)) {
      _inBar = true;
    } else if (_inBar && _settingsOpen == 0) {
      _go(NavLayout.visible.first.id);
    }
  }

  void _settingsRoute(String id, bool opened) {
    final prev = _settingsCounts[id] ?? 0;
    final next = opened ? prev + 1 : (prev > 0 ? prev - 1 : 0);
    _settingsCounts[id] = next;
    if (id != _current) return;
    if (!opened) {
      scheduleMicrotask(_settle);
    }
    DiscordStatus.inSettings.value = next > 0;
  }

  void _openProfile() {
    final nav = _nav(_current).currentState;
    if (nav == null) return;
    var open = false;
    nav.popUntil((r) {
      open = r.settings.name == ProfilePage.route;
      return true;
    });
    if (!open) nav.push(ShellRoute(settings: const RouteSettings(name: ProfilePage.route), child: const ProfilePage()));
    if (_dpad) _focusPage();
  }

  void _onSystemBack() {
    final byKey = BackKeyCoordinator.consumeIfHandled();
    if (byKey && FloatingLayer.region.hasFocus) {
      Dpad.enter(_navRegion);
      return;
    }
    if (DpadBackScope.handle()) return;
    final nav = _nav(_current).currentState;
    final home = NavLayout.visible.first.id;
    if (nav != null && nav.canPop()) {
      nav.pop();
      return;
    }
    if (byKey && !_dpad) return;
    if (byKey && !_navRegion.hasFocus && _focusNav()) return;
    if (_current != home) {
      _go(home);
      if (byKey) {
        _focusNav();
        WidgetsBinding.instance.addPostFrameCallback((_) => scheduleMicrotask(() {
              if (mounted && !_navRegion.hasFocus) _focusNav();
            }));
      }
    } else if (!isDesktopNative) {
      if (LinuxTv.isTv) {
        unawaited(_askToLeave());
      } else {
        SystemNavigator.pop();
      }
    }
  }

  bool _asking = false;

  Future<void> _askToLeave() async {
    if (_asking) return;
    _asking = true;
    try {
      final leave = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Leave Vesper Movies?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          actions: [
            TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: VesperColors.accent, foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Leave', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      );
      if (leave == true) await SystemNavigator.pop();
    } finally {
      _asking = false;
    }
  }

  Widget _nowPlaying() => ValueListenableBuilder<int>(
    valueListenable: RadioMiniBar.pagesOpen,
    builder: (context, open, _) => ActiveMiniPlayer(radioOnScreen: _current == 'radio' || open > 0),
  );

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final id = _current;

    final activeIndex = _visited.indexOf(id);
    final page = IndexedStack(
      index: activeIndex < 0 ? 0 : activeIndex,
      sizing: StackFit.expand,
      children: [
        for (final tabId in _visited)
          TickerMode(
            key: ValueKey('tab:$tabId'),
            enabled: tabId == id,
            child: _TabNavigator(
              key: ValueKey(tabId),
              id: tabId,
              current: _section,
              navigatorKey: _nav(tabId),
              root: _tabRoot(navItem(tabId)),
              onSettings: (opened) => _settingsRoute(tabId, opened),
            ),
          ),
      ],
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onSystemBack();
      },
      child: CoveredRouteFocusBoundary(child: _scaffold(context, phone, page)),
    );
  }

  Widget _scaffold(BuildContext context, bool phone, Widget page) {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final sections = NavLayout.visible;
    return Scaffold(
      backgroundColor: VesperColors.bg,
      body: ValueListenableBuilder<int>(
        valueListenable: fullWindow,
        builder: (context, full, _) => Stack(children: [
        Positioned.fill(
          child: ValueListenableBuilder<int>(
            valueListenable: _barHiders,
            child: DpadRegion(node: _pageRegion, child: page),
            builder: (context, hiders, region) => DpadInsets(
              insets: full > 0
                  ? EdgeInsets.zero
                  : EdgeInsets.only(
                      top: Layout.windowChrome(context),
                      left: phone ? 0 : Layout.railCollapsed,
                      bottom: phone && hiders == 0 ? 88 + MediaQuery.paddingOf(context).bottom : 0,
                    ),
              child: region!,
            ),
          ),
        ),
        if (full == 0) ...[
        if (!phone) ...[
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !_railOpen,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _railOpen ? () => FocusManager.instance.primaryFocus?.unfocus() : null,
                child: AnimatedOpacity(
                  opacity: _railOpen ? 1 : 0,
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOut,
                  child: LayoutBuilder(builder: (context, c) {
                    final w = c.maxWidth <= 0 ? 1.0 : c.maxWidth;
                    final rail = (Layout.railExpanded / w).clamp(.1, .6).toDouble();
                    return GradientBox(
                      gradient: LinearGradient(
                        colors: [VesperColors.bg.withValues(alpha: .95), VesperColors.bg.withValues(alpha: .9), VesperColors.bg.withValues(alpha: 0)],
                        stops: [0, rail, (rail + .25).clamp(rail, 1.0).toDouble()],
                      ),
                    );
                  }),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: DpadRegion(
              node: _navRegion,
              child: SideRail(
                items: sections,
                selected: _current,
                onSelect: _select,
                onProfile: _openProfile,
                onOpenChanged: (v) => setState(() => _railOpen = v),
                region: _navRegion,
                focusNodeFor: _navNode,
              ),
            ),
          ),
        ],
        if (!PlatformDetector.isTV()) ...[
          if (phone)
            Positioned(left: 12, right: 12, bottom: 84 + MediaQuery.paddingOf(context).bottom, child: DpadRegion(node: _nowRegion, child: _nowPlaying()))
          else if (!(_current == 'music' && Layout.of(context) == FormFactor.desktop))
            Positioned(
              left: Layout.railCollapsed + 24,
              right: 24,
              bottom: 20,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: DpadRegion(node: _nowRegion, child: _nowPlaying()),
                ),
              ),
            ),
        ],
        if (phone)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ValueListenableBuilder<int>(
              valueListenable: _barHiders,
              builder: (_, hiders, _) => hiders > 0 || keyboardOpen
                  ? const SizedBox.shrink()
                  : DpadRegion(
                      node: _navRegion,
                      child: BottomBar(items: sections, selected: _current, onSelect: _select, onProfile: _openProfile, focusNodeFor: _navNode),
                    ),
            ),
          ),
        if (isDesktopNative) Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _windowRegion, child: const WindowBar())),
        ],
      ]),
      ),
    );
  }
}

class _TabNavigator extends StatefulWidget {
  const _TabNavigator({super.key, required this.id, required this.current, required this.navigatorKey, required this.root, required this.onSettings});

  final String id;
  final ValueListenable<String> current;
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget root;

  final ValueChanged<bool> onSettings;

  @override
  State<_TabNavigator> createState() => _TabNavigatorState();
}

class _TabNavigatorState extends State<_TabNavigator> {
  final _heroes = HeroController(createRectTween: (b, e) => MaterialRectArcTween(begin: b, end: e));
  late final _settings = _SettingsWatch((opened) => widget.onSettings(opened));

  @override
  void dispose() {
    _heroes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: widget.current,
        builder: (context, now, child) => ExcludeFocus(excluding: now != widget.id, child: child!),
        child: Navigator(
          key: widget.navigatorKey,
          observers: [_heroes, _settings],
          onGenerateInitialRoutes: (_, _) => [ShellRoute(child: widget.root)],
        ),
      );
}

class _SettingsWatch extends NavigatorObserver {
  _SettingsWatch(this.onChange);
  final ValueChanged<bool> onChange;

  void _report(Route<dynamic>? route, bool opened) {
    if (route?.settings.name == ProfilePage.route) onChange(opened);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(route, true);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(route, false);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(route, false);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _report(oldRoute, false);
    _report(newRoute, true);
  }
}


class SideRail extends StatefulWidget {
  const SideRail({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
    required this.onOpenChanged,
    required this.onProfile,
    this.region,
    this.focusNodeFor,
  });

  final FocusScopeNode? region;

  final FocusNode Function(String id)? focusNodeFor;

  final List<NavItem> items;

  final String selected;
  final ValueChanged<String> onSelect;
  final ValueChanged<bool> onOpenChanged;
  final VoidCallback onProfile;

  @override
  State<SideRail> createState() => _SideRailState();
}

class _SideRailState extends State<SideRail> {
  bool _open = false;
  bool _hovered = false;

  void _setOpen(bool v) {
    if (v == _open) return;
    setState(() => _open = v);
    widget.onOpenChanged(v);
  }

  void _sync() {
    if (!mounted) return;
    _setOpen(_hovered || ((widget.region?.hasFocus ?? false) && InputModeTracker.currentMode == InputMode.keyboard));
  }

  @override
  void initState() {
    super.initState();
    widget.region?.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    InputModeTracker.isKeyboardMode(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void dispose() {
    widget.region?.removeListener(_sync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) {
    final top = Layout.topChrome(context);
    final items = widget.items;
    return MouseRegion(
      onEnter: (_) {
        _hovered = true;
        _sync();
      },
      onExit: (_) {
        _hovered = false;
        _sync();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutQuart,
        width: _open ? Layout.railExpanded : Layout.railCollapsed,
        child: LayoutBuilder(builder: (context, c) {
          final itemH = c.maxHeight < 480 ? 38.0 : (c.maxHeight < 620 ? 46.0 : 60.0);
          return Column(children: [
            SizedBox(height: top + (isDesktopNative ? 0 : (c.maxHeight < 480 ? 8 : 18))),
            _RailBrand(open: _open),
            SizedBox(height: tvLook ? 26 : (c.maxHeight < 480 ? 8 : (c.maxHeight < 620 ? 20 : 44))),
            Expanded(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: Stack(children: [
                  Column(children: [
                    for (final item in items)
                      _RailItem(
                        key: ValueKey(item.id),
                        item: item,
                        height: itemH,
                        active: item.id == widget.selected,
                        open: _open,
                        onTap: () => widget.onSelect(item.id),
                        focusNode: widget.focusNodeFor?.call(item.id),
                      ),
                  ]),
                ]),
              ),
            ),
            _RailFloating(open: _open),
            _RailProfile(open: _open, onTap: widget.onProfile, focusNode: widget.focusNodeFor?.call('profile')),
            const SizedBox(height: 20),
          ]);
        }),
      ),
    );
  }

  Widget _vyse(BuildContext context) {
    final top = Layout.topChrome(context);
    final items = widget.items;
    final at = items.indexWhere((s) => s.id == widget.selected);
    return MouseRegion(
      onEnter: (_) {
        _hovered = true;
        _sync();
      },
      onExit: (_) {
        _hovered = false;
        _sync();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutQuart,
        width: _open ? Layout.railExpanded : Layout.railCollapsed,
        child: LayoutBuilder(builder: (context, c) {
          final itemH = c.maxHeight < 480 ? 38.0 : (c.maxHeight < 620 ? 46.0 : 60.0);
          return Column(children: [
            SizedBox(height: top + (isDesktopNative ? 0 : (c.maxHeight < 480 ? 8 : 18))),
            _RailBrand(open: _open),
            SizedBox(height: c.maxHeight < 480 ? 8 : (c.maxHeight < 620 ? 20 : 44)),
            Expanded(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: Stack(children: [
                  if (at >= 0)
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    left: 0,
                    top: at * itemH + (itemH - 24) / 2,
                    height: 24,
                    width: 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: VesperColors.accent,
                        borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                      ),
                    ),
                  ),
                  Column(children: [
                    for (final item in items)
                      _RailItem(
                        key: ValueKey(item.id),
                        item: item,
                        height: itemH,
                        active: item.id == widget.selected,
                        open: _open,
                        onTap: () => widget.onSelect(item.id),
                        focusNode: widget.focusNodeFor?.call(item.id),
                      ),
                  ]),
                ]),
              ),
            ),
            _RailFloating(open: _open),
            _RailProfile(open: _open, onTap: widget.onProfile, focusNode: widget.focusNodeFor?.call('profile')),
            const SizedBox(height: 20),
          ]);
        }),
      ),
    );
  }
}

class _RailBrand extends StatelessWidget {
  const _RailBrand({required this.open});
  final bool open;

  static double get _mark => tvLook ? 28 : 34;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 44,
        child: Row(children: [
          SizedBox(width: Layout.railCollapsed, child: Center(child: VesperMark(size: _mark))),
          Expanded(
            child: AnimatedOpacity(
              opacity: open ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: const VesperWordmark(fontSize: 24),
            ),
          ),
        ]),
      );
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    super.key,
    required this.item,
    required this.height,
    required this.active,
    required this.open,
    required this.onTap,
    this.focusNode,
  });

  final NavItem item;
  final double height;
  final bool active;
  final bool open;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _newLook(context);

  Widget _newLook(BuildContext context) => tvLook
      ? tvRailEntry(
          context,
          onTap: onTap,
          focusNode: focusNode,
          height: height,
          selected: active,
          open: open,
          label: item.label,
          icon: (color) => _NavIcon(item: item, active: active, color: color, size: 24),
        )
      : _m3(context);

  Widget _vyse(BuildContext context) => Pressable(
        onTap: onTap,
        focusNode: focusNode,
        focusRadius: 14,
        focusInset: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        builder: (context, hovered, pressed) {
          final color = active || hovered ? VesperColors.text : VesperColors.textFaint;
          return SizedBox(
            height: height,
            child: Row(children: [
              SizedBox(
                width: Layout.railCollapsed,
                child: Center(
                  child: AnimatedScale(
                    scale: pressed ? .86 : 1,
                    duration: const Duration(milliseconds: 120),
                    child: _NavIcon(item: item, active: active, color: color, size: 25),
                  ),
                ),
              ),
              Expanded(
                child: AnimatedOpacity(
                  opacity: open ? 1 : 0,
                  duration: Duration(milliseconds: open ? 240 : 100),
                  child: AnimatedSlide(
                    offset: Offset(open ? 0 : -.2, 0),
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    child: Text(
                      item.label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.clip,
                      style: TextStyle(
                        color: color,
                        fontSize: 18,
                        letterSpacing: -.2,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          );
        },
      );

  Widget _m3(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final pill = (height - 8).clamp(32.0, 56.0);
    return Pressable(
      onTap: onTap,
      focusNode: focusNode,
      focusRadius: open ? pill / 2 : 16,
      focusInset: open
          ? EdgeInsets.symmetric(horizontal: 12, vertical: (height - pill) / 2)
          : EdgeInsets.fromLTRB((Layout.railCollapsed - 56) / 2, (height - 32) / 2, 0, (height - 32) / 2),
      builder: (context, hovered, pressed) {
        final fg = active ? s.onSecondaryContainer : s.onSurfaceVariant;
        final layer = s.onSurface.withValues(alpha: pressed ? .10 : (hovered ? .08 : 0));
        final fill = active ? Color.alphaBlend(layer, s.secondaryContainer) : layer;
        return SizedBox(
          height: height,
          child: LayoutBuilder(builder: (context, c) => Stack(children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              left: open ? 12 : (Layout.railCollapsed - 56) / 2,
              width: open ? (c.maxWidth - 24).clamp(56.0, double.infinity) : 56,
              top: (height - (open ? pill : 32)) / 2,
              height: open ? pill : 32,
              child: DecoratedBox(decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(open ? pill / 2 : 16))),
            ),
            Row(children: [
              SizedBox(width: Layout.railCollapsed, child: Center(child: _NavIcon(item: item, active: active, color: fg, size: 24))),
              Expanded(
                child: AnimatedOpacity(
                  opacity: open ? 1 : 0,
                  duration: Duration(milliseconds: open ? 200 : 80),
                  child: Text(
                    item.label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.clip,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(color: fg, fontWeight: active ? FontWeight.w700 : FontWeight.w500),
                  ),
                ),
              ),
            ]),
          ])),
        );
      },
    );
  }
}

class _RailProfile extends StatelessWidget {
  const _RailProfile({required this.open, required this.onTap, this.focusNode});
  final bool open;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? tvRailEntry(
          context,
          onTap: onTap,
          focusNode: focusNode,
          height: 56,
          open: open,
          label: AppSettings.displayName.value,
          icon: (_) => const Avatar(size: 32),
        )
      : Pressable(
        onTap: onTap,
        focusNode: focusNode,
        focusRadius: 14,
        focusInset: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        builder: (context, hovered, _) => SizedBox(
          height: 56,
          child: Row(children: [
            const SizedBox(width: Layout.railCollapsed, child: Center(child: Avatar(size: 32))),
            Expanded(
              child: AnimatedOpacity(
                opacity: open ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: ValueListenableBuilder(
                  valueListenable: AppSettings.displayName,
                  builder: (context, name, _) => Text(name,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: hovered ? VesperColors.text : VesperColors.textDim,
                      )),
                ),
              ),
            ),
          ]),
        ),
      );

  Widget _vyse(BuildContext context) => Pressable(
        onTap: onTap,
        focusNode: focusNode,
        focusRadius: 14,
        focusInset: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        builder: (context, hovered, _) => SizedBox(
          height: 56,
          child: Row(children: [
            const SizedBox(width: Layout.railCollapsed, child: Center(child: Avatar(size: 32))),
            Expanded(
              child: AnimatedOpacity(
                opacity: open ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: ValueListenableBuilder(
                  valueListenable: AppSettings.displayName,
                  builder: (context, name, _) => Text(name,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: hovered ? VesperColors.text : VesperColors.textDim,
                      )),
                ),
              ),
            ),
          ]),
        ),
      );
}

class _RailFloating extends StatelessWidget {
  const _RailFloating({required this.open});
  final bool open;

  @override
  Widget build(BuildContext context) {
    if (!InputModeTracker.isKeyboardMode(context)) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: FloatingLayer.changes,
      builder: (context, _) {
        if (!FloatingLayer.showing) return const SizedBox.shrink();
        if (tvLook) {
          return tvRailEntry(
            context,
            onTap: FloatingLayer.enter,
            height: 56,
            open: open,
            label: 'Mini player',
            icon: (color) => Icon(Icons.picture_in_picture_alt_rounded, size: 24, color: color),
          );
        }
        return Pressable(
          onTap: FloatingLayer.enter,
          focusRadius: 14,
          focusInset: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          builder: (context, hovered, _) => SizedBox(
            height: 56,
            child: Row(children: [
              SizedBox(
                width: Layout.railCollapsed,
                child: Center(
                  child: Icon(Icons.picture_in_picture_alt_rounded, size: 23, color: hovered ? VesperColors.text : VesperColors.textDim),
                ),
              ),
              Expanded(
                child: AnimatedOpacity(
                  opacity: open ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Text(
                    'Mini player',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: hovered ? VesperColors.text : VesperColors.textDim),
                  ),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}

class _NavIcon extends StatelessWidget {
  const _NavIcon({required this.item, required this.active, required this.color, this.size = 19});
  final NavItem item;
  final bool active;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => item.glyph != null
      ? Text(item.glyph!,
          style: TextStyle(fontSize: size * .9, height: 1, color: color, fontWeight: active ? FontWeight.w700 : FontWeight.w400))
      : Icon(active ? item.activeIcon : item.icon, size: size, color: color);
}

class Avatar extends StatelessWidget {
  const Avatar({super.key, this.size = 26});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(shape: BoxShape.circle, color: Look.fill),
        child: ProfileAvatar(size: size - 3),
      );
}


const _profileItem = NavItem('profile', 'Profile', Icons.person_outline_rounded, Icons.person_rounded);

const _moreItem = NavItem('more', 'More', Icons.more_horiz_rounded, Icons.more_horiz_rounded);

class BottomBar extends StatefulWidget {
  const BottomBar({super.key, required this.items, required this.selected, required this.onSelect, required this.onProfile, this.focusNodeFor});

  final FocusNode Function(String id)? focusNodeFor;

  final List<NavItem> items;

  final String selected;
  final ValueChanged<String> onSelect;
  final VoidCallback onProfile;

  static const most = 5;

  @override
  State<BottomBar> createState() => _BottomBarState();
}

class _BottomBarState extends State<BottomBar> {

  static const _itemW = 74.0;
  final _scroll = ScrollController();

  static int _place(BottomBar w) => w.items.indexWhere((s) => s.id == w.selected);

  bool get _sliding => AppSettings.phoneNav.value != 'more';

  @override
  void initState() {
    super.initState();
    AppSettings.phoneNav.addListener(_restyled);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(animate: false));
  }

  @override
  void didUpdateWidget(BottomBar old) {
    super.didUpdateWidget(old);
    if (_place(old) != _place(widget)) WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  @override
  void dispose() {
    AppSettings.phoneNav.removeListener(_restyled);
    _scroll.dispose();
    super.dispose();
  }

  void _restyled() {
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(animate: false));
  }

  void _reveal({bool animate = true}) {
    if (!mounted || !_sliding || !_scroll.hasClients) return;
    final at = _place(widget);
    if (at < 0) return;
    final p = _scroll.position;
    final target = (at * _itemW - (p.viewportDimension - _itemW) / 2).clamp(0.0, p.maxScrollExtent);
    if (animate) {
      _scroll.animateTo(target, duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
    } else {
      _scroll.jumpTo(target);
    }
  }


  List<NavItem> get _shown {
    final all = widget.items;
    return all.length <= BottomBar.most - 1 ? all : all.take(BottomBar.most - 2).toList();
  }

  List<NavItem> get _more => widget.items.skip(_shown.length).toList();

  void _openMore() {
    final more = _more;
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Wrap(children: [
            for (final (i, item) in more.indexed)
              FractionallySizedBox(
                widthFactor: .25,
                child: _BottomItem(
                  item: item,
                  active: widget.selected == item.id,
                  autofocusFallback: widget.selected == item.id || (i == 0 && !more.any((m) => m.id == widget.selected)),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    widget.onSelect(item.id);
                  },
                ),
              ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_sliding) return _moreBar(context);
    return Stack(children: [
      Positioned.fill(
        child: IgnorePointer(
          child: GradientBox(
            gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [VesperColors.bg, VesperColors.bg.withValues(alpha: .85), VesperColors.bg.withValues(alpha: 0)], stops: const [0, .45, 1]),
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(12, 14, 12, math.max(10, MediaQuery.paddingOf(context).bottom)),
        child: _slidingBar(context),
      ),
    ]);
  }

  Widget _slidingBar(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: VesperColors.surfaceHi,
        borderRadius: BorderRadius.circular(Look.panel),
      ),
      child: SizedBox(
        height: 64,
        child: ListView.builder(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          itemExtent: _itemW,
          itemCount: widget.items.length + 1,
          itemBuilder: (context, i) {
            if (i == widget.items.length) {
              return _SlideItem(item: _profileItem, active: false, onTap: widget.onProfile, focusNode: widget.focusNodeFor?.call('profile'));
            }
            final item = widget.items[i];
            return _SlideItem(item: item, active: widget.selected == item.id, onTap: () => widget.onSelect(item.id), focusNode: widget.focusNodeFor?.call(item.id));
          },
        ),
      ),
    );
  }

  Widget _moreBar(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final shown = _shown;
    final more = _more;
    return Container(
      padding: EdgeInsets.only(bottom: bottom),
      color: Theme.of(context).colorScheme.surfaceContainer.withValues(alpha: lightEffects ? 1 : .9),
      child: SizedBox(
        height: 80,
        child: Row(children: [
          for (final item in shown)
            Expanded(
              child: _BottomItem(item: item, active: widget.selected == item.id, onTap: () => widget.onSelect(item.id), focusNode: widget.focusNodeFor?.call(item.id)),
            ),
          if (more.isNotEmpty)
            Expanded(
              child: _BottomItem(
                item: _moreItem,
                active: more.any((m) => m.id == widget.selected),
                onTap: _openMore,
                focusNode: widget.focusNodeFor?.call('more'),
              ),
            ),
          Expanded(child: _BottomItem(item: _profileItem, active: false, onTap: widget.onProfile, focusNode: widget.focusNodeFor?.call('profile'))),
        ]),
      ),
    );
  }
}

class _SlideItem extends StatelessWidget {
  const _SlideItem({required this.item, required this.active, required this.onTap, this.focusNode});
  final NavItem item;
  final bool active;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        focusNode: focusNode,
        focusRadius: 12,
        focusInset: const EdgeInsets.all(3),
        builder: (context, _, pressed) => AnimatedScale(
          scale: pressed ? .88 : 1,
          duration: const Duration(milliseconds: 120),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Visor(on: active, length: 18),
            const SizedBox(height: 6),
            _NavIcon(item: item, active: active, color: active ? VesperColors.text : Color.lerp(VesperColors.textDim, VesperColors.textFaint, .5)!, size: 21),
            const SizedBox(height: 4),
            Text(item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? VesperColors.text : VesperColors.textFaint,
                )),
          ]),
        ),
      );
}

class _BottomItem extends StatelessWidget {
  const _BottomItem({required this.item, required this.active, required this.onTap, this.focusNode, this.autofocusFallback = false});
  final NavItem item;
  final bool active;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final bool autofocusFallback;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Pressable(
      onTap: onTap,
      focusNode: focusNode,
      autofocusFallback: autofocusFallback,
      focusRadius: 16,
      focusInset: const EdgeInsets.fromLTRB(5, 12, 5, 36),
      builder: (context, hovered, pressed) {
        final layer = s.onSurface.withValues(alpha: pressed ? .10 : (hovered ? .08 : 0));
        return SizedBox(
          height: 80,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 64,
              height: 32,
              decoration: BoxDecoration(
                color: active ? Color.alphaBlend(layer, s.secondaryContainer) : layer,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Center(child: _NavIcon(item: item, active: active, color: active ? s.onSecondaryContainer : s.onSurfaceVariant, size: 24)),
            ),
            const SizedBox(height: 4),
            Text(item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? s.onSurface : s.onSurfaceVariant,
                    )),
          ]),
        );
      },
    );
  }
}


class WindowBar extends StatefulWidget {
  const WindowBar({super.key}) : _layer = false;
  const WindowBar._layer() : _layer = true;
  final bool _layer;

  @override
  State<WindowBar> createState() => _WindowBarState();
}

class _WindowBarState extends State<WindowBar> {
  Route<dynamic>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget._layer) return;
    _route = ModalRoute.of(context);
    WindowBarLayer._own(_route);
  }

  @override
  void dispose() {
    final route = _route;
    if (route != null && !route.isActive) WindowBarLayer._owners.remove(route);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: Layout.windowChrome(context),
        child: Row(children: [
          const Expanded(child: DragToMoveArea(child: SizedBox.expand())),
          if (hasCustomWindowButtons) ...[
            _WinButton(icon: Icons.remove_rounded, onTap: () => windowManager.minimize()),
            _WinButton(
              icon: Icons.crop_square_rounded,
              onTap: () async => await windowManager.isMaximized()
                  ? windowManager.unmaximize()
                  : windowManager.maximize(),
            ),
            _WinButton(icon: Icons.close_rounded, danger: true, onTap: () => windowManager.close()),
          ],
        ]),
      );
}

class WindowBarLayer extends StatefulWidget {
  const WindowBarLayer({super.key, required this.child});
  final Widget child;

  static final pages = _WindowPages();

  static final _owners = <Route<dynamic>>{};

  static void _own(Route<dynamic>? route) {
    if (route != null && _owners.add(route)) pages._changed();
  }

  @override
  State<WindowBarLayer> createState() => _WindowBarLayerState();
}

class _WindowPages extends NavigatorObserver with ChangeNotifier {
  final _list = <Route<dynamic>>[];

  Route<dynamic>? get top => _list.isEmpty ? null : _list.last;

  void _changed() => notifyListeners();

  void _add(Route<dynamic>? route) {
    if (route == null || route is PopupRoute) return;
    _list.add(route);
    notifyListeners();
  }

  void _drop(Route<dynamic>? route) {
    if (route == null) return;
    WindowBarLayer._owners.remove(route);
    if (_list.remove(route)) notifyListeners();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _drop(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _drop(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final at = oldRoute == null ? -1 : _list.indexOf(oldRoute);
    if (at >= 0 && newRoute != null && newRoute is! PopupRoute) {
      WindowBarLayer._owners.remove(oldRoute);
      _list[at] = newRoute;
      notifyListeners();
    } else {
      _drop(oldRoute);
      _add(newRoute);
    }
  }
}

class _WindowBarLayerState extends State<WindowBarLayer> {
  @override
  void initState() {
    super.initState();
    if (!hasCustomWindowButtons) return;
    WindowBarLayer.pages.addListener(_update);
    windowFullScreen.addListener(_update);
  }

  @override
  void dispose() {
    WindowBarLayer.pages.removeListener(_update);
    windowFullScreen.removeListener(_update);
    super.dispose();
  }

  void _update() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!hasCustomWindowButtons) return widget.child;
    final top = WindowBarLayer.pages.top;
    final show = top != null && !WindowBarLayer._owners.contains(top) && !windowFullScreen.value;
    return Stack(fit: StackFit.expand, children: [
      widget.child,
      if (show) const Positioned(top: 0, left: 0, right: 0, child: ExcludeFocus(child: WindowBar._layer())),
    ]);
  }
}

class _WinButton extends StatelessWidget {
  const _WinButton({required this.icon, required this.onTap, this.danger = false});
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 40,
          height: 32,
          color: hovered
              ? (danger ? const Color(0xFFE5383B) : VesperColors.ink.withValues(alpha: .08))
              : Colors.transparent,
          child: Icon(icon, size: 13, color: hovered ? (danger ? Colors.white : VesperColors.text) : Color.lerp(VesperColors.textDim, VesperColors.textFaint, .5)),
        ),
      );
}


class _PlaceholderPage extends StatelessWidget {
  const _PlaceholderPage({required this.item});
  final NavItem item;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(left: Layout.isPhone(context) ? 0 : Layout.railCollapsed),
        child: Center(
          child: FadeSlideIn(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _NavIcon(item: item, active: true, color: VesperColors.textDim, size: 40),
              const SizedBox(height: 18),
              Text(item.label, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -.6)),
              const SizedBox(height: 6),
              Text('Coming soon.', style: TextStyle(color: VesperColors.textDim)),
            ]),
          ),
        ),
      );
}
