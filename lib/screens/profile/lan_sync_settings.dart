import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, KeyDownEvent, LogicalKeyboardKey;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/platform/apple_tv.dart';
import '../../core/platform/platform_detector.dart';
import '../../core/platform/tizen_tv.dart';
import '../../core/platform/webos.dart';
import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../data/lan_sync/lan_sync_models.dart';
import '../../dpad/dpad_traversal.dart' show DpadStart;
import '../../widgets/common.dart';
import '../../widgets/m3.dart';
import '../../widgets/tv.dart' show TvButton;

String? _activeOfferDialogKey;

Future<void> showBubbleOfferDialogIfPending(BuildContext context, LanBubbleNode node) async {
  final offer = node.pendingPairOffer.value;
  if (offer == null || offer.isExpired(DateTime.now().millisecondsSinceEpoch)) return;
  final key = '${offer.senderDeviceId}:${offer.confirmCode}';
  if (_activeOfferDialogKey == key) return;
  _activeOfferDialogKey = key;
  try {
    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierColor: Colors.black.withValues(alpha: .65),
      builder: (ctx) => _BubbleOfferDialog(node: node, offer: offer),
    );
  } finally {
    if (_activeOfferDialogKey == key) _activeOfferDialogKey = null;
  }
}

class _BubbleOfferDialog extends StatefulWidget {
  const _BubbleOfferDialog({required this.node, required this.offer});
  final LanBubbleNode node;
  final PendingBubbleOffer offer;

  @override
  State<_BubbleOfferDialog> createState() => _BubbleOfferDialogState();
}

class _BubbleOfferDialogState extends State<_BubbleOfferDialog> {
  bool _busy = false;
  String? _error;

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: VesperColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    insetPadding: const EdgeInsets.all(24),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Padding(
        padding: const EdgeInsets.all(26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Household Bubble Invite', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            Text(
              '${widget.offer.senderDeviceName} (${widget.offer.senderPlatform}) wants to add this device to Bubble ${widget.offer.token.bubbleId}.',
              style: TextStyle(fontSize: 14, color: VesperColors.textSoft, height: 1.4),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: VesperColors.bg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Match code: ', style: TextStyle(color: VesperColors.textDim, fontSize: 13)),
                  Text(
                    widget.offer.confirmCode,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 3,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: Color(0xFFFF6B6B), fontSize: 12.5)),
            ],
            const SizedBox(height: 22),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                DpadStart(
                  child: PillButton(
                    label: _busy ? 'Joining…' : 'Join Bubble',
                    icon: Icons.check_rounded,
                    primary: true,
                    onTap: _busy
                        ? () {}
                        : () async {
                            setState(() {
                              _busy = true;
                              _error = null;
                            });
                            try {
                              await widget.node.acceptPendingPairOffer();
                              if (context.mounted) Navigator.of(context).pop();
                            } catch (e) {
                              if (mounted) {
                                setState(() {
                                  _busy = false;
                                  _error = '$e';
                                });
                              }
                            }
                          },
                  ),
                ),
                PillButton(
                  label: 'Decline',
                  icon: Icons.close_rounded,
                  onTap: _busy
                      ? () {}
                      : () {
                          widget.node.declinePendingPairOffer();
                          Navigator.of(context).pop();
                        },
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class LanSyncSettingsView extends StatefulWidget {
  const LanSyncSettingsView({super.key, this.node, this.canScanQrOverride});

  final LanBubbleNode? node;
  final bool? canScanQrOverride;

  @override
  State<LanSyncSettingsView> createState() => _LanSyncSettingsViewState();
}

class _LanSyncSettingsViewState extends State<LanSyncSettingsView> {
  late final LanBubbleNode _sync = widget.node ?? LanBubbleSync.instance;
  final _nameCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  final _manualCtrl = TextEditingController();
  String? _localIp;
  String? _feedback;
  bool _busy = false;
  bool _showManualLink = false;
  String? _lastOfferSeenKey;

  @override
  void initState() {
    super.initState();
    _nameCtrl.text = _sync.identity.value.deviceName;
    _sync.pendingPairOffer.addListener(_onPendingOfferChanged);
    unawaited(_refreshLocalIp());
    WidgetsBinding.instance.addPostFrameCallback((_) => _onPendingOfferChanged());
  }

  @override
  void dispose() {
    _sync.pendingPairOffer.removeListener(_onPendingOfferChanged);
    _nameCtrl.dispose();
    _tokenCtrl.dispose();
    _manualCtrl.dispose();
    super.dispose();
  }

  void _onPendingOfferChanged() {
    final offer = _sync.pendingPairOffer.value;
    if (offer == null || !mounted) return;
    final key = '${offer.senderDeviceId}:${offer.confirmCode}';
    if (_lastOfferSeenKey == key) return;
    _lastOfferSeenKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(showBubbleOfferDialogIfPending(context, _sync));
    });
  }

