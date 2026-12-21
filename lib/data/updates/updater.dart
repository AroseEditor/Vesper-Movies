
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:crypto/crypto.dart' as crypto;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../server_config.dart' show updateListAddresses;
import '../../core/platform/apple_tv.dart';
import '../../core/platform/webos.dart';
import '../../core/platform/tizen_tv.dart';
import '../app_settings.dart';
import '../net.dart';
import 'update_signature.dart';

class UpdateFile {
  const UpdateFile({required this.urls, required this.sha256, required this.size});
  final List<String> urls;
  final String sha256;
  final int size;

  static UpdateFile? fromJson(Object? j) {
    if (j is! Map) return null;
    final urls = [
      if (j['url'] is String) j['url'] as String,
      if (j['urls'] is List)
        for (final u in j['urls'] as List)
          if (u is String) u,
    ].where((u) => u.startsWith('https://')).toList();
    final sum = '${j['sha256'] ?? ''}'.toLowerCase();
    if (urls.isEmpty || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sum)) return null;
    return UpdateFile(urls: urls, sha256: sum, size: (j['size'] as num?)?.toInt() ?? 0);
  }
}

class UpdateInfo {
  const UpdateInfo({required this.version, required this.notes, required this.date, required this.files, required this.page});
  final String version;
  final String notes;
  final String date;
  final Map<String, UpdateFile> files;

  final String? page;

  static UpdateInfo fromJson(Map<String, dynamic> j) {
    final version = '${j['version'] ?? ''}'.trim();
    if (!RegExp(r'^\d+(\.\d+){0,3}').hasMatch(version)) throw const FormatException('no version');
    final page = j['page'] is String && (j['page'] as String).startsWith('https://') ? j['page'] as String : null;
    return UpdateInfo(
      version: version,
      notes: '${j['notes'] ?? ''}'.trim(),
      date: '${j['date'] ?? ''}'.trim(),
      page: page,
      files: {
        if (j['files'] is Map)
          for (final e in (j['files'] as Map).entries) '${e.key}': ?UpdateFile.fromJson(e.value),
      },
    );
  }
}

enum UpdateStage {
  idle,
  checking,
  upToDate,

  available,
  downloading,
  verifying,

  installing,

  handedOver,
  failed,
}

class Updater extends ChangeNotifier {
  Updater._();
  static final instance = Updater._();

  static const manifestUrls = updateListAddresses;

  static const _channel = MethodChannel('vyse/update');

  String current = '';
  UpdateStage stage = UpdateStage.idle;
  UpdateInfo? info;

  double? progress;
  int received = 0;

  String? error;
  DateTime? checkedAt;

  String? _platform;
  bool _cancel = false;
  HttpClient? _client;
  Timer? _timer;
  Future<UpdateInfo?>? _checking;

  bool get busy => stage == UpdateStage.checking || stage == UpdateStage.downloading || stage == UpdateStage.verifying || stage == UpdateStage.installing;

  UpdateInfo? get newer => info != null && current.isNotEmpty && compareVersions(info!.version, current) > 0 ? info : null;

  UpdateFile? get file => _setupFile ?? info?.files[_platform];

  static const _setupKey = 'windows-x64-setup';

  static final bool _installed = Platform.isWindows && File('${File(Platform.resolvedExecutable).parent.path}\\unins000.exe').existsSync();

  UpdateFile? get _setupFile => _installed ? info?.files[_setupKey] : null;

  static bool get byPhone => LinuxTv.isTv || AppleTv.isTv;

  String? get phoneLink => newer?.page ?? file?.urls.first;

  String get how {
    if (byPhone) return 'Scan the code with your phone: it opens the new version for this TV and how to put it on';
    if (file == null) return 'Opens the download page';
    if (Platform.isAndroid) return 'Downloads it, then Android asks to install';
    if (Platform.isWindows) return 'Downloads it, then Vesper Movies restarts';
    if (Platform.isLinux) return _appImage == null ? 'Opens the download' : 'Downloads it, then Vesper Movies restarts';
    if (Platform.isMacOS) return 'Downloads it and opens the disk image';
    return 'Opens the download';
  }

