
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/layout.dart';
import '../../core/lean.dart';
import '../../core/platform/platform_detector.dart';
import '../../core/theme.dart';
import '../../data/telegram/telegram.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../widgets/common.dart';
import 'telegram_widgets.dart';

class TgMark extends StatelessWidget {
  const TgMark({super.key, this.size = 56});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * .3),
          color: VesperColors.accent,
        ),
        child: Stack(alignment: Alignment.center, children: [
          Icon(Icons.chat_bubble_rounded, size: size * .58, color: VesperColors.onAccent),
          Padding(padding: EdgeInsets.only(bottom: size * .06), child: Icon(Icons.play_arrow_rounded, size: size * .34, color: VesperColors.accent)),
        ]),
      );
}

class TgSignInCard extends StatefulWidget {
  const TgSignInCard({super.key});

  @override
  State<TgSignInCard> createState() => _TgSignInCardState();
}

class _TgSignInCardState extends State<TgSignInCard> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  bool _started = false;

  final TelegramBackend _tg = Telegram.i;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _started) return;
      _started = true;
      if (_tg.auth.value.step == TgStep.signedOut && !_phoneFirst(context) && _tg.problem.value == null) unawaited(_tg.signInWithQr());
    });
  }

  @override
  void dispose() {
    if (_tg.auth.value.step == TgStep.qr) unawaited(_tg.cancelSignIn());
    _phone.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  static bool _phoneFirst(BuildContext context) => Layout.isPhone(context) && !PlatformDetector.isTV();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_tg.auth, _tg.problem, _tg.busy]),
        builder: (context, _) {
          final a = _tg.auth.value;
          final problem = _tg.problem.value;
          return Container(
            constraints: const BoxConstraints(maxWidth: 860),
            padding: EdgeInsets.all(Layout.isPhone(context) ? 18 : 28),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              color: VesperColors.surface,
            ),
            child: AnimatedSize(
              duration: Lean.time(const Duration(milliseconds: 220)),
              alignment: Alignment.topCenter,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                _body(context, a),
                if (problem != null) ...[
                  const SizedBox(height: 14),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Icon(Icons.error_outline_rounded, size: 18, color: VesperColors.alert),
                    const SizedBox(width: 8),
                    Expanded(child: Text(problem, style: const TextStyle(fontSize: 13, color: VesperColors.alert, height: 1.35))),
                  ]),
                ],
              ]),
            ),
          );
        },
      );

  Widget _body(BuildContext context, TgAuth a) => switch (a.step) {
        TgStep.starting => _waiting('Connecting to Telegram…'),
        TgStep.qr => _qr(context, a.qr!),
        TgStep.phone => _phoneStep(),
        TgStep.code => _codeStep(a),
        TgStep.password => _passwordStep(a),
        _ => _welcome(context),
      };

  Widget _title(String text) => Text(text, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -.5));

  Widget _line(String text) => Text(text, style: TextStyle(fontSize: 13.5, color: VesperColors.textDim, height: 1.45));

  Widget _waiting(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 30),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: VesperColors.accent)),
          const SizedBox(width: 14),
          Text(text, style: TextStyle(fontSize: 14, color: VesperColors.textDim, fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _buttons(List<Widget> buttons) => DpadRail(
        child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          ...buttons,
          if (_tg.busy.value) SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent)),
        ]),
      );

  Widget _welcome(BuildContext context) {
    final phoneFirst = _phoneFirst(context);
    final qr = PillButton(label: 'Show a QR code', icon: Icons.qr_code_2_rounded, primary: !phoneFirst, onTap: () => unawaited(_tg.signInWithQr()));
    final phone = PillButton(label: 'Use phone number', icon: Icons.phone_iphone_rounded, primary: phoneFirst, onTap: _tg.signInWithPhone);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const TgMark(),
      const SizedBox(height: 18),
      _title('Sign in to Telegram'),
      const SizedBox(height: 8),
      _line('Play the videos in your chats and channels in Vesper Movies\'s player, with seeking and resume. '
          'You sign in with your own Telegram account; Vesper Movies only reads, it never sends anything.'),
      const SizedBox(height: 20),
      _buttons(phoneFirst ? [phone, qr] : [qr, phone]),
    ]);
  }

  Widget _qr(BuildContext context, String link) {
    final code = Container(
      width: 232,
      height: 232,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24)),
      child: QrImageView(
        data: link,
        errorCorrectionLevel: QrErrorCorrectLevel.M,
        padding: EdgeInsets.zero,
        backgroundColor: Colors.white,
        semanticsLabel: 'QR code to sign in to Telegram',
      ),
    );
    final steps = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      _title('Scan with your phone'),
      const SizedBox(height: 14),
      for (final (i, s) in const [
        'Open Telegram on your phone',
        'Go to Settings, then Devices',
        'Tap Link Desktop Device and point the phone at this code',
      ].indexed) ...[
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: VesperColors.accent.withValues(alpha: .16)),
            child: Text('${i + 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: VesperColors.accent)),
          ),
          const SizedBox(width: 12),
          Expanded(child: Padding(padding: const EdgeInsets.only(top: 3), child: Text(s, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, height: 1.3)))),
        ]),
        const SizedBox(height: 12),
      ],
      const SizedBox(height: 4),
      _line('The code changes by itself every half minute.'),
      const SizedBox(height: 18),
      _buttons([
        PillButton(label: 'Use phone number', icon: Icons.phone_iphone_rounded, onTap: _tg.signInWithPhone),
        PillButton(label: 'Cancel', icon: Icons.close_rounded, onTap: () => unawaited(_tg.cancelSignIn())),
      ]),
    ]);
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 600
          ? Row(crossAxisAlignment: CrossAxisAlignment.center, children: [code, const SizedBox(width: 32), Expanded(child: steps)])
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Center(child: code), const SizedBox(height: 22), steps]),
    );
  }

  Widget _field(TextEditingController c, {required String hint, required IconData icon, required VoidCallback onSubmit, TextInputType? keyboard, bool obscure = false}) =>
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: TextField(
          controller: c,
          obscureText: obscure,
          keyboardType: keyboard,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.go,
          onSubmitted: (_) => onSubmit(),
          style: const TextStyle(fontSize: 15),
          cursorColor: VesperColors.accent,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: VesperColors.textFaint, fontSize: 14.5),
            prefixIcon: Icon(icon, size: 19, color: VesperColors.textFaint),
            filled: true,
            fillColor: VesperColors.ink.withValues(alpha: .05),
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: VesperColors.ink.withValues(alpha: .08))),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: VesperColors.accent.withValues(alpha: .7), width: 1.5)),
          ),
        ),
      );

  void _sendCode() {
    if (!_tg.busy.value) unawaited(_tg.sendCode(_phone.text));
  }

  Widget _phoneStep() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('Your phone number'),
        const SizedBox(height: 8),
        _line('The one your Telegram account uses, with its country code. Telegram sends a code to your Telegram app.'),
        const SizedBox(height: 18),
        _field(_phone, hint: '+44 7700 900123', icon: Icons.phone_rounded, keyboard: TextInputType.phone, onSubmit: _sendCode),
        const SizedBox(height: 16),
        _buttons([
          PillButton(label: 'Send code', icon: Icons.sms_rounded, primary: true, onTap: _sendCode),
          if (!_phoneFirst(context)) PillButton(label: 'Show a QR code', icon: Icons.qr_code_2_rounded, onTap: () => unawaited(_tg.signInWithQr())),
          PillButton(label: 'Back', icon: Icons.arrow_back_rounded, onTap: () => unawaited(_tg.cancelSignIn())),
        ]),
      ]);

  void _signIn() {
    if (!_tg.busy.value) unawaited(_tg.submitCode(_code.text));
  }

  Widget _codeStep(TgAuth a) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('Enter the code'),
        const SizedBox(height: 8),
        _line('Telegram sent a code ${a.codeVia ?? ''} for ${a.phone ?? 'your number'}.'),
        const SizedBox(height: 18),
        _field(_code, hint: '12345', icon: Icons.password_rounded, keyboard: TextInputType.number, onSubmit: _signIn),
        const SizedBox(height: 16),
        _buttons([
          PillButton(label: 'Sign in', icon: Icons.login_rounded, primary: true, onTap: _signIn),
          PillButton(label: 'Another number', icon: Icons.arrow_back_rounded, onTap: _tg.signInWithPhone),
        ]),
      ]);

  void _checkPassword() {
    if (!_tg.busy.value) unawaited(_tg.submitPassword(_password.text));
  }

  Widget _passwordStep(TgAuth a) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('Your cloud password'),
        const SizedBox(height: 8),
        _line('This account has two-step verification. Enter its password${a.hint != null && a.hint!.isNotEmpty ? ' (hint: ${a.hint})' : ''}. '
            'It goes to Telegram only, and is never kept.'),
        const SizedBox(height: 18),
        _field(_password, hint: 'Password', icon: Icons.lock_outline_rounded, obscure: true, onSubmit: _checkPassword),
        const SizedBox(height: 16),
        _buttons([
          PillButton(label: 'Sign in', icon: Icons.login_rounded, primary: true, onTap: _checkPassword),
          PillButton(label: 'Cancel', icon: Icons.close_rounded, onTap: () => unawaited(_tg.cancelSignIn())),
        ]),
      ]);
}

