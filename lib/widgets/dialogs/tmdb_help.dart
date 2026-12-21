import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/nav.dart' show rootNavigatorKey;
import '../../core/theme.dart';
import '../../core/tv_theme.dart' show tvLook;
import '../../data/app_settings.dart';
import '../../data/catalog/tmdb_key.dart';
import '../../data/catalog/tmdb_reach.dart';
import '../../data/net.dart' show EncryptedDns;
import '../../dpad/dpad_traversal.dart' show DpadStart;
import '../../screens/profile/phone_edit_dialog.dart' show showPhoneEditDialog;
import '../common.dart' show showToast;

const tmdbKeyPage = 'https://www.themoviedb.org/settings/api';

void installTmdbHelp() => TmdbReach.handler ??= _onTrouble;

DateTime? _toastUp;

Future<void> _onTrouble(TmdbTrouble trouble) async {
  final nav = rootNavigatorKey.currentState;
  if (nav == null || !nav.mounted) return;
  switch (trouble) {
    case TmdbTrouble.dnsOn:
      _toastUp = DateTime.now().add(const Duration(milliseconds: 4700));
      _toast(
        const Text("Couldn't reach TMDB, so Vesper Movies now looks names up with Cloudflare 1.1.1.1 (Settings > Playback > Network)"),
        icon: Icons.dns_rounded,
        onTap: () {
          final nav = rootNavigatorKey.currentState;
          if (nav != null && nav.mounted) unawaited(_showDnsOn(nav.context));
        },
      );
    case TmdbTrouble.unreachable:
      if (TmdbKey.own.value && !TmdbKey.stale.value) return;
      await _afterToast();
      final nav = rootNavigatorKey.currentState;
      if (nav == null || !nav.mounted) return;
      await showTmdbKeyHelp(nav.context);
    case TmdbTrouble.keyRefused:
      await _afterToast();
      final nav = rootNavigatorKey.currentState;
      if (nav == null || !nav.mounted) return;
      await showTmdbKeyHelp(nav.context, refused: true);
  }
}

Future<void> _afterToast() async {
  final left = _toastUp?.difference(DateTime.now());
  if (left != null && left > Duration.zero) await Future<void>.delayed(left);
}

void _toast(Widget message, {required IconData icon, VoidCallback? onTap}) {
  final overlay = rootNavigatorKey.currentState?.overlay;
  if (overlay == null) return;
  late final OverlayEntry probe;
  var done = false;
  probe = OverlayEntry(
    builder: (context) {
      if (!done) {
        done = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) showToast(context, message, icon: icon, onTap: onTap);
          probe.remove();
        });
      }
      return const SizedBox.shrink();
    },
  );
  overlay.insert(probe);
}

Future<void> _showDnsOn(BuildContext context) => showDialog<void>(
  context: context,
  useRootNavigator: true,
  builder: (ctx) => AlertDialog(
    backgroundColor: VesperColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
    scrollable: true,
    title: const Text('Encrypted DNS is on', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 400,
      child: Text(
        "TMDB, where Vesper Movies looks up films and shows, didn't answer through your network's DNS, so Vesper Movies "
        'turned on Encrypted DNS with Cloudflare 1.1.1.1. It finds TMDB and the other sites Vesper Movies uses privately, '
        "and your network's DNS still answers for its own devices.\n\n"
        'You can change it any time in Settings > Playback > Network.',
        style: TextStyle(color: VesperColors.textDim, height: 1.5),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () {
          AppSettings.dns.set(EncryptedDns.off);
          Navigator.pop(ctx);
        },
        child: const Text('Turn it off'),
      ),
      DpadStart(
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: VesperColors.accent, foregroundColor: VesperColors.onAccent),
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Keep it', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
      ),
    ],
  ),
);

Future<bool> showTmdbKeyHelp(BuildContext context, {bool refused = false}) async {
  final saved = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    barrierColor: Colors.black.withValues(alpha: .6),
    builder: (_) => TmdbKeyHelp(refused: refused),
  );
  if (saved == true) {
    final nav = rootNavigatorKey.currentState;
    if (nav != null && nav.mounted) {
      _toast(const Text('Your TMDB key is used now', style: TextStyle(fontWeight: FontWeight.w600)), icon: Icons.check_circle_rounded);
    }
  }
  return saved == true;
}

class TmdbKeyHelp extends StatefulWidget {
  const TmdbKeyHelp({super.key, this.refused = false});
  final bool refused;