  static String? get _appImage {
    final p = Platform.environment['APPIMAGE'];
    return p == null || p.isEmpty ? null : p;
  }

  Future<void> initialize() async {
    if (current.isNotEmpty) return;
    try {
      current = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    _platform = await _platformKey();
    notifyListeners();
    if (AppSettings.updateAuto.value) {
      Timer(const Duration(seconds: 6), () => unawaited(check()));
    }
    _timer ??= Timer.periodic(const Duration(hours: 6), (_) {
      if (AppSettings.updateAuto.value && !busy) unawaited(check());
    });
    unawaited(_tidy());
  }

  static Future<String> _platformKey() async {
    if (Platform.isAndroid) {
      try {
        final abis = (await DeviceInfoPlugin().androidInfo).supportedAbis;
        for (final abi in abis) {
          if (const {'arm64-v8a', 'armeabi-v7a', 'x86_64'}.contains(abi)) return 'android-$abi';
        }
      } catch (_) {}
      return 'android-arm64-v8a';
    }
    if (Platform.isWindows) return 'windows-x64';
    if (WebOS.isTv) return Directory('${File(Platform.resolvedExecutable).parent.path}/runtime').existsSync() ? 'webos-older' : 'webos';
    if (TizenTv.isTv) return 'tizen-${TizenTv.packageApi}';
    if (AppleTv.isTv) return 'tvos';
    if (Platform.isLinux) return Abi.current() == Abi.linuxArm64 ? 'linux-arm64' : 'linux-x64';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isIOS) return 'ios';
    return Platform.operatingSystem;
  }

