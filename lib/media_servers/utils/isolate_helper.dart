import 'dart:isolate';

Future<R> tryIsolateRun<R>(R Function() computation) async {
  try {
    return await Isolate.run(computation);
  } on StateError {
    return computation();
  } on ArgumentError catch (e) {
    if (!e.toString().contains('Illegal argument in isolate message')) rethrow;
    return computation();
  }
}