  @override
  State<TmdbKeyHelp> createState() => _TmdbKeyHelpState();
}

class _TmdbKeyHelpState extends State<TmdbKeyHelp> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    TmdbKey.own.addListener(_onOwn);
  }

  @override
  void dispose() {
    TmdbKey.own.removeListener(_onOwn);
    _key.dispose();
    super.dispose();
  }

  void _onOwn() {
    if (mounted && TmdbKey.own.value && !_busy) Navigator.pop(context, true);
  }

  Future<void> _check() async {
    final text = _key.text.trim();
    if (_busy || text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    var saved = false;
    var problem = "TMDB didn't accept that key. Check you copied all of it";
    try {
      saved = await TmdbKey.save(text);
    } catch (_) {
      problem = "Couldn't reach TMDB to check the key. Try again in a moment";
    }
    if (!mounted) return;
    if (saved) return Navigator.pop(context, true);
    setState(() {
      _busy = false;
      _error = problem;
    });
  }

  Future<void> _openKeyPage() async {
    final ok = await launchUrl(Uri.parse(tmdbKeyPage), mode: LaunchMode.externalApplication).catchError((Object _) => false);
    if (!ok && mounted) setState(() => _error = "Couldn't open the browser. The page is themoviedb.org/settings/api");
  }

  @override
  Widget build(BuildContext context) {
    final tv = tvLook;
    final dim = TextStyle(color: VesperColors.textDim, height: 1.45, fontSize: tv ? 15 : 14);
    final why = widget.refused
        ? "Vesper Movies finds films and shows on TMDB (themoviedb.org), and TMDB has stopped taking Vesper Movies's own key. A free key of your own fixes that."
        : 'Vesper Movies finds films and shows on TMDB (themoviedb.org), and your network isn\'t letting it through'
              '${TmdbReach.switchedDns || EncryptedDns.on ? ', even with Encrypted DNS on' : ''}. A free TMDB key of your own often gets through.';
    const how = 'Sign in at themoviedb.org, open Settings > API, and copy your API key or your API Read Access Token.';

    final field = TextField(
      controller: _key,
      enabled: !_busy,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _check(),
      cursorColor: VesperColors.accent,
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(
        hintText: 'Paste your API key or API Read Access Token',
        hintStyle: TextStyle(color: VesperColors.textFaint, fontSize: 14),
        errorText: _error,
        errorMaxLines: 3,
      ),
    );

    final Widget getOne;
    if (tv) {
      getOne = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 128,
          height: 128,
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
          child: QrImageView(
            data: tmdbKeyPage,
            errorCorrectionLevel: QrErrorCorrectLevel.M,
            padding: EdgeInsets.zero,
            backgroundColor: Colors.white,
            semanticsLabel: 'QR code for themoviedb.org/settings/api',
          ),
        ),
        const SizedBox(width: 18),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Scan to get your free key', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: VesperColors.text)),
            const SizedBox(height: 4),
            Text('themoviedb.org/settings/api', style: dim.copyWith(fontSize: 13)),
            const SizedBox(height: 12),
            DpadStart(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : () => showPhoneEditDialog(context),
                icon: const Icon(Icons.smartphone_rounded, size: 18),
                label: const Text('Paste it on your phone'),
              ),
            ),
          ]),
        ),
      ]);
    } else {
      getOne = Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _openKeyPage,
          icon: const Icon(Icons.open_in_new_rounded, size: 17),
          label: const Text('Get a free key at themoviedb.org'),
        ),
      );
    }

    return AlertDialog(
      backgroundColor: VesperColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      scrollable: true,
      title: Row(children: [
        Icon(widget.refused ? Icons.key_off_rounded : Icons.cloud_off_rounded, color: VesperColors.accent, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            widget.refused ? "TMDB isn't taking Vesper Movies's key" : "Still can't reach TMDB",
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
        ),
      ]),
      content: SizedBox(
        width: tv ? 520 : 430,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(why, style: dim),
            const SizedBox(height: 10),
            Text(how, style: dim),
            SizedBox(height: tv ? 16 : 8),
            getOne,
            SizedBox(height: tv ? 10 : 4),
            if (tv) field else DpadStart(child: field),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Not now')),
        TextButton(
          onPressed: _busy || _key.text.trim().isEmpty ? null : _check,
          child: Text(_busy ? 'Checking…' : 'Check and save', style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}
