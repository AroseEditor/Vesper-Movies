import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/sync/sync_source.dart' show SyncSource;
import '../../data/backup/settings_backup.dart';
import '../../data/lan_sync/lan_bubble_sync.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail, DpadStart;
import '../../widgets/common.dart';
import '../../widgets/m3.dart';
import '../../widgets/section_chrome.dart' show FilterChipPill;
import '../../widgets/tv.dart' show TvButton;

class BackupSettingsView extends StatefulWidget {
  const BackupSettingsView({
    super.key,
    this.service,
    this.lanNode,
    this.sources,
  });

  final VesperBackupService? service;
  final LanBubbleNode? lanNode;
  final List<SyncSource>? sources;

  @override
  State<BackupSettingsView> createState() => _BackupSettingsViewState();
}

class _BackupSettingsViewState extends State<BackupSettingsView> {
  VesperBackupService get _svc => widget.service ?? VesperBackupService.instance;
  LanBubbleNode get _node => widget.lanNode ?? LanBubbleSync.instance;

  Set<String> _exportScopes = Set<String>.from(VesperBackupScopes.fullNoCredentialsPreset);
  List<VesperBackupFileInfo> _files = const [];
  String _folderPath = '';
  bool _loadingFiles = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _svc.revision.addListener(_refreshFiles);
    unawaited(_refreshFiles());
  }

  @override
  void dispose() {
    _svc.revision.removeListener(_refreshFiles);
    super.dispose();
  }

  Future<void> _refreshFiles() async {
    try {
      final dir = await _svc.backupDirectory();
      final list = await _svc.listLocalBackups();
      if (!mounted) return;
      setState(() {
        _folderPath = dir.path;
        _files = list;
        _loadingFiles = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingFiles = false);
    }
  }

  void _toast(String msg, {IconData icon = Icons.check_circle_outline_rounded}) {
    if (!mounted) return;
    showToast(context, Text(msg, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: icon);
  }

  void _applyPreset(Set<String> preset) {
    setState(() => _exportScopes = Set<String>.from(preset));
  }

  Future<VesperBackupDocument> _buildExportDoc() {
    if (_exportScopes.isEmpty) {
      throw const FormatException('Select at least one category to back up.');
    }
    return _svc.exportDocument(
      scopes: _exportScopes,
      sources: widget.sources,
      lanNode: _node,
    );
  }

  Future<void> _saveBackupFile({bool askCustomPath = false}) async {
    if (_busy) return;
    if (_exportScopes.isEmpty) {
      _toast('Select at least one scope below first.', icon: Icons.info_outline_rounded);
      return;
    }

    String? customPath;
    if (askCustomPath) {
      final stamp = _formatStamp(DateTime.now());
      final sep = Platform.pathSeparator;
      final suggested = _folderPath.isNotEmpty ? '$_folderPath${sep}vysetv-backup-$stamp.json' : 'vysetv-backup-$stamp.json';
      customPath = await _promptPathDialog(
        title: 'Save Backup As',
        subtitle: 'Enter the full destination path for your .json backup file.',
        initialValue: suggested,
        confirmLabel: 'Save',
      );
      if (customPath == null || customPath.trim().isEmpty) return;
    }

    setState(() => _busy = true);
    try {
      final doc = await _buildExportDoc();
      final saved = await _svc.saveToFile(doc, customPath: customPath);
      await _refreshFiles();
      final p = doc.preview();
      _toast('Saved ${p.totalItems} items to ${saved.path}');
    } catch (e) {
      _toast('Backup failed: $e', icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyBackupJson() async {
    if (_busy) return;
    if (_exportScopes.isEmpty) {
      _toast('Select at least one scope below first.', icon: Icons.info_outline_rounded);
      return;
    }
    setState(() => _busy = true);
    try {
      final doc = await _buildExportDoc();
      final jsonText = doc.encode(pretty: true);
      await Clipboard.setData(ClipboardData(text: jsonText));
      final kb = (jsonText.length / 1024).toStringAsFixed(1);
      _toast('Copied ${doc.preview().totalItems} items ($kb KB JSON) to clipboard');
    } catch (e) {
      _toast('Copy failed: $e', icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pasteJsonImport() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final raw = clip?.text?.trim() ?? '';
      if (raw.isEmpty) {
        final manual = await _promptPathDialog(
          title: 'Paste Backup JSON',
          subtitle: 'Clipboard is empty. Paste Vesper Movies backup JSON below:',
          initialValue: '',
          confirmLabel: 'Inspect',
          multiline: true,
        );
        if (manual == null || manual.trim().isEmpty) return;
        final doc = VesperBackupDocument.parseJsonOrThrow(manual);
        await _openImportPreview(doc, sourceLabel: 'Pasted JSON');
        return;
      }
      final doc = VesperBackupDocument.parseJsonOrThrow(raw);
      await _openImportPreview(doc, sourceLabel: 'Clipboard JSON');
    } catch (e) {
      _toast('$e', icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _importFromFilePath() async {
    final sep = Platform.pathSeparator;
    final initial = _folderPath.isNotEmpty ? '$_folderPath$sep' : '';
    final path = await _promptPathDialog(
      title: 'Import Backup File',
      subtitle: 'Enter the full path to a Vesper Movies .json backup file:',
      initialValue: initial,
      confirmLabel: 'Open',
    );
    if (path == null || path.trim().isEmpty) return;
    try {
      final doc = await _svc.readBackupFile(File(path.trim()));
      await _openImportPreview(doc, sourceLabel: path.trim());
    } catch (e) {
      _toast('Could not open file: $e', icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _openWebBridge() async {
    if (_exportScopes.isEmpty) {
      _toast('Select at least one category first.', icon: Icons.info_outline_rounded);
      return;
    }
    late final VesperBackupDocument snapshotDoc;
    try {
      snapshotDoc = await _buildExportDoc();
    } catch (e) {
      _toast('$e', icon: Icons.error_outline_rounded);
      return;
    }

    VesperBackupDocument? uploadedDoc;
    final bridge = BackupWebBridge(
      buildDocument: () => snapshotDoc,
      onUploaded: (doc) async {
        uploadedDoc = doc;
        if (mounted && Navigator.of(context, rootNavigator: true).canPop()) {
          Navigator.of(context, rootNavigator: true).pop();
        }
      },
    );

    try {
      final session = await bridge.start();
      if (!mounted) {
        await bridge.stop();
        return;
      }
      await showDialog<void>(
        context: context,
        useRootNavigator: true,
        barrierColor: Colors.black.withValues(alpha: .65),
        builder: (ctx) => _WebBridgeDialog(session: session, preview: snapshotDoc.preview()),
      );
    } catch (e) {
      _toast('Could not start browser transfer: $e', icon: Icons.error_outline_rounded);
    } finally {
      await bridge.stop();
    }

    if (uploadedDoc != null && mounted) {
      await _openImportPreview(uploadedDoc!, sourceLabel: 'Browser Upload');
    }
  }

  Future<void> _restoreSavedFile(VesperBackupFileInfo info) async {
    try {
      final doc = await _svc.readBackupFile(info.file);
      await _openImportPreview(doc, sourceLabel: info.fileName);
    } catch (e) {
      _toast('Could not read ${info.fileName}: $e', icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _copySavedFile(VesperBackupFileInfo info) async {
    try {
      final text = await info.file.readAsString();
      await Clipboard.setData(ClipboardData(text: text));
      _toast('Copied ${info.fileName} to clipboard');
    } catch (e) {
      _toast('Copy failed: $e', icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _deleteSavedFile(VesperBackupFileInfo info) async {
    final yes =
        await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: VesperColors.surfaceHi,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
            title: const Text('Delete Backup?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            content: Text('Delete ${info.fileName} from this device?', style: TextStyle(color: VesperColors.textDim)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Delete', style: TextStyle(color: Color(0xFFF26B6B), fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ) ??
        false;
    if (!yes) return;
    await _svc.deleteBackupFile(info.file);
    await _refreshFiles();
    _toast('Deleted ${info.fileName}', icon: Icons.delete_outline_rounded);
  }

  Future<void> _openImportPreview(VesperBackupDocument doc, {required String sourceLabel}) async {
    final preview = doc.preview();
    if (preview.availableScopes.isEmpty) {
      _toast('This backup contains no restorable sections.', icon: Icons.info_outline_rounded);
      return;
    }
    final decision = await showDialog<_ImportDecision>(
      context: context,
      useRootNavigator: true,
      barrierColor: Colors.black.withValues(alpha: .65),
      builder: (_) => _ImportPreviewDialog(doc: doc, preview: preview, sourceLabel: sourceLabel),
    );
    if (decision == null || decision.scopes.isEmpty) return;

    setState(() => _busy = true);
    try {
      final res = await _svc.applyDocument(
        doc,
        scopes: decision.scopes,
        replaceExisting: decision.replaceExisting,
        createSafetySnapshot: decision.createSafetySnapshot,
        sources: widget.sources,
        lanNode: _node,
      );
      await _refreshFiles();
      final removedPart = res.removedItems > 0 ? ', ${res.removedItems} removed' : '';
      final warnPart = res.warnings.isNotEmpty ? ' (${res.warnings.length} note${res.warnings.length == 1 ? '' : 's'})' : '';
      _toast('Restored ${res.appliedItems} items across ${res.appliedScopes.length} sections$removedPart$warnPart');
    } catch (e) {
      _toast('Restore failed: $e', icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _promptPathDialog({
    required String title,
    required String subtitle,
    required String initialValue,
    required String confirmLabel,
    bool multiline = false,
  }) async {
    final ctrl = TextEditingController(text: initialValue);
    try {
      return await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: VesperColors.surfaceHi,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          title: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(subtitle, style: TextStyle(fontSize: 13, color: VesperColors.textDim)),
                const SizedBox(height: 12),
                TextField(
                  controller: ctrl,
                  maxLines: multiline ? 6 : 2,
                  minLines: multiline ? 4 : 1,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: VesperColors.ink.withValues(alpha: .05),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: Text(confirmLabel, style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final presetSettingsSelected =
        _exportScopes.length == VesperBackupScopes.settingsOnlyPreset.length &&
        _exportScopes.containsAll(VesperBackupScopes.settingsOnlyPreset);
    final presetFullSelected =
        _exportScopes.length == VesperBackupScopes.fullNoCredentialsPreset.length &&
        _exportScopes.containsAll(VesperBackupScopes.fullNoCredentialsPreset);
    final presetAllKeysSelected =
        _exportScopes.length == VesperBackupScopes.completeWithCredentialsPreset.length &&
        _exportScopes.containsAll(VesperBackupScopes.completeWithCredentialsPreset);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _BackupSection(
          title: 'Export Backup',
          subtitle: 'Your setup, lists and preferences in one .json file, to keep or to move to another device.',
          children: [
            _BackupRow(
              title: 'What goes in',
              subtitle: '${_exportScopes.length} of ${VesperBackupScopes.all.length} parts, picked one by one at the foot of this page',
              below: DpadRail(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilterChipPill(
                      label: 'Settings',
                      icon: Icons.tune_rounded,
                      selected: presetSettingsSelected,
                      onTap: () => _applyPreset(VesperBackupScopes.settingsOnlyPreset),
                    ),
                    FilterChipPill(
                      label: 'Full (No Keys)',
                      icon: Icons.layers_outlined,
                      selected: presetFullSelected,
                      onTap: () => _applyPreset(VesperBackupScopes.fullNoCredentialsPreset),
                    ),
                    FilterChipPill(
                      label: 'All + Keys',
                      icon: Icons.vpn_key_outlined,
                      selected: presetAllKeysSelected,
                      onTap: () => _applyPreset(VesperBackupScopes.completeWithCredentialsPreset),
                    ),
                  ],
                ),
              ),
            ),
            _BackupRow(
              title: 'Save or send it',
              subtitle: _folderPath.isEmpty ? 'To a file here, the clipboard, or another device through its browser.' : 'Saved in $_folderPath',
              below: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _BackupButton(
                    label: 'Save Backup',
                    icon: Icons.save_alt_rounded,
                    primary: true,
                    onTap: _busy ? null : () => unawaited(_saveBackupFile()),
                  ),
                  _BackupButton(
                    label: 'Save As...',
                    icon: Icons.drive_file_rename_outline_rounded,
                    onTap: _busy ? null : () => unawaited(_saveBackupFile(askCustomPath: true)),
                  ),
                  _BackupButton(
                    label: 'Copy JSON',
                    icon: Icons.copy_all_rounded,
                    onTap: _busy ? null : () => unawaited(_copyBackupJson()),
                  ),
                  _BackupButton(
                    label: 'Browser QR',
                    icon: Icons.qr_code_2_rounded,
                    onTap: _busy ? null : () => unawaited(_openWebBridge()),
                  ),
                ],
              ),
            ),
          ],
        ),
        _BackupSection(
          title: 'Import & Restore',
          subtitle: 'You see what a backup holds before anything changes, and a safety backup of this device is saved first.',
          children: [
            _BackupRow(
              title: 'Restore from somewhere else',
              subtitle: 'A .json file, JSON on the clipboard, or a file sent from a phone or computer\'s browser.',
              below: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _BackupButton(
                    label: 'Paste JSON',
                    icon: Icons.content_paste_go_rounded,
                    onTap: _busy ? null : () => unawaited(_pasteJsonImport()),
                  ),
                  _BackupButton(
                    label: 'Open File',
                    icon: Icons.folder_open_rounded,
                    onTap: _busy ? null : () => unawaited(_importFromFilePath()),
                  ),
                  _BackupButton(
                    label: 'Receive QR',
                    icon: Icons.upload_file_rounded,
                    onTap: _busy ? null : () => unawaited(_openWebBridge()),
                  ),
                ],
              ),
            ),
            if (_loadingFiles)
              const _BackupRow(title: 'Looking for backups…', subtitle: 'In the Vesper Movies Backups and Downloads folders.')
            else if (_files.isEmpty)
              _BackupRow(
                title: 'No backups on this device yet',
                subtitle: 'Press Save Backup above, or put a Vesper Movies .json backup in $_folderPath.',
                trailing: _BackupButton(
                  label: 'Refresh',
                  icon: Icons.refresh_rounded,
                  onTap: () => unawaited(_refreshFiles()),
                ),
              )
            else ...[
              _BackupRow(
                title: 'Backups on this device (${_files.length})',
                subtitle: 'Restore shows what one holds, then merges it or replaces what is here.',
                trailing: _BackupButton(
                  label: 'Refresh',
                  icon: Icons.refresh_rounded,
                  onTap: () => unawaited(_refreshFiles()),
                ),
              ),
              for (final f in _files)
                _BackupRow(
                  title: f.fileName,
                  subtitle:
                      '${_formatReadableDate(f.preview.exportedAt)} · ${f.preview.deviceName} · ${f.preview.totalItems} items · ${(f.sizeBytes / 1024).toStringAsFixed(1)} KB'
                      '${f.isSafetySnapshot ? ' · Pre-import safety snapshot' : ''}'
                      '${f.preview.containsCredentials ? ' · Includes API keys' : ''}',
                  below: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _BackupButton(
                        label: 'Restore...',
                        icon: Icons.restore_rounded,
                        primary: true,
                        onTap: _busy ? null : () => unawaited(_restoreSavedFile(f)),
                      ),
                      _BackupButton(
                        label: 'Copy JSON',
                        icon: Icons.copy_rounded,
                        onTap: _busy ? null : () => unawaited(_copySavedFile(f)),
                      ),
                      _BackupButton(
                        label: 'Delete',
                        icon: Icons.delete_outline_rounded,
                        onTap: _busy ? null : () => unawaited(_deleteSavedFile(f)),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
        _BackupSection(
          title: 'The parts of a backup',
          subtitle: 'Which lists, settings and keys go into the backups you save or send.',
          children: [
            for (final scope in VesperBackupScopes.all)
              _BackupRow(
                title: scope.isCredential ? '${scope.title} (Sensitive)' : scope.title,
                subtitle: scope.subtitle,
                trailing: _BackupSwitch(
                  value: _exportScopes.contains(scope.id),
                  onChanged: (on) => setState(() {
                    if (on) {
                      _exportScopes.add(scope.id);
                    } else {
                      _exportScopes.remove(scope.id);
                    }
                  }),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ImportDecision {
  const _ImportDecision({
    required this.scopes,
    required this.replaceExisting,
    required this.createSafetySnapshot,
  });

  final Set<String> scopes;
  final bool replaceExisting;
  final bool createSafetySnapshot;
}

class _ImportPreviewDialog extends StatefulWidget {
  const _ImportPreviewDialog({
    required this.doc,
    required this.preview,
    required this.sourceLabel,
  });

  final VesperBackupDocument doc;
  final VesperBackupPreview preview;
  final String sourceLabel;

  @override
  State<_ImportPreviewDialog> createState() => _ImportPreviewDialogState();
}

class _ImportPreviewDialogState extends State<_ImportPreviewDialog> {
  late final Set<String> _selected = Set<String>.from(widget.preview.availableScopes);
  bool _replaceExisting = false;
  bool _createSafetySnapshot = true;

  @override
  Widget build(BuildContext context) {
    final p = widget.preview;
    return Dialog(
      backgroundColor: VesperColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Review Backup Before Restoring', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(
                'From ${p.deviceName} (${p.platform}) · Profile: ${p.profileName} · ${_formatReadableDate(p.exportedAt)}',
                style: TextStyle(fontSize: 13, color: VesperColors.textDim),
              ),
              Text(
                'Source: ${widget.sourceLabel}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: VesperColors.textSoft),
              ),
              if (p.containsCredentials) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: VesperColors.accent.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Text(
                    'This backup includes API keys / Usenet credentials. Uncheck "API Keys & Usenet Credentials" below if you want to skip restoring keys.',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final scopeId in VesperBackupScopes.all.map((e) => e.id).where(p.availableScopes.contains))
                        _CheckRow(
                          title: VesperBackupScopes.titleFor(scopeId),
                          subtitle: '${p.scopeCounts[scopeId] ?? 0} item${(p.scopeCounts[scopeId] ?? 0) == 1 ? '' : 's'}',
                          value: _selected.contains(scopeId),
                          onChanged: (v) => setState(() {
                            if (v) {
                              _selected.add(scopeId);
                            } else {
                              _selected.remove(scopeId);
                            }
                          }),
                        ),
                      Divider(height: 18, color: VesperColors.stroke),
                      _CheckRow(
                        title: 'Replace what is here',
                        subtitle: 'Off: merged with what this device has. On: what this backup lacks is removed from the lists picked above.',
                        value: _replaceExisting,
                        onChanged: (v) => setState(() => _replaceExisting = v),
                      ),
                      _CheckRow(
                        title: 'Save a safety backup first',
                        subtitle: 'A dated snapshot of this device, to go back to.',
                        value: _createSafetySnapshot,
                        onChanged: (v) => setState(() => _createSafetySnapshot = v),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  PillButton(
                    label: 'Cancel',
                    icon: Icons.close_rounded,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 10),
                  DpadStart(
                    child: PillButton(
                      label: 'Restore (${_selected.length})',
                      icon: Icons.restore_rounded,
                      primary: true,
                      onTap: _selected.isEmpty
                          ? () {}
                          : () => Navigator.of(context).pop(
                                _ImportDecision(
                                  scopes: Set<String>.from(_selected),
                                  replaceExisting: _replaceExisting,
                                  createSafetySnapshot: _createSafetySnapshot,
                                ),
                              ),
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
}

class _WebBridgeDialog extends StatelessWidget {
  const _WebBridgeDialog({required this.session, required this.preview});

  final BackupWebBridgeSession session;
  final VesperBackupPreview preview;

  @override
  Widget build(BuildContext context) => Dialog(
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
                const Text('Browser Backup & Restore', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text(
                  'Scan this QR code or open the address in any browser on the same Wi-Fi/LAN to download this backup (${preview.totalItems} items) or upload a .json backup file to this device.',
                  style: TextStyle(fontSize: 13.5, color: VesperColors.textDim, height: 1.4),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  session.url,
                  style: TextStyle(fontSize: 12.5, color: VesperColors.textSoft, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    PillButton(
                      label: 'Copy URL',
                      icon: Icons.copy_rounded,
                      onTap: () => unawaited(Clipboard.setData(ClipboardData(text: session.url))),
                    ),
                    DpadStart(
                      child: PillButton(
                        label: 'Close',
                        icon: Icons.close_rounded,
                        primary: true,
                        onTap: () => Navigator.of(context).pop(),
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
}

class _BackupSection extends StatelessWidget {
  const _BackupSection({required this.title, required this.children, this.subtitle});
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

class _BackupRow extends StatelessWidget {
  const _BackupRow({required this.title, this.subtitle, this.trailing, this.below});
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

class _BackupButton extends StatelessWidget {
  const _BackupButton({required this.label, required this.icon, required this.onTap, this.primary = false});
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

class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.title, required this.subtitle, required this.value, required this.onChanged});
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Pressable(
      onTap: () => onChanged(!value),
      focusRadius: 10,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: VesperColors.ink.withValues(alpha: hovered ? .06 : 0)),
        child: Row(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: value ? VesperColors.accent : Colors.transparent,
            ),
            child: value ? Icon(Icons.check_rounded, size: 16, color: VesperColors.onAccent) : null,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(subtitle, style: TextStyle(fontSize: 12, color: VesperColors.textDim, height: 1.3)),
            ]),
          ),
        ]),
      ),
    ),
  );
}

class _BackupSwitch extends StatelessWidget {
  const _BackupSwitch({required this.value, required this.onChanged});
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

String _formatStamp(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}${two(dt.month)}${two(dt.day)}-${two(dt.hour)}${two(dt.minute)}${two(dt.second)}';
}

String _formatReadableDate(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}