  Future<Directory> _folder() async {
    final d = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}updates');
    await d.create(recursive: true);
    return d;
  }

  Future<void> _tidy() async {
    try {
      final d = await _folder();
      await for (final f in d.list()) {
        final age = DateTime.now().difference((await f.stat()).modified);
        if (age > const Duration(days: 2)) await f.delete(recursive: true);
      }
    } catch (_) {}
  }


  Future<UpdateInfo?> check() => _checking ??= _check().whenComplete(() => _checking = null);

  Future<UpdateInfo?> _check() async {
    if (busy && stage != UpdateStage.checking) return newer;
    if (current.isEmpty) await initialize();
    stage = UpdateStage.checking;
    error = null;
    notifyListeners();
    try {
      final stamp = DateTime.now().millisecondsSinceEpoch ~/ 60000;
      UpdateInfo? found;
      Object? last;
      for (final url in manifestUrls) {
        try {
          final got = await Future.wait([
            netClient.get(Uri.parse('$url?t=$stamp'), headers: const {'Cache-Control': 'no-cache'}),
            netClient.get(Uri.parse('$url.sig?t=$stamp'), headers: const {'Cache-Control': 'no-cache'}),
          ]).timeout(const Duration(seconds: 12));
          if (got[0].statusCode != 200 || got[1].statusCode != 200) throw const HttpException('not there');
          final Uint8List signature;
          try {
            signature = base64.decode(got[1].body.replaceAll(RegExp(r'\s'), ''));
          } catch (_) {
            throw const _Untrusted();
          }
          if (!updateSignatureIsValid(got[0].bodyBytes, signature)) throw const _Untrusted();
          found = UpdateInfo.fromJson(json.decode(utf8.decode(got[0].bodyBytes)) as Map<String, dynamic>);
          break;
        } catch (e) {
          if (e is _Untrusted || (e is FormatException && last is! _Untrusted) || last == null) last = e;
        }
      }
      if (found == null) throw last ?? const HttpException('not there');
      info = found;
      checkedAt = DateTime.now();
      stage = newer != null ? UpdateStage.available : UpdateStage.upToDate;
    } on _Untrusted {
      stage = UpdateStage.failed;
      error = "The update information couldn't be verified, so it was ignored.";
    } on FormatException {
      stage = UpdateStage.failed;
      error = "The update information couldn't be read.";
    } catch (_) {
      stage = UpdateStage.failed;
      error = "Couldn't check for updates. Check your connection and try again.";
    }
    notifyListeners();
    return newer;
  }

  void skip(String version) => AppSettings.updateSkipped.set(version);

  bool shownThisRun = false;

  bool shouldOffer(UpdateInfo u) => !shownThisRun && AppSettings.updateAuto.value && AppSettings.updateSkipped.value != u.version;


  void cancel() {
    if (stage != UpdateStage.downloading) return;
    _cancel = true;
    try {
      _client?.close(force: true);
    } catch (_) {}
  }

  Future<void> update() async {
    final u = newer;
    if (u == null || busy || byPhone) return;
    final f = file;
    final external = f == null || Platform.isIOS || (Platform.isLinux && _appImage == null);
    if (external) {
      final link = f?.urls.first ?? u.page;
      final ok = link != null && await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication).catchError((Object _) => false);
      stage = ok ? UpdateStage.handedOver : UpdateStage.failed;
      error = ok ? null : "There's no download for this device in this release yet.";
      notifyListeners();
      return;
    }
    _cancel = false;
    error = null;
    try {
      final got = await _download(u, f);
      if (got == null) {
        stage = UpdateStage.available;
        notifyListeners();
        return;
      }
      stage = UpdateStage.installing;
      notifyListeners();
      await _install(got, u);
    } on _Failed catch (e) {
      stage = UpdateStage.failed;
      error = e.message;
      notifyListeners();
    } catch (_) {
      stage = UpdateStage.failed;
      error = "The update couldn't be installed. Try again.";
      notifyListeners();
    }
  }

  String _name(UpdateInfo u, String url) {
    final ext = Platform.isAndroid ? 'apk' : (Platform.isWindows ? (_setupFile != null ? 'exe' : 'zip') : (Platform.isMacOS ? 'dmg' : (Platform.isLinux ? 'AppImage' : (RegExp(r'\.([A-Za-z0-9]{2,8})$').firstMatch(Uri.parse(url).path)?[1] ?? 'bin'))));
    return 'Vesper_Movies-${u.version.replaceAll(RegExp(r'[^0-9A-Za-z.]'), '_')}.$ext';
  }

  Future<File?> _download(UpdateInfo u, UpdateFile f) async {
    final dir = await _folder();
    final file = File('${dir.path}${Platform.pathSeparator}${_name(u, f.urls.first)}');
    if (await file.exists() && await _hash(file) == f.sha256) return file;
    final part = File('${file.path}.part');
    Object? last;
    for (final url in f.urls) {
      stage = UpdateStage.downloading;
      progress = f.size > 0 ? 0 : null;
      received = 0;
      notifyListeners();
      final client = _client = resilientHttpClient()..connectionTimeout = const Duration(seconds: 20);
      try {
        final rq = await client.getUrl(Uri.parse(url));
        rq.headers.removeAll(HttpHeaders.acceptEncodingHeader);
        final res = await rq.close().timeout(const Duration(seconds: 30));
        if (res.statusCode != 200) {
          await res.drain<void>().catchError((Object _) {});
          throw HttpException('HTTP ${res.statusCode}');
        }
        final total = f.size > 0 ? f.size : res.contentLength;
        final out = _DigestSink();
        final hasher = crypto.sha256.startChunkedConversion(out);
        final sink = part.openWrite();
        var shown = DateTime.now();
        try {
          await for (final chunk in res.timeout(const Duration(seconds: 60))) {
            if (_cancel) break;
            sink.add(chunk);
            hasher.add(chunk);
            received += chunk.length;
            if (DateTime.now().difference(shown) > const Duration(milliseconds: 150)) {
              shown = DateTime.now();
              progress = total > 0 ? (received / total).clamp(0, 1) : null;
              notifyListeners();
            }
          }
        } finally {
          await sink.flush().catchError((Object _) {});
          await sink.close().catchError((Object _) {});
        }
        if (_cancel) {
          await part.delete().catchError((Object _) => part);
          return null;
        }
        hasher.close();
        stage = UpdateStage.verifying;
        progress = 1;
        notifyListeners();
        if (out.value?.toString() != f.sha256 || (f.size > 0 && received != f.size)) {
          await part.delete().catchError((Object _) => part);
          throw const _Failed("The download didn't match the release, so it wasn't used.");
        }
        if (await file.exists()) await file.delete();
        await part.rename(file.path);
        return file;
      } catch (e) {
        if (_cancel) {
          await part.delete().catchError((Object _) => part);
          return null;
        }
        last = e;
      } finally {
        client.close(force: true);
        _client = null;
      }
    }
    if (last is _Failed) throw last;
    if (last is FileSystemException) throw const _Failed("There's no room to download the update, or the folder can't be written to.");
    throw const _Failed("Couldn't download the update. Check your connection and try again.");
  }

  static Future<String> _hash(File f) async => (await crypto.sha256.bind(f.openRead()).first).toString();


  Future<void> _install(File f, UpdateInfo u) async {
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod<bool>('install', {'path': f.path});
      } on PlatformException catch (e) {
        throw _Failed(e.message ?? "Android couldn't open the installer.");
      }
      stage = UpdateStage.handedOver;
      notifyListeners();
      return;
    }
    if (Platform.isMacOS) {
      final ok = await launchUrl(Uri.file(f.path)).catchError((Object _) => false);
      if (!ok) throw const _Failed("The disk image couldn't be opened. It's in your temporary folder.");
      stage = UpdateStage.handedOver;
      notifyListeners();
      return;
    }
    if (Platform.isLinux) return _installAppImage(f);
    if (Platform.isWindows) return _setupFile != null ? _installWithSetup(f) : _installWindows(f, u);
    throw const _Failed("This device can't install the update by itself.");
  }

  Future<void> _installWithSetup(File setup) async {
    try {
      await Process.start(setup.path, const ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/relaunch=1'], mode: ProcessStartMode.detached);
    } catch (_) {
      throw const _Failed("The installer couldn't be started. Try again.");
    }
    await _quit();
  }

  Future<void> _installAppImage(File f) async {
    final target = _appImage;
    if (target == null) throw const _Failed("Vesper Movies wasn't started from an AppImage, so it can't replace itself.");
    final staged = File('$target.new');
    try {
      await f.copy(staged.path);
      final chmod = await Process.run('chmod', ['755', staged.path]);
      if (chmod.exitCode != 0) throw const FileSystemException('chmod');
      await staged.rename(target);
    } catch (_) {
      await staged.delete().catchError((Object _) => staged);
      throw const _Failed("The AppImage's folder can't be written to. Download the new one and replace it by hand.");
    }
    await f.delete().catchError((Object _) => f);
    final env = Map<String, String>.from(Platform.environment)
      ..remove('LD_LIBRARY_PATH')
      ..remove('APPDIR')
      ..remove('APPIMAGE')
      ..remove('ARGV0')
      ..remove('OWD')
      ..remove('GST_PLUGIN_SYSTEM_PATH_1_0')
      ..remove('GST_PLUGIN_SCANNER_1_0')
      ..remove('GST_REGISTRY_1_0');
    await Process.start(target, const [], mode: ProcessStartMode.detached, environment: env, includeParentEnvironment: false);
    await _quit();
  }

  Future<void> _installWindows(File zip, UpdateInfo u) async {
    final exe = File(Platform.resolvedExecutable);
    final appDir = exe.parent;
    try {
      final probe = File('${appDir.path}\\.vyse-update-test');
      await probe.writeAsString('ok');
      await probe.delete();
    } catch (_) {
      throw const _Failed("Vesper Movies's folder can't be written to from here. Unzip the new version over it by hand.");
    }
    final unpack = Directory('${zip.parent.path}\\unpacked-${u.version}');
    if (await unpack.exists()) await unpack.delete(recursive: true);
    await unpack.create(recursive: true);
    var done = false;
    try {
      done = (await Process.run('tar', ['-xf', zip.path, '-C', unpack.path])).exitCode == 0;
    } catch (_) {}
    if (!done) {
      try {
        final r = await Process.run('powershell.exe', [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          "Expand-Archive -LiteralPath '${zip.path.replaceAll("'", "''")}' -DestinationPath '${unpack.path.replaceAll("'", "''")}' -Force",
        ]);
        done = r.exitCode == 0;
      } catch (_) {}
    }
    if (!done) throw const _Failed("The update couldn't be unpacked.");
    Directory? fresh;
    await for (final e in unpack.list(recursive: true)) {
      if (e is File && e.path.toLowerCase().endsWith('\\${exe.uri.pathSegments.last.toLowerCase()}')) {
        fresh = e.parent;
        break;
      }
    }
    if (fresh == null) throw const _Failed("The update doesn't look like Vesper Movies, so it wasn't used.");
    final script = File('${zip.parent.path}\\vyse-update.cmd');
    await script.writeAsString(windowsUpdateScript(pid: pid, src: fresh.path, dst: appDir.path, exe: exe.uri.pathSegments.last, unpack: unpack.path, zip: zip.path));
    final cmd = '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\cmd.exe';
    var started = false;
    try {
      started = await const MethodChannel('vyse/process').invokeMethod<bool>('startHidden', '"$cmd" /d /c "${script.path}"') ?? false;
    } catch (_) {}
    if (!started) await Process.start('cmd.exe', ['/c', script.path], mode: ProcessStartMode.detached, runInShell: false);
    await _quit();
  }

  Future<void> _quit() async {
    if (Platform.isWindows) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      Process.killPid(pid, ProcessSignal.sigkill);
    }
    try {
      await ServicesBinding.instance.exitApplication(AppExitType.required).timeout(const Duration(seconds: 4));
    } catch (_) {}
    exit(0);
  }
}

