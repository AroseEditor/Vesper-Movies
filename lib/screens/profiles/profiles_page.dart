import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/app_settings.dart';
import '../../data/profiles/profiles.dart';
import '../../dpad/dpad_root.dart' show backBindings;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/input_mode_tracker.dart' show InputMode, InputModeTracker;
import '../../widgets/common.dart';
import '../shell/floating.dart' show FloatingLayer;
import '../shell/shell.dart' show AppShell;
import 'profile_switch.dart';
import '../../core/look.dart';

class WhoIsWatchingPage extends StatefulWidget {
  const WhoIsWatchingPage({super.key, this.atStart = false, this.then});
  final bool atStart;
  final Widget Function()? then;

  @override
  State<WhoIsWatchingPage> createState() => _WhoIsWatchingPageState();
}

class _WhoIsWatchingPageState extends State<WhoIsWatchingPage> {
  bool _manage = false;

  String? _switching;
  final _first = FocusNode(debugLabel: "Who's watching: the profile in use");

  @override
  void initState() {
    super.initState();
    _focusFirst();
  }

  @override
  void dispose() {
    _first.dispose();
    super.dispose();
  }

  void _focusFirst() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && InputModeTracker.currentMode == InputMode.keyboard && _first.canRequestFocus) _first.requestFocus();
  });

  List<Profile> get _profiles {
    final l = Profiles.list.value;
    if (l.isNotEmpty) return l;
    return [Profile(id: '', name: _youName, color: 0)];
  }

  String get _youName {
    final n = AppSettings.displayName.value.trim();
    return n.isEmpty || n == 'Guest' ? 'You' : n;
  }

  static Route<void> _fade(Widget page) => PageRouteBuilder(
    transitionDuration: const Duration(milliseconds: 450),
    pageBuilder: (_, _, _) => page,
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: CurvedAnimation(parent: a, curve: Curves.easeOutCubic), child: child),
  );

  void _goOn() {
    final next = widget.then;
    if (next == null) {
      Navigator.of(context).maybePop();
      return;
    }
    Navigator.of(context).pushReplacement(_fade(next()));
  }

  void _home() {
    Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(_fade(const AppShell()), (_) => false);
    WidgetsBinding.instance.addPostFrameCallback((_) => FloatingLayer.attach());
  }

  Future<void> _pick(Profile p) async {
    if (_switching != null) return;
    if (_manage) return _edit(p);
    if (p.id.isEmpty || p.id == Profiles.active.value) return _goOn();
    try {
      await _switchTo(p);
    } catch (e) {
      debugPrint('Profiles: switching: $e');
      if (!mounted) return;
      setState(() => _switching = null);
      showToast(context, Text("Couldn't switch to ${p.name}", style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      return;
    }
    if (mounted) _home();
  }

  Future<void> _switchTo(Profile p) async {
    setState(() => _switching = p.name);
    final shown = DateTime.now();
    try {
      await switchProfile(p.id);
    } finally {
      final left = const Duration(milliseconds: 650) - DateTime.now().difference(shown);
      if (left > Duration.zero) await Future<void>.delayed(left);
    }
  }

  Future<void> _add() async {
    if (_switching != null) return;
    await showDialog<String>(context: context, useRootNavigator: true, builder: (_) => _ProfileDialog(youName: _youName));
    if (mounted) setState(() {});
  }

  Future<void> _edit(Profile p) async {
    if (_switching != null) return;
    if (p.id.isEmpty) return _add();
    final did = await showDialog<String>(context: context, useRootNavigator: true, builder: (_) => _ProfileDialog(profile: p, youName: _youName));
    if (!mounted) return;
    if (did == 'remove') await _remove(p);
    if (mounted) setState(() {});
  }

  Future<void> _remove(Profile p) async {
    if (p.id != Profiles.active.value) {
      await Profiles.remove(p.id);
      return;
    }
    final other = Profiles.list.value.where((x) => x.id != p.id).firstOrNull;
    if (other == null) return;
    await _switchTo(other);
    await Profiles.remove(p.id);
    if (!mounted) return;
    setState(() {
      _switching = null;
      _manage = false;
    });
    if (widget.then == null) _home();
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final tv = tvLook;
    final size = phone ? 96.0 : (tv ? 140.0 : 128.0);
    return CallbackShortcuts(
      bindings: backBindings(() {
        if (_switching != null) return;
        if (_manage) {
          setState(() => _manage = false);
        } else {
          _goOn();
        }
      }),
      child: Material(
        color: VesperColors.bg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
              ),
            ),
            SafeArea(
              child: ValueListenableBuilder<List<Profile>>(
                valueListenable: Profiles.list,
                builder: (context, _, _) {
                  final profiles = _profiles;
                  final more = Profiles.list.value.length < Profiles.most;
                  return Center(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.symmetric(horizontal: phone ? 18 : 48, vertical: tv ? 20 : 30),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Image.asset('assets/brand/vesper_movies_mark.png', width: phone ? 36 : (tv ? 42 : 46), height: phone ? 36 : (tv ? 42 : 46)),
                          SizedBox(height: phone ? 18 : (tv ? 14 : 26)),
                          Text(
                            _manage ? 'Manage profiles' : "Who's watching?",
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: phone ? 28 : (tv ? 40 : 40), fontWeight: FontWeight.w800, letterSpacing: -1, color: VesperColors.text),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            _manage
                                ? 'Pick a profile to rename it, change its colour or remove it'
                                : 'Everyone gets their own Continue watching, lists, settings and Trakt, Simkl and AniList',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: tv ? 15 : 14, color: VesperColors.textDim, height: 1.35),
                          ),
                          SizedBox(height: phone ? 34 : (tv ? 34 : 46)),
                          DpadRail(
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: phone ? 18 : (tv ? 34 : 30),
                              runSpacing: 24,
                              children: [
                                for (final p in profiles)
                                  _Tile(
                                    name: p.name,
                                    color: Color(Profiles.colors[p.color % Profiles.colors.length]),
                                    size: size,
                                    inUse: p.id.isEmpty || p.id == Profiles.active.value,
                                    editing: _manage,
                                    focusNode: p.id.isEmpty || p.id == Profiles.active.value ? _first : null,
                                    onTap: () => _pick(p),
                                    onHold: () => _edit(p),
                                  ),
                                if (more) _Tile(name: 'Add profile', size: size, add: true, onTap: _add),
                              ],
                            ),
                          ),
                          SizedBox(height: phone ? 34 : (tv ? 30 : 46)),
                          DpadRail(
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                PillButton(
                                  icon: _manage ? Icons.check_rounded : Icons.edit_outlined,
                                  label: _manage ? 'Done' : 'Manage profiles',
                                  onTap: () => setState(() => _manage = !_manage),
                                ),
                                if (_manage && Profiles.list.value.length > 1)
                                  ValueListenableBuilder<bool>(
                                    valueListenable: Profiles.ask,
                                    builder: (context, ask, _) => PillButton(
                                      icon: ask ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                                      label: 'Ask when Vesper Movies opens',
                                      onTap: () => Profiles.setAsk(!ask),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (tv && !_manage) ...[
                            const SizedBox(height: 14),
                            Text('Hold OK on a profile to change it', style: TextStyle(fontSize: 13, color: VesperColors.textFaint)),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            IgnorePointer(
              ignoring: _switching == null,
              child: AnimatedOpacity(
                opacity: _switching == null ? 0 : 1,
                duration: const Duration(milliseconds: 220),
                child: ColoredBox(
                  color: VesperColors.bg.withValues(alpha: .94),
                  child: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      SizedBox.square(dimension: tv ? 40 : 34, child: CircularProgressIndicator(strokeWidth: 3, color: VesperColors.accent)),
                      const SizedBox(height: 22),
                      Text(
                        _switching == null ? '' : 'Switching to ${_switching!}',
                        style: TextStyle(fontSize: tv ? 22 : 19, fontWeight: FontWeight.w700, color: VesperColors.text),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.name,
    required this.size,
    required this.onTap,
    this.onHold,
    this.color,
    this.inUse = false,
    this.editing = false,
    this.add = false,
    this.focusNode,
  });
  final String name;
  final Color? color;
  final double size;
  final bool inUse;
  final bool editing;
  final bool add;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  final VoidCallback? onHold;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * .16);
    return Pressable(
      onTap: onTap,
      onLongPress: onHold,
      focusNode: focusNode,
      tooltip: add ? 'Add profile' : (editing ? 'Edit $name' : name),
      focusRadius: size * .16,
      focusInset: const EdgeInsets.only(bottom: 38),
      builder: (context, hovered, pressed) => SizedBox(
        width: size,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              scale: pressed ? .96 : (hovered ? 1.07 : 1),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: add ? VesperColors.ink.withValues(alpha: hovered ? .12 : .05) : null,
                  borderRadius: radius,
                  gradient: add || color == null
                      ? null
                      : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color.lerp(color, Colors.white, .12)!, Color.lerp(color, Colors.black, .38)!]),
                ),
                alignment: Alignment.center,
                child: add
                    ? Icon(Icons.add_rounded, size: size * .4, color: hovered ? VesperColors.text : VesperColors.textDim)
                    : Stack(fit: StackFit.expand, alignment: Alignment.center, children: [
                        if (!editing) Center(child: Text(
                          name.characters.first.toUpperCase(),
                          style: TextStyle(
                            fontSize: size * .46,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        )),
                        if (editing)
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .35), borderRadius: radius),
                              child: Center(
                                child: Container(
                                  width: size * .42,
                                  height: size * .42,
                                  decoration: BoxDecoration(shape: BoxShape.circle, color: Look.fill),
                                  child: Icon(Icons.edit_rounded, size: size * .2, color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                      ]),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 26,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: size >= 140 ? 16.5 : 15,
                  fontWeight: hovered || inUse ? FontWeight.w700 : FontWeight.w500,
                  color: hovered ? VesperColors.text : (inUse ? VesperColors.text.withValues(alpha: .85) : VesperColors.textDim),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileDialog extends StatefulWidget {
  const _ProfileDialog({this.profile, required this.youName});
  final Profile? profile;
  final String youName;

  @override
  State<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<_ProfileDialog> {
  late final _name = TextEditingController(text: widget.profile?.name ?? '');
  late int _color = widget.profile?.color ?? (Profiles.list.value.length.clamp(1, Profiles.colors.length - 1));
  bool _copy = true;
  bool _busy = false;

  bool get _new => widget.profile == null;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    setState(() => _busy = true);
    if (_new) {
      final keys = {for (final k in AppSettings.keys) if (!k.startsWith('profile.')) k};
      await Profiles.add(name, color: _color, copySettings: _copy, settingKeys: keys, youName: widget.youName);
    } else {
      await Profiles.rename(widget.profile!.id, name: name.isEmpty ? null : name, color: _color);
    }
    if (mounted) Navigator.of(context).pop('saved');
  }

  Future<void> _remove() async {
    final p = widget.profile!;
    final inUse = p.id == Profiles.active.value;
    final other = Profiles.list.value.where((x) => x.id != p.id).firstOrNull;
    final sure = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (context) => _Box(
        title: 'Remove ${p.name}?',
        body: [
          Text(
            [
              'Its Continue watching, lists, history, settings and sign-ins go with it. This can\'t be undone.',
              if (inUse && other != null) 'You\'re watching as ${p.name} now, so Vesper Movies switches to ${other.name} first.',
            ].join('\n\n'),
            style: TextStyle(color: VesperColors.textDim, height: 1.4),
          ),
        ],
        actions: [
          PillButton(icon: Icons.close_rounded, label: 'Keep it', onTap: () => Navigator.of(context).pop(false)),
          PillButton(primary: true, icon: Icons.delete_outline_rounded, label: 'Remove', onTap: () => Navigator.of(context).pop(true)),
        ],
      ),
    );
    if (sure == true && mounted) Navigator.of(context).pop('remove');
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final from = Profiles.current?.name ?? widget.youName;
    final canRemove = p != null && Profiles.list.value.length > 1;
    return _Box(
      title: _new ? 'Add a profile' : 'Edit ${p!.name}',
      body: [
        TextField(
          controller: _name,
          maxLength: 20,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Name', counterText: ''),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 18),
        Text('Colour', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VesperColors.textDim)),
        const SizedBox(height: 10),
        DpadRail(
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (var i = 0; i < Profiles.colors.length; i++)
              Pressable(
                tooltip: 'Colour ${i + 1}',
                focusRadius: 99,
                onTap: () => setState(() => _color = i),
                builder: (context, hovered, _) => Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: Color(Profiles.colors[i]),
                    shape: BoxShape.circle,
                  ),
                  child: i == _color ? const Icon(Icons.check_rounded, size: 18, color: Colors.white) : null,
                ),
              ),
          ]),
        ),
        if (_new) ...[
          const SizedBox(height: 18),
          Pressable(
            onTap: () => setState(() => _copy = !_copy),
            focusRadius: 10,
            builder: (context, hovered, _) => Row(children: [
              Icon(_copy ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, color: _copy ? VesperColors.accent : VesperColors.textDim),
              const SizedBox(width: 10),
              Expanded(
                child: Text("Start with $from's settings and addons (not their history or sign-ins)",
                    style: TextStyle(fontSize: 13.5, color: hovered ? VesperColors.text : VesperColors.textDim)),
              ),
            ]),
          ),
        ],
      ],
      actions: [
        if (canRemove) PillButton(icon: Icons.delete_outline_rounded, label: 'Remove', onTap: _remove),
        PillButton(icon: Icons.close_rounded, label: 'Cancel', onTap: () => Navigator.of(context).pop()),
        PillButton(primary: true, icon: Icons.check_rounded, label: _new ? 'Add' : 'Save', onTap: _save),
      ],
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.title, required this.body, required this.actions});
  final String title;
  final List<Widget> body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: VesperColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
    content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: body)),
    actions: [DpadRail(child: Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.end, children: actions))],
  );
}

Future<void> openProfiles(BuildContext context) => Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
  transitionDuration: const Duration(milliseconds: 320),
  reverseTransitionDuration: const Duration(milliseconds: 220),
  pageBuilder: (_, _, _) => const WhoIsWatchingPage(),
  transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
));
