import 'dart:io';
import 'dart:typed_data';
import 'models/torrent_info.dart';
import 'models/torrserver_settings.dart';

abstract class TorrServerController {
  Future<void> start({
    int? port,
    TorrServerSettings? settings,
    Directory? dataDir,
    List<String>? extraArgs,
    String? customBinaryPath,
  });

  Future<void> stop();

  bool get isRunning;

  Uri? get baseUrl;

  int? get port;

  Future<TorrentInfo> addTorrent({
    String? magnet,
    Uint8List? torrentFile,
    String? title,
    String? category,
    String? poster,
    String? data,
    bool saveToDb = false,
  });

  Future<List<TorrentInfo>> listTorrents();

  Future<TorrentInfo> getTorrent(String hash);

  Future<void> removeTorrent(String hash);

  Future<void> dropTorrent(String hash);

  Future<void> setTorrent(
    String hash, {
    String? title,
    String? poster,
    String? category,
    String? data,
  });

  Uri streamUrl(String hash, {int fileIndex = 0, String? name});

  Future<TorrServerSettings> getSettings();

  Future<void> setSettings(TorrServerSettings settings);

  Future<void> setDefaultSettings();

  Future<String> echo();
}
