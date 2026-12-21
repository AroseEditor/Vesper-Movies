import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/updates/updater.dart';

void main() {
  test('a lingering old VyseTV is ended, the files are copied, and everything is cleaned up', () async {
    final root = Directory.systemTemp.createTempSync('vyse_update_');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });
    String at(String name) => '${root.path}${Platform.pathSeparator}$name';
    final src = Directory(at('unpacked${Platform.pathSeparator}VyseTV'))..createSync(recursive: true);
    final dst = Directory(at('app'))..createSync();
    File('${dst.path}\\data.txt').writeAsStringSync('old');
    File('${src.path}\\data.txt').writeAsStringSync('new');
    File('${src.path}\\added.txt').writeAsStringSync('added');
    File('${Platform.environment['SystemRoot']}\\System32\\rundll32.exe').copySync('${src.path}\\fake_vyse.exe');
    final zip = File(at('VyseTV.zip'))..writeAsStringSync('zip');

    final old = await Process.start('${Platform.environment['SystemRoot']}\\System32\\ping.exe', ['-n', '300', '127.0.0.1']);
    var oldGone = false;
    old.exitCode.then((_) => oldGone = true);

    final script = File(at('vyse-update.cmd'))
      ..writeAsStringSync(windowsUpdateScript(pid: old.pid, src: src.path, dst: dst.path, exe: 'fake_vyse.exe', unpack: at('unpacked'), zip: zip.path));
    final started = DateTime.now();
    await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      "Start-Process -WindowStyle Hidden -FilePath \"\$env:SystemRoot\\System32\\cmd.exe\" -ArgumentList '/d','/c','\"${script.path}\"'",
    ]);

    bool done() => oldGone && File('${dst.path}\\added.txt').existsSync() && !script.existsSync() && !zip.existsSync() && !Directory(at('unpacked')).existsSync();
    while (!done() && DateTime.now().difference(started) < const Duration(seconds: 60)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    final took = DateTime.now().difference(started);
    // ignore: avoid_print
    print('done in ${took.inMilliseconds / 1000} s: old ended $oldGone, copied ${File('${dst.path}\\added.txt').existsSync()}, script gone ${!script.existsSync()}');
    expect(oldGone, isTrue, reason: 'the old VyseTV is ended');
    expect(took, lessThan(const Duration(seconds: 30)), reason: 'within the ten tries, not a minute');
    expect(File('${dst.path}\\data.txt').readAsStringSync(), 'new', reason: 'the new files over the old');
    expect(File('${dst.path}\\added.txt').existsSync(), isTrue);
    expect(script.existsSync(), isFalse, reason: 'the script deletes itself');
    expect(zip.existsSync(), isFalse, reason: 'the download is deleted');
    expect(Directory(at('unpacked')).existsSync(), isFalse, reason: 'the unpacked folder is deleted');
  }, skip: Platform.isWindows ? false : 'Windows only', timeout: const Timeout(Duration(minutes: 2)));
}
