
import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/telegram/telegram.dart';
import '../../data/telegram/telegram_keys.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../widgets/common.dart';
import 'telegram_play.dart';
import 'telegram_sign_in.dart';

class TelegramSettingsView extends StatefulWidget {
  const TelegramSettingsView({super.key});

  @override
  State<TelegramSettingsView> createState() => _TelegramSettingsViewState();
}

class _TelegramSettingsViewState extends State<TelegramSettingsView> {
  @override
  void initState() {
    super.initState();
    unawaited(Telegram.i.start());
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), color: VesperColors.surface),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const TgMark(size: 48),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Stream from Telegram', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text(
                  'Sign in with your Telegram account, then play the videos and video files in your chats and channels '
                  'in Vesper Movies\'s player, with seeking. You can also paste a t.me link to a post into Search.',
                  style: TextStyle(fontSize: 13, color: VesperColors.textDim, height: 1.4),
                ),
                const SizedBox(height: 14),
                PillButton(label: 'Open Telegram', icon: Icons.arrow_forward_rounded, primary: true, onTap: () => unawaited(openTelegram(context))),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 18),
        const TgOptions(),
      ]);
}

Future<void> showTelegramOptions(BuildContext context) => showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: VesperColors.surfaceHi,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              const Text('Telegram', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 16),
              const TgOptions(inBox: true),
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done'))),
            ]),
          ),
        ),
      ),
    );

class TgOptions extends StatelessWidget {
  const TgOptions({super.key, this.inBox = false});

  final bool inBox;

  @override
  Widget build(BuildContext context) {
    final tg = Telegram.i;
    return ListenableBuilder(
      listenable: Listenable.merge([tg.auth, tg.proxy, tg.ownKey]),
      builder: (context, _) {
        final a = tg.auth.value;
        final proxy = tg.proxy.value;
        final own = tg.ownKey.value;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _Row(
            icon: Icons.person_outline_rounded,
            title: a.signedIn ? 'Signed in as ${a.name}' : 'Not signed in',
            body: a.signedIn
                ? (a.username == null || a.username!.isEmpty ? 'Your sign-in stays on this device.' : '@${a.username} · your sign-in stays on this device.')
                : a.step == TgStep.noKey
                    ? 'Telegram needs an app key first (below).'
                    : 'Sign in with a QR code or your phone number.',
            button: a.signedIn
                ? PillButton(label: 'Sign out', icon: Icons.logout_rounded, onTap: () => unawaited(_signOut(context)))
                : inBox || a.step == TgStep.noKey
                    ? null
                    : PillButton(label: 'Sign in', icon: Icons.login_rounded, onTap: () => unawaited(openTelegram(context))),
          ),
          _Row(
            icon: Icons.vpn_lock_rounded,
            title: proxy == null ? 'No proxy' : proxy.label,
            body: proxy == null ? 'Telegram blocked where you are? Reach it through an MTProxy or a SOCKS5 proxy.' : 'Telegram is reached through this proxy.',
            button: PillButton(label: proxy == null ? 'Add proxy' : 'Change', icon: proxy == null ? Icons.add_rounded : Icons.edit_rounded, onTap: () => unawaited(changeTelegramProxy(context))),
          ),
          _Row(
            icon: Icons.key_rounded,
            title: own ? 'Your own app key' : (hasBuiltInTelegramKey ? "Vesper Movies's app key" : 'No app key in this build'),
            body: own
                ? 'Telegram knows this device as your own app. Changing the key signs you out.'
                : hasBuiltInTelegramKey
                    ? 'You can use your own from my.telegram.org instead.'
                    : 'Get one free at my.telegram.org (API development tools) and enter it here.',
            button: PillButton(label: own ? 'Change' : 'Use your own', icon: Icons.key_rounded, onTap: () => unawaited(changeTelegramAppKey(context))),
          ),
        ]);
      },
    );
  }

  static Future<void> _signOut(BuildContext context) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: const Text('Sign out of Telegram?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: Text('Vesper Movies forgets this sign-in and what you were watching. Your chats stay in Telegram.', style: TextStyle(fontSize: 13.5, color: VesperColors.textDim)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Cancel', style: TextStyle(color: VesperColors.textDim))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out', style: TextStyle(color: VesperColors.alert, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    if (yes == true) await Telegram.i.signOut();
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, required this.body, this.button});
  final IconData icon;
  final String title;
  final String body;
  final Widget? button;

  @override
  Widget build(BuildContext context) {
    final text = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
      const SizedBox(height: 3),
      Text(body, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim, height: 1.35)),
    ]);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), color: VesperColors.ink.withValues(alpha: .04)),
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 420 || Layout.isPhone(context);
          final lead = Icon(icon, size: 20, color: VesperColors.textDim);
          if (narrow) {
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [lead, const SizedBox(width: 12), Expanded(child: text)]),
              if (button != null) ...[const SizedBox(height: 12), DpadRail(child: button!)],
            ]);
          }
          return Row(children: [
            lead,
            const SizedBox(width: 14),
            Expanded(child: text),
            if (button != null) ...[const SizedBox(width: 12), button!],
          ]);
        },
      ),
    );
  }
}
