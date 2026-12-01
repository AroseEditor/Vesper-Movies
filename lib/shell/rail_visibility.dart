import 'package:flutter_riverpod/flutter_riverpod.dart';

// Pure UI state: true while a sub-screen (e.g. Details) wants the shell's
// nav chrome (top bar / side rail / bottom dock) hidden. Player already
// escapes the shell via the root navigator and never needs this.
class RailHiddenNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

final railHiddenProvider = NotifierProvider<RailHiddenNotifier, bool>(RailHiddenNotifier.new);
