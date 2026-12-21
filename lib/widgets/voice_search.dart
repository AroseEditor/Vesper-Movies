import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';
import '../core/platform/platform_detector.dart';
import 'common.dart';

abstract final class VoiceSearch {
  static const _channel = MethodChannel('vyse/voice');

  static bool get offered => !kIsWeb && defaultTargetPlatform == TargetPlatform.android && PlatformDetector.isTV();

  static Future<String?> listen({String? prompt}) async {
    try {
      final heard = await _channel.invokeMethod<String>('listen', {'prompt': prompt});
      final text = heard?.trim();
      return text == null || text.isEmpty ? null : text;
    } on PlatformException catch (e) {
      if (e.code == 'UNAVAILABLE') throw const VoiceSearchUnavailable();
      rethrow;
    } on MissingPluginException {
      throw const VoiceSearchUnavailable();
    }
  }
}

class VoiceSearchUnavailable implements Exception {
  const VoiceSearchUnavailable();
}

class VoiceSearchButton extends StatefulWidget {
  const VoiceSearchButton({super.key, required this.controller, this.onHeard, this.prompt, this.size = 30});

  final TextEditingController controller;
  final ValueChanged<String>? onHeard;

  final String? prompt;
  final double size;

  @override
  State<VoiceSearchButton> createState() => _VoiceSearchButtonState();
}

class _VoiceSearchButtonState extends State<VoiceSearchButton> {
  bool _listening = false;

  Future<void> _listen() async {
    if (_listening) return;
    setState(() => _listening = true);
    try {
      final heard = await VoiceSearch.listen(prompt: widget.prompt);
      if (!mounted || heard == null) return;
      widget.controller.value = TextEditingValue(text: heard, selection: TextSelection.collapsed(offset: heard.length));
      widget.onHeard?.call(heard);
    } on VoiceSearchUnavailable {
      if (mounted) showToast(context, const Text("This TV has no voice search. The keyboard's microphone may work instead.", style: TextStyle(fontSize: 13)), icon: Icons.mic_off_rounded);
    } catch (_) {
      if (mounted) showToast(context, const Text("Couldn't listen just now. Try again.", style: TextStyle(fontSize: 13)), icon: Icons.mic_off_rounded);
    } finally {
      if (mounted) setState(() => _listening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!VoiceSearch.offered) return const SizedBox.shrink();
    final s = widget.size;
    return Pressable(
      onTap: _listen,
      tooltip: 'Search by voice',
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: s,
        height: s,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _listening ? VesperColors.accent : VesperColors.ink.withValues(alpha: hovered ? .2 : .1),
        ),
        child: Icon(Icons.mic_rounded, size: s * .56, color: _listening ? Colors.black : VesperColors.text),
      ),
    );
  }
}

Widget? withVoiceSearch(Widget? suffix, {required TextEditingController controller, ValueChanged<String>? onHeard, String? prompt}) {
  if (!VoiceSearch.offered) return suffix;
  return Padding(
    padding: const EdgeInsets.only(right: 8),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      ?suffix,
      VoiceSearchButton(controller: controller, onHeard: onHeard, prompt: prompt, size: 28),
    ]),
  );
}
