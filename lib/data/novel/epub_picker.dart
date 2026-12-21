import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/platform/platform_detector.dart';
import '../../core/platform/tizen_tv.dart' show LinuxTv;

bool get canPickEpub =>
    !LinuxTv.isTv && !PlatformDetector.isTV() && (Platform.isWindows || Platform.isAndroid || Platform.isMacOS || Platform.isLinux);

Future<String?> pickEpubFile() async {
  if (Platform.isWindows) {
    return const MethodChannel('vyse/folders').invokeMethod<String>('pickFile', {
      'title': 'Choose an EPUB book',
      'pattern': '*.epub',
      'patternName': 'EPUB books (*.epub)',
    });
  }
  if (Platform.isAndroid) return const MethodChannel('vyse/files').invokeMethod<String>('pickBook');
  if (Platform.isMacOS) {
    final r = await Process.run('osascript', ['-e', 'POSIX path of (choose file of type {"epub", "org.idpf.epub-container"} with prompt "Choose an EPUB book")']).timeout(const Duration(minutes: 5));
    final out = r.stdout.toString().trim();
    return out.isEmpty ? null : out;
  }
  if (Platform.isLinux) {
    final r = await Process.run('zenity', ['--file-selection', '--title=Choose an EPUB book', '--file-filter=EPUB books | *.epub', '--file-filter=All files | *']).timeout(const Duration(minutes: 5));
    final out = r.stdout.toString().trim();
    return out.isEmpty ? null : out;
  }
  return null;
}