  Future<void> _refreshLocalIp() async {
    final ip = await LanBubbleNode.firstLocalIPv4();
    if (mounted) setState(() => _localIp = ip);
  }

  Future<void> _createBubble() async {
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      await _sync.createBubble();
      if (!mounted) return;
      setState(() => _feedback = 'Bubble made. Add devices with Code & QR, or invite a TV nearby below.');
    } catch (e) {
      if (mounted) setState(() => _feedback = 'Could not create bubble: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyInvite() async {
    final token = await _sync.buildInviteToken();
    if (token == null) return;
    await Clipboard.setData(ClipboardData(text: token.encode()));
    if (mounted) setState(() => _feedback = 'Invite link copied.');
  }

  Future<void> _openPinShareDialog() async {
    try {
      final session = await _sync.openPairPinWindow();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        useRootNavigator: true,
        barrierColor: Colors.black.withValues(alpha: .65),
        builder: (ctx) => _PinAndQrShareDialog(node: _sync, initialSession: session, onCopyLink: _copyInvite),
      );
      _sync.closePairPinWindow();
    } catch (e) {
      if (mounted) setState(() => _feedback = 'Could not open pairing code: $e');
    }
  }

  Future<void> _openWebQrPairDialog() async {
    try {
      final session = await _sync.openWebPairSession();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        useRootNavigator: true,
        barrierColor: Colors.black.withValues(alpha: .65),
        builder: (ctx) => _TvWebQrDialog(node: _sync, session: session),
      );
      _sync.closeWebPairSession();
    } catch (e) {
      if (mounted) setState(() => _feedback = 'Could not open phone QR pairing: $e');
    }
  }

  bool get _canScanQr =>
      widget.canScanQrOverride ??
      (!kIsWeb &&
          (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) &&
          !PlatformDetector.isTV() &&
          !AppleTv.isTv &&
          !TizenTv.isTv &&
          !WebOS.isTv);

  Future<void> _openQrScanner() async {
    if (!_canScanQr) return;
    final result = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      barrierColor: Colors.black.withValues(alpha: .78),
      builder: (_) => _QrScannerDialog(node: _sync),
    );
    if (!mounted || result == null) return;
    setState(() => _feedback = result);
  }

  Future<void> _promptPinForPeer({NearbyBubbleBeacon? beacon}) async {
    final hostCtrl = TextEditingController(text: beacon?.endpoint ?? '');
    var digits = '';
    String? dialogErr;
    var submitting = false;

    try {
      final joined = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        barrierColor: Colors.black.withValues(alpha: .65),
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlgState) {
            Future<void> submit() async {
              final target = LanBubbleNode.splitHostPort(hostCtrl.text);
              if (target == null) {
                setDlgState(() => dialogErr = 'Enter peer host or host:port (e.g. 192.168.1.20)');
                return;
              }
              if (digits.length != 6) {
                setDlgState(() => dialogErr = 'Enter all 6 digits shown on your phone or PC');
                return;
              }
              setDlgState(() {
                submitting = true;
                dialogErr = null;
              });
              try {
                await _sync.joinWithPin(host: target.$1, port: target.$2, pin: digits);
                if (ctx.mounted) Navigator.of(ctx).pop(true);
              } catch (e) {
                if (ctx.mounted) {
                  setDlgState(() {
                    submitting = false;
                    dialogErr = '$e'.replaceFirst('HttpException: ', '');
                  });
                }
              }
            }

            void pressDigit(String d) {
              if (submitting || digits.length >= 6) return;
              setDlgState(() {
                digits += d;
                dialogErr = null;
              });
            }

            void backspace() {
              if (submitting || digits.isEmpty) return;
              setDlgState(() => digits = digits.substring(0, digits.length - 1));
            }

            return Focus(
              autofocus: beacon != null,
              onKeyEvent: (_, event) {
                if (event is! KeyDownEvent) return KeyEventResult.ignored;
                final ch = event.character;
                if (ch != null && ch.length == 1 && ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57) {
                  pressDigit(ch);
                  return KeyEventResult.handled;
                }
                if (event.logicalKey == LogicalKeyboardKey.backspace) {
                  backspace();
                  return KeyEventResult.handled;
                }
                if (event.logicalKey == LogicalKeyboardKey.enter && digits.length == 6) {
                  unawaited(submit());
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Dialog(
                backgroundColor: VesperColors.surfaceHi,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                insetPadding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          beacon != null ? 'Join ${beacon.deviceName}' : 'Pair with 6-Digit Code',
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Press Code & QR on a phone or computer already in the bubble, then enter the 6 digits it shows.',
                          style: TextStyle(fontSize: 13, color: VesperColors.textDim, height: 1.35),
                        ),
                        if (beacon == null) ...[
                          const SizedBox(height: 14),
                          TextField(
                            controller: hostCtrl,
                            keyboardType: TextInputType.url,
                            autocorrect: false,
                            decoration: _lanField('Its address (192.168.1.25, or host:port)'),
                          ),
                        ],
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                          decoration: BoxDecoration(
                            color: VesperColors.bg,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _formatSixSlots(digits),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 6,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Center(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              for (var n = 1; n <= 9; n++)
                                _PadDigitButton(label: '$n', onTap: () => pressDigit('$n')),
                              _PadDigitButton(label: 'Clear', onTap: () => setDlgState(() => digits = '')),
                              _PadDigitButton(label: '0', onTap: () => pressDigit('0')),
                              _PadDigitButton(label: '⌫', onTap: backspace),
                            ],
                          ),
                        ),
                        if (dialogErr != null) ...[
                          const SizedBox(height: 12),
                          Text(dialogErr!, style: const TextStyle(color: Color(0xFFFF6B6B), fontSize: 12.5)),
                        ],
                        const SizedBox(height: 18),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            alignment: WrapAlignment.end,
                            children: [
                              PillButton(
                                label: 'Cancel',
                                icon: Icons.close_rounded,
                                onTap: submitting ? () {} : () => Navigator.of(ctx).pop(false),
                              ),
                              DpadStart(
                                child: PillButton(
                                  label: submitting ? 'Joining…' : 'Join Bubble',
                                  icon: Icons.login_rounded,
                                  primary: true,
                                  onTap: submitting ? () {} : submit,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
      if (joined == true && mounted) {
        setState(() => _feedback = 'Joined household bubble.');
      }
    } finally {
      hostCtrl.dispose();
    }
  }

  static String _formatSixSlots(String digits) {
    final buf = StringBuffer();
    for (var i = 0; i < 6; i++) {
      if (i == 3) buf.write(' ');
      buf.write(i < digits.length ? digits[i] : '•');
    }
    return buf.toString();
  }

  Future<void> _sendOffer(UnpairedLanDevice target) async {
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      final code = await _sync.sendPairOfferToDevice(target);
      if (mounted) {
        setState(() => _feedback = 'Sent invite to ${target.deviceName} — press Join on that screen (Code $code).');
      }
    } catch (e) {
      if (mounted) setState(() => _feedback = 'Could not invite ${target.deviceName}: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinWithToken() async {
    final parsed = LanPairingToken.parse(_tokenCtrl.text);
    if (parsed == null) {
      setState(() => _feedback = 'Invalid pairing link. Paste a vysetv://bubble?... invite.');
      return;
    }
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      await _sync.joinBubble(parsed);
      _tokenCtrl.clear();
      if (mounted) setState(() => _feedback = 'Joined bubble ${parsed.bubbleId}.');
    } catch (e) {
      if (mounted) setState(() => _feedback = 'Could not join bubble: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addManualPeer() async {
    try {
      await _sync.addManualPeer(_manualCtrl.text);
      _manualCtrl.clear();
      if (mounted) setState(() => _feedback = 'Saved manual peer endpoint.');
    } catch (e) {
      if (mounted) setState(() => _feedback = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        _sync.config,
        _sync.identity,
        _sync.peers,
        _sync.nearbyBubbles,
        _sync.nearbyUnpairedDevices,
        _sync.pendingPairOffer,
        _sync.status,
        _sync.lastSyncMs,
      ]),
      builder: (context, _) {
        final cfg = _sync.config.value;
        final id = _sync.identity.value;
        final peers = _sync.peers.value;
        final nearbyBubbles = _sync.nearbyBubbles.value;
        final unpaired = _sync.nearbyUnpairedDevices.value;
        final offer = _sync.pendingPairOffer.value;
        final now = DateTime.now().millisecondsSinceEpoch;
        final listenPort = _sync.httpPort > 0 ? _sync.httpPort : cfg.preferredPort;
        final localEndpoint = _localIp != null ? '$_localIp:$listenPort' : 'Port $listenPort';

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _LanSection(
              title: 'LAN Bubble Sync',
              subtitle:
                  'Keeps what you watch, your lists and your settings the same on every Vesper Movies at home, with no server. A device away from home works as usual and catches up when it is back.',
              children: [
                _LanRow(
                  title: 'Sync over the home network',
                  subtitle: _sync.status.value,
                  trailing: _LanSwitch(value: cfg.enabled, onChanged: (v) => unawaited(_sync.setEnabled(v))),
                ),
                _LanRow(
                  title: 'Find devices on the Wi-Fi',
                  subtitle:
                      'Looks for bubbles and TVs nearby (UDP port ${LanBubbleNode.defaultDiscoveryPort}). Off, QR codes and addresses still work.',
                  trailing: _LanSwitch(value: cfg.autoDiscovery, onChanged: (v) => unawaited(_sync.setAutoDiscovery(v))),
                ),
                _LanRow(
                  title: 'This device',
                  subtitle: '${id.deviceName} · ${id.platform} · $localEndpoint',
                  below: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 240,
                        child: TextField(
                          controller: _nameCtrl,
                          decoration: _lanField('Device name'),
                        ),
                      ),
                      _LanButton(
                        label: 'Save name',
                        icon: Icons.check_rounded,
                        onTap: () => unawaited(_sync.setDeviceName(_nameCtrl.text)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (offer != null && !offer.isExpired(now))
              _LanSection(
                title: 'An invite to a bubble',
                subtitle: 'Join it with one press, no typing.',
                children: [
                  _LanRow(
                    title: '${offer.senderDeviceName} (${offer.senderPlatform})',
                    subtitle: 'Bubble ${offer.token.bubbleId} · Match code ${offer.confirmCode}',
                    below: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _LanButton(
                          label: 'Join Bubble',
                          icon: Icons.check_rounded,
                          primary: true,
                          onTap: () => unawaited(_sync.acceptPendingPairOffer()),
                        ),
                        _LanButton(
                          label: 'Decline',
                          icon: Icons.close_rounded,
                          onTap: _sync.declinePendingPairOffer,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            _LanSection(
              title: cfg.paired ? 'Your bubble (${cfg.bubbleId})' : 'Join or start a bubble',
              subtitle: cfg.paired
                  ? 'Add a TV, phone or computer with one press, a 6-digit code or a QR code.'
                  : 'Accept an invite from a phone or computer already in one, scan its QR code, or enter its 6-digit code.',
              children: [
                if (!cfg.paired) ...[
                  _LanRow(
                    title: 'Pair with another device',
                    subtitle: cfg.enabled
                        ? (_canScanQr
                            ? 'Others on the Wi-Fi see this device as "${id.deviceName}". Send it an invite from a phone or computer, or scan a QR code.'
                            : 'Others on the Wi-Fi see this device as "${id.deviceName}". Use Phone QR, a 6-digit code, or accept an invite.')
                        : 'Turn on Sync over the home network above to find bubbles nearby or accept an invite.',
                    below: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        if (_canScanQr)
                          _LanButton(
                            label: 'Scan QR',
                            icon: Icons.qr_code_scanner_rounded,
                            primary: true,
                            onTap: _busy ? null : _openQrScanner,
                          ),
                        _LanButton(
                          label: 'Phone QR',
                          icon: Icons.qr_code_2_rounded,
                          primary: !_canScanQr,
                          onTap: _busy ? null : _openWebQrPairDialog,
                        ),
                        _LanButton(
                          label: '6-Digit Code',
                          icon: Icons.pin_outlined,
                          onTap: _busy ? null : () => unawaited(_promptPinForPeer()),
                        ),
                        _LanButton(
                          label: 'Create Bubble',
                          icon: Icons.add_link_rounded,
                          onTap: _busy ? null : _createBubble,
                        ),
                      ],
                    ),
                  ),
                  if (nearbyBubbles.isNotEmpty)
                    for (final b in nearbyBubbles)
                      _LanRow(
                        title: 'Nearby: ${b.deviceName} (${b.platform})',
                        subtitle: 'Bubble ${b.bubbleId} · ${b.endpoint}${b.inviteOpen ? ' · 6-digit code ready' : ''}',
                        below: _LanButton(
                          label: 'Enter its code',
                          icon: Icons.dialpad_rounded,
                          primary: b.inviteOpen,
                          onTap: _busy ? null : () => unawaited(_promptPinForPeer(beacon: b)),
                        ),
                      ),
                ] else ...[
                  _LanRow(
                    title: 'Add a TV, phone or computer',
                    subtitle: 'Show a 6-digit code and QR code for it, or invite a TV nearby (below).',
                    below: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _LanButton(
                          label: 'Code & QR',
                          icon: Icons.qr_code_2_rounded,
                          primary: true,
                          onTap: _openPinShareDialog,
                        ),
                        if (_canScanQr)
                          _LanButton(
                            label: 'Scan QR',
                            icon: Icons.qr_code_scanner_rounded,
                            onTap: _busy ? null : _openQrScanner,
                          ),
                        _LanButton(
                          label: 'Copy invite link',
                          icon: Icons.copy_rounded,
                          onTap: _copyInvite,
                        ),
                        _LanButton(
                          label: 'Sync now',
                          icon: Icons.sync_rounded,
                          onTap: () => unawaited(_sync.syncAllPeers()),
                        ),
                        _LanButton(
                          label: 'Leave the bubble',
                          icon: Icons.link_off_rounded,
                          onTap: () => unawaited(_sync.leaveBubble()),
                        ),
                      ],
                    ),
                  ),
                  for (final dev in unpaired)
                    _LanRow(
                      title: '${dev.deviceName} (${dev.platform}), not in the bubble',
                      subtitle: '${dev.endpoint} · Ready for an invite',
                      below: _LanButton(
                        label: 'Send an invite',
                        icon: Icons.send_to_mobile_rounded,
                        primary: true,
                        onTap: _busy ? null : () => unawaited(_sendOffer(dev)),
                      ),
                    ),
                ],
                _LanRow(
                  title: _showManualLink ? 'An invite link' : 'Have a vysetv://bubble link?',
                  subtitle: _showManualLink
                      ? 'Only needed where finding devices and QR codes cannot work.'
                      : 'Paste one here to join that bubble.',
                  below: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _LanButton(
                        label: _showManualLink ? 'Hide' : 'Paste a link',
                        icon: _showManualLink ? Icons.expand_less_rounded : Icons.link_rounded,
                        onTap: () => setState(() => _showManualLink = !_showManualLink),
                      ),
                      if (_showManualLink) ...[
                        SizedBox(
                          width: 240,
                          child: TextField(
                            controller: _tokenCtrl,
                            autocorrect: false,
                            decoration: _lanField('vysetv://bubble?… invite link'),
                          ),
                        ),
                        _LanButton(
                          label: 'Join Bubble',
                          icon: Icons.login_rounded,
                          onTap: _busy ? null : _joinWithToken,
                        ),
                      ],
                    ],
                  ),
                ),
                if (_feedback != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(_feedback!, style: TextStyle(color: VesperColors.textSoft, fontSize: 12.5)),
                  ),
              ],
            ),
            _LanSection(
              title: 'What this device syncs',
              subtitle: 'Downloads, saved data and device and profile names always stay here. Turning one off keeps what this device already has.',
              children: [
                for (final cat in LanSyncCategories.all)
                  _LanRow(
                    title: cat.title,
                    subtitle: cat.subtitle,
                    trailing: _LanSwitch(
                      value: !cfg.disabledCategories.contains(cat.id),
                      onChanged: (on) => unawaited(_sync.setCategoryEnabled(cat.id, on)),
                    ),
                  ),
              ],
            ),
            _LanSection(
              title: 'Devices in the bubble (${peers.length})',
              subtitle: 'Add one by its address if your TV or router stops devices finding each other.',
              children: [
                if (peers.isEmpty)
                  const _LanRow(
                    title: 'None found yet',
                    subtitle: 'Open Vesper Movies on another device in the bubble on the same Wi-Fi, or add its address below.',
                  )
                else
                  for (final p in peers)
                    _LanRow(
                      title: '${p.deviceName} (${p.platform})',
                      subtitle: '${p.endpoint} · ${p.isOnline(now) ? 'Here now' : 'Away'}',
                      below: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _LanButton(
                            label: 'Sync',
                            icon: Icons.sync_rounded,
                            onTap: () => unawaited(_sync.syncWithPeer(p)),
                          ),
                          if (p.manual)
                            _LanButton(
                              label: 'Remove',
                              icon: Icons.close_rounded,
                              onTap: () => unawaited(_sync.removeManualPeer(p.endpoint)),
                            ),
                        ],
                      ),
                    ),
                _LanRow(
                  title: 'Add a device by its address',
                  below: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 240,
                        child: TextField(
                          controller: _manualCtrl,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          decoration: _lanField('host:port (192.168.1.50:47832)'),
                        ),
                      ),
                      _LanButton(
                        label: 'Add and sync',
                        icon: Icons.add_rounded,
                        onTap: _addManualPeer,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _PadDigitButton extends StatelessWidget {
  const _PadDigitButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusRadius: 10,
    builder: (_, hovered, focused) => Container(
      width: 68,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: hovered || focused ? VesperColors.ink.withValues(alpha: .2) : VesperColors.bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
    ),
  );
}

class _PinAndQrShareDialog extends StatelessWidget {
  const _PinAndQrShareDialog({required this.node, required this.initialSession, required this.onCopyLink});
  final LanBubbleNode node;
  final LanPairPinSession initialSession;
  final VoidCallback onCopyLink;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<LanPairPinSession?>(
    valueListenable: node.activePairPin,
    builder: (ctx, live, _) {
      final session = live ?? initialSession;
      return Dialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: LayoutBuilder(
              builder: (_, box) {
                final wide = box.maxWidth >= 460;
                final joinHost = session.token.host;
                final joinUrl = (joinHost != null && joinHost.isNotEmpty)
                    ? 'http://$joinHost:${session.token.port ?? LanBubbleNode.defaultHttpPort}/join?c=${session.pin}'
                    : session.token.encode();
                final qr = Container(
                  width: 170,
                  height: 170,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                  child: QrImageView(
                    data: joinUrl,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                    padding: EdgeInsets.zero,
                    backgroundColor: Colors.white,
                  ),
                );
                final info = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Pair Another Device', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 8),
                    Text(
                      'Scan the QR with your phone camera to join in one tap, or enter this code inside Vesper Movies:',
                      style: TextStyle(fontSize: 13.5, color: VesperColors.textDim, height: 1.4),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      session.formattedPin,
                      style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 4,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Host: ${session.token.host ?? 'LAN'}:${session.token.port ?? LanBubbleNode.defaultHttpPort} · ${session.remainingAttempts} tries left',
                      style: TextStyle(fontSize: 12.5, color: VesperColors.textDim),
                    ),
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        PillButton(label: 'Copy Link', icon: Icons.copy_rounded, onTap: onCopyLink),
                        DpadStart(
                          child: PillButton(
                            label: 'Done',
                            icon: Icons.check_rounded,
                            primary: true,
                            onTap: () => Navigator.of(ctx).pop(),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
                if (wide) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [qr, const SizedBox(width: 24), Expanded(child: info)],
                  );
                }
                return Column(mainAxisSize: MainAxisSize.min, children: [qr, const SizedBox(height: 18), info]);
              },
            ),
          ),
        ),
      );
    },
  );
}

class _TvWebQrDialog extends StatelessWidget {
  const _TvWebQrDialog({required this.node, required this.session});
  final LanBubbleNode node;
  final WebPairSession session;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([node.config, node.activeWebPair]),
    builder: (ctx, _) {
      final paired = node.config.value.paired;
      return Dialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: LayoutBuilder(
              builder: (_, box) {
                final wide = box.maxWidth >= 460;
                final qr = Container(
                  width: 180,
                  height: 180,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                  child: QrImageView(
                    data: session.url,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                    padding: EdgeInsets.zero,
                    backgroundColor: Colors.white,
                  ),
                );
                final info = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      paired ? 'Connected!' : 'Scan with Phone Camera',
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      paired
                          ? 'This TV has joined your household bubble (${node.config.value.bubbleId}).'
                          : 'Copy the invite link on your phone, scan this QR with your phone camera, and paste it in the browser — zero typing on TV.',
                      style: TextStyle(fontSize: 13.5, color: VesperColors.textDim, height: 1.4),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      session.url,
                      style: TextStyle(fontSize: 12.5, color: VesperColors.textSoft, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 18),
                    DpadStart(
                      child: PillButton(
                        label: paired ? 'Done' : 'Close',
                        icon: Icons.check_rounded,
                        primary: true,
                        onTap: () => Navigator.of(ctx).pop(),
                      ),
                    ),
                  ],
                );
                if (wide) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [qr, const SizedBox(width: 24), Expanded(child: info)],
                  );
                }
                return Column(mainAxisSize: MainAxisSize.min, children: [qr, const SizedBox(height: 18), info]);
              },
            ),
          ),
        ),
      );
    },
  );
}

