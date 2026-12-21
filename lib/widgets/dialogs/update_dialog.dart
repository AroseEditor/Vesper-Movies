import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/theme.dart';
import '../../data/updates/updater.dart';
import '../../dpad/dpad_traversal.dart' show DpadStart;
import '../../core/platform/platform_detector.dart';
import 'torrent_file_dialog.dart' show bytesLabel;

Future<void> showUpdateDialog(BuildContext context) async {
  if (_open) return;
  _open = true;
  Updater.instance.shownThisRun = true;
  try {
    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: .6),
      builder: (_) => const _UpdateDialog(),
    );
  } finally {
    _open = false;
  }
}

bool _open = false;

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog();

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  final _notes = ScrollController();

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent || (key != LogicalKeyboardKey.arrowDown && key != LogicalKeyboardKey.arrowUp) || !_notes.hasClients) {
      return KeyEventResult.ignored;
    }
    final p = _notes.position;
    final to = (p.pixels + p.viewportDimension * .6 * (key == LogicalKeyboardKey.arrowDown ? 1 : -1)).clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((to - p.pixels).abs() < 1) return KeyEventResult.ignored;
    _notes.animateTo(to, duration: const Duration(milliseconds: 200), curve: Curves.easeOutCubic);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final tv = PlatformDetector.isTV();
    return ListenableBuilder(
      listenable: Updater.instance,
      builder: (context, _) {
        final up = Updater.instance;
        final u = up.info;
        final stage = up.stage;
        void close() => Navigator.of(context, rootNavigator: true).pop();

        final String title;
        final List<Widget> body;
        final List<Widget> actions;
        switch (stage) {
          case UpdateStage.downloading || UpdateStage.verifying:
            title = stage == UpdateStage.verifying ? 'Checking the download' : 'Downloading Vesper Movies ${u?.version ?? ''}';
            final total = up.file?.size ?? 0;
            body = [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: stage == UpdateStage.verifying ? null : up.progress,
                  minHeight: 6,
                  backgroundColor: VesperColors.ink.withValues(alpha: .08),
                  color: VesperColors.accent,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                stage == UpdateStage.verifying
                    ? 'Making sure it is exactly the release.'
                    : [
                        if (total > 0) '${bytesLabel(up.received)} of ${bytesLabel(total)}' else bytesLabel(up.received),
                        if (up.progress != null) '${(up.progress! * 100).floor()}%',
                      ].where((s) => s.isNotEmpty).join('  ·  '),
                style: TextStyle(fontSize: 12.5, color: VesperColors.textDim, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ];
            actions = [if (stage == UpdateStage.downloading) TextButton(key: const ValueKey('cancel'), onPressed: up.cancel, child: const Text('Cancel'))];
          case UpdateStage.installing:
            title = Platform.isWindows || Platform.isLinux ? 'Restarting Vesper Movies' : 'Installing';
            body = [
              Row(
                children: [
                  SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: VesperColors.accent)),
                  SizedBox(width: 14),
                  Expanded(child: Text('Putting the new version in place. Vesper Movies closes and opens again by itself.', style: TextStyle(color: VesperColors.textDim, height: 1.45))),
                ],
              ),
            ];
            actions = const [];
          case UpdateStage.handedOver:
            title = 'Almost there';
            body = [
              Text(
                Platform.isAndroid && tv
                    ? 'Android is asking whether to install the update: choose Install. If it first asks to allow installs from Vesper Movies, turn that on, then press Back.'
                    : Platform.isAndroid
                    ? 'Android is asking whether to install the update. Tap Install there. If it asks to allow installs from Vesper Movies first, allow it and come back.'
                    : Platform.isMacOS
                    ? 'The disk image is open. Close Vesper Movies, drag the new Vesper Movies to Applications, then open it again.'
                    : 'The download opened in your browser. Install it from there.',
                style: TextStyle(color: VesperColors.textDim, height: 1.5),
              ),
            ];
            actions = [_primary('Done', close)];
          case UpdateStage.failed:
            title = "The update didn't go through";
            body = [Text(up.error ?? 'Something went wrong.', style: TextStyle(color: VesperColors.textDim, height: 1.5))];
            actions = [
              TextButton(key: const ValueKey('close'), onPressed: close, child: const Text('Close')),
              if (up.newer != null) _primary('Try again', up.update),
            ];
          case UpdateStage.available when u != null:
            title = 'Vesper Movies ${u.version} is ready';
            body = [
              Text(
                ['You have ${up.current}', if (u.date.isNotEmpty) 'released ${u.date}', if ((up.file?.size ?? 0) > 0) bytesLabel(up.file!.size)].join('  ·  '),
                style: TextStyle(fontSize: 12.5, color: VesperColors.textDim),
              ),
              if (u.notes.isNotEmpty) ...[
                const SizedBox(height: 14),
                Flexible(
                  child: Container(
                    constraints: BoxConstraints(maxHeight: (size.height * .34).clamp(90, 280)),
                    padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                    decoration: BoxDecoration(color: VesperColors.ink.withValues(alpha: .04), borderRadius: BorderRadius.circular(14)),
                    child: _scrollbarOnTv(
                      tv,
                      SingleChildScrollView(
                        controller: _notes,
                        child: Text(u.notes, style: TextStyle(fontSize: 13.5, height: 1.5, color: VesperColors.textSoft)),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (Updater.byPhone && up.phoneLink != null) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _PhoneCode(up.phoneLink!),
                    const SizedBox(width: 16),
                    Expanded(child: Text('${up.how}.', style: TextStyle(fontSize: 13, color: VesperColors.textDim, height: 1.45))),
                  ],
                ),
              ] else
                Text('${up.how}.', style: TextStyle(fontSize: 12.5, color: VesperColors.textFaint)),
            ];
            actions = Updater.byPhone ? [
              TextButton(
                key: const ValueKey('skip'),
                onPressed: () {
                  up.skip(u.version);
                  close();
                },
                child: const Text('Skip this version'),
              ),
              _primary('Done', close),
            ] : [
              TextButton(
                key: const ValueKey('skip'),
                onPressed: () {
                  up.skip(u.version);
                  close();
                },
                child: const Text('Skip this version'),
              ),
              TextButton(key: const ValueKey('later'), onPressed: close, child: const Text('Later')),
              _primary('Update', up.update),
            ];
          default:
            title = up.stage == UpdateStage.checking ? 'Checking for updates' : "You're up to date";
            body = [
              Text(
                up.stage == UpdateStage.checking ? 'One moment.' : 'Vesper Movies ${up.current} is the newest version.',
                style: TextStyle(color: VesperColors.textDim, height: 1.5),
              ),
            ];
            actions = [TextButton(key: const ValueKey('close'), onPressed: close, child: const Text('Close'))];
        }

        return PopScope(
          canPop: !up.busy || stage == UpdateStage.checking,
          child: Dialog(
            backgroundColor: VesperColors.surfaceHi,
            insetPadding: EdgeInsets.symmetric(horizontal: size.width < 520 ? 16 : 24, vertical: 24),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _onKey,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(shape: BoxShape.circle, color: VesperColors.accent.withValues(alpha: .14)),
                            child: Icon(stage == UpdateStage.failed ? Icons.error_outline_rounded : Icons.system_update_alt_rounded, color: VesperColors.accent, size: 20),
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.2))),
                        ],
                      ),
                      const SizedBox(height: 14),
                      ...body,
                      const SizedBox(height: 14),
                      if (actions.isNotEmpty)
                        Align(
                          alignment: Alignment.centerRight,
                          child: Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, runSpacing: 4, children: actions),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  static Widget _primary(String label, VoidCallback onTap) => Padding(
    key: ValueKey(label),
    padding: const EdgeInsets.only(left: 4),
    child: DpadStart(
      child: FilledButton(
        style: FilledButton.styleFrom(backgroundColor: VesperColors.accent, foregroundColor: VesperColors.onAccent),
        onPressed: onTap,
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
    ),
  );

  Widget _scrollbarOnTv(bool tv, Widget notes) => tv ? Scrollbar(controller: _notes, thumbVisibility: true, child: notes) : notes;
}

class _PhoneCode extends StatelessWidget {
  const _PhoneCode(this.url);
  final String url;

  static const _size = 132.0;

  @override
  Widget build(BuildContext context) => Container(
    width: _size,
    height: _size,
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
    child: QrImageView(
      data: url,
      errorCorrectionLevel: QrErrorCorrectLevel.M,
      padding: EdgeInsets.zero,
      backgroundColor: Colors.white,
      semanticsLabel: 'QR code for the new version',
    ),
  );
}
