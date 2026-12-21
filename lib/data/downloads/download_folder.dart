
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../app_settings.dart';

typedef DownloadDrive = ({String path, String label, bool removable});

abstract final class DownloadFolder {
  static const _channel = MethodChannel('vyse/folders');

  static bool get picks => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  static bool get drives => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get changeable => picks || drives;

  static Future<String?> pick({String? start}) async {
    try {
      return await _channel.invokeMethod<String>('pick', {'title': 'Choose where downloads go', 'start': ?start});
    } catch (_) {
      return null;
    }
  }

  static Future<List<DownloadDrive>> androidDrives() async {
    if (debugDrives case final d?) return d;
    final out = <DownloadDrive>[(path: '', label: 'This device', removable: false)];
    try {
      final dirs = await getExternalStorageDirectories(type: StorageDirectory.downloads) ?? const <Directory>[];
      for (final d in dirs.skip(1)) {
        final id = RegExp(r'^/storage/([^/]+)/').firstMatch(d.path)?[1];
        out.add((path: d.path, label: id == null ? 'USB drive or memory card' : 'USB drive or memory card ($id)', removable: true));
      }
    } catch (_) {}
    return out;
  }

  @visibleForTesting
  static List<DownloadDrive>? debugDrives;

  static void use(String folder) => AppSettings.downloadFolder.set(folder);
}