class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}

class _Untrusted implements Exception {
  const _Untrusted();
}

class _Failed implements Exception {
  const _Failed(this.message);
  final String message;
}

@visibleForTesting
String windowsUpdateScript({required int pid, required String src, required String dst, required String exe, required String unpack, required String zip}) => [
        '@echo off',
        'setlocal',
        'set "PID=$pid"',
        'set "SRC=$src"',
        'set "DST=$dst"',
        'set "EXE=$exe"',
        r'set "SYS=%SystemRoot%\System32"',
        'set /a TRIES=0',
        ':wait',
        r'"%SYS%\tasklist.exe" /FI "PID eq %PID%" 2>nul | "%SYS%\find.exe" "%PID%" >nul',
        'if not errorlevel 1 (',
        '  set /a TRIES+=1',
        r'  if %TRIES% GEQ 10 "%SYS%\taskkill.exe" /PID %PID% /F >nul 2>&1',
        r'  "%SYS%\ping.exe" -n 2 127.0.0.1 >nul',
        '  goto wait',
        ')',
        r'"%SYS%\robocopy.exe" "%SRC%" "%DST%" /E /R:8 /W:1 /NFL /NDL /NJH /NJS /NP >nul',
        r'start "" "%DST%\%EXE%"',
        'rmdir /s /q "$unpack" >nul 2>&1',
        'del "$zip" >nul 2>&1',
        '(goto) 2>nul & del "%~f0"',
        '',
].join('\r\n');