class _QrScannerDialog extends StatefulWidget {
  const _QrScannerDialog({required this.node});
  final LanBubbleNode node;

  @override
  State<_QrScannerDialog> createState() => _QrScannerDialogState();
}

class _QrScannerDialogState extends State<_QrScannerDialog> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _handling = false;
  bool _torchOn = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_handling) return;
    final raw = capture.barcodes.map((b) => b.rawValue).whereType<String>().firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');
    if (raw.isEmpty) return;
    setState(() {
      _handling = true;
      _error = null;
    });
    try {
      final msg = await widget.node.pairFromScannedQr(raw);
      if (!mounted) return;
      Navigator.of(context).pop(msg);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _handling = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: VesperColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    insetPadding: const EdgeInsets.all(20),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Scan Vesper Movies QR Code', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(
              'Point your camera at "Code & QR" on a paired PC/phone or "Phone QR" on a TV.',
              style: TextStyle(fontSize: 13, color: VesperColors.textDim, height: 1.35),
            ),
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: AspectRatio(
                aspectRatio: 1.0,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileScanner(
                      controller: _controller,
                      onDetect: _onDetect,
                      errorBuilder: (_, error) => Container(
                        color: VesperColors.bg,
                        padding: const EdgeInsets.all(20),
                        alignment: Alignment.center,
                        child: Text(
                          'Camera unavailable (${error.errorCode.name}). Use 6-Digit Code or Paste Link instead.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: VesperColors.textDim, fontSize: 13),
                        ),
                      ),
                    ),
                    if (_handling)
                      Container(
                        color: Colors.black.withValues(alpha: .55),
                        alignment: Alignment.center,
                        child: const CircularProgressIndicator(),
                      ),
                  ],
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: Color(0xFFFF6B6B), fontSize: 12.5)),
            ],
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                PillButton(
                  label: _torchOn ? 'Flash Off' : 'Flashlight',
                  icon: _torchOn ? Icons.flash_off_rounded : Icons.flash_on_rounded,
                  onTap: () async {
                    try {
                      await _controller.toggleTorch();
                      if (mounted) setState(() => _torchOn = !_torchOn);
                    } catch (_) {}
                  },
                ),
                const SizedBox(width: 10),
                DpadStart(
                  child: PillButton(
                    label: 'Cancel',
                    icon: Icons.close_rounded,
                    primary: true,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _LanSection extends StatelessWidget {
  const _LanSection({required this.title, required this.children, this.subtitle});
  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 34),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: tvLook
              ? Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)
              : const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -.4),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 5),
          Text(subtitle!, style: TextStyle(fontSize: 13, color: VesperColors.textDim)),
        ],
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            color: VesperColors.surface,
            borderRadius: BorderRadius.circular(18),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: VesperColors.stroke),
                children[i],
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _LanRow extends StatelessWidget {
  const _LanRow({required this.title, this.subtitle, this.trailing, this.below});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? below;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 4),
                    Text(subtitle!, style: TextStyle(fontSize: 13, color: VesperColors.textDim, height: 1.35)),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 14), trailing!],
          ],
        ),
        if (below != null) ...[const SizedBox(height: 12), below!],
      ],
    ),
  );
}