class TgSignInFooter extends StatelessWidget {
  const TgSignInFooter({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TgProxy?>(
        valueListenable: Telegram.i.proxy,
        builder: (context, proxy, _) => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.shield_outlined, size: 18, color: VesperColors.textDim),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  proxy == null ? 'Telegram blocked where you are? Reach it through a proxy.' : 'Through ${proxy.label}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: VesperColors.textDim),
                ),
              ),
              const SizedBox(width: 10),
              PillButton(label: proxy == null ? 'Add proxy' : 'Proxy', icon: Icons.vpn_lock_rounded, onTap: () => changeTelegramProxy(context)),
            ]),
            const SizedBox(height: 14),
            Text(
              "Vesper Movies isn't made by Telegram. It uses Telegram's API to play the videos in your chats; your sign-in stays on this device.",
              style: TextStyle(fontSize: 12, color: VesperColors.textFaint, height: 1.4),
            ),
          ]),
        ),
      );
}

Future<void> changeTelegramProxy(BuildContext context) async {
  final answer = await askTelegramProxy(context);
  if (answer is TgProxy) {
    await Telegram.i.setProxy(answer);
  } else if (answer is TgRemove) {
    await Telegram.i.setProxy(null);
  }
}

Future<void> changeTelegramAppKey(BuildContext context) async {
  final answer = await askTelegramAppKey(context);
  if (answer is (int, String)) {
    await Telegram.i.setAppKey(answer);
  } else if (answer is TgRemove) {
    await Telegram.i.setAppKey(null);
  }
}