InputDecoration _lanField(String label) => InputDecoration(
  labelText: label,
  isDense: true,
  filled: true,
  fillColor: VesperColors.ink.withValues(alpha: .05),
  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
);

class _LanButton extends StatelessWidget {
  const _LanButton({required this.label, required this.icon, required this.onTap, this.primary = false});
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final tap = onTap ?? () {};
    if (!classicLook) {
      if (tvLook) return primary ? TvButton(icon: icon, label: label, onTap: tap) : TvButton.outlined(icon: icon, label: label, onTap: tap);
      return M3Button(icon: icon, label: label, onTap: tap, kind: primary ? M3Kind.filled : M3Kind.tonal);
    }
    final idle = onTap == null;
    return Pressable(
      onTap: tap,
      builder: (context, hovered, pressed) {
        final fg = primary ? VesperColors.onPill : (idle ? VesperColors.textDim : VesperColors.text);
        return AnimatedScale(
          scale: pressed ? .95 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.fromLTRB(14, 11, 18, 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: primary ? VesperColors.pill(hovered, rest: const Color(0xFFF1F1F5), lit: Colors.white) : VesperColors.ink.withValues(alpha: hovered ? .14 : .07),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 7),
              Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg)),
            ]),
          ),
        );
      },
    );
  }
}

class _LanSwitch extends StatelessWidget {
  const _LanSwitch({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => classicLook
      ? Pressable(
          onTap: () => onChanged(!value),
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 48,
            height: 28,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: value ? VesperColors.accent : VesperColors.ink.withValues(alpha: hovered ? .22 : .14),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 200),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 22,
                height: 22,
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              ),
            ),
          ),
        )
      : M3Switch(value: value, onChanged: onChanged);
}
