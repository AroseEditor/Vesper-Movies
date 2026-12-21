abstract final class OpeningLine {
  static const text = 'Visit sports4u.st for free sports';

  static const length = Duration(seconds: 10);

  static final _timing = RegExp(
    r'^\s*((?:\d+:)?\d{1,2}:\d{1,2}(?:[.,]\d{1,3})?)\s*-->\s*((?:\d+:)?\d{1,2}:\d{1,2}(?:[.,]\d{1,3})?)',
  );
  static final _number = RegExp(r'^\s*\d+\s*$');

  static String into(String content) {
    if (content.trim().isEmpty || content.contains(text)) return content;
    try {
      final bom = content.startsWith('﻿') ? '﻿' : '';
      final body = bom.isEmpty ? content : content.substring(1);
      final nl = body.contains('\r\n') ? '\r\n' : (body.contains('\n') ? '\n' : (body.contains('\r') ? '\r' : '\n'));
      final lines = body.split(RegExp(r'\r\n|\r|\n'));
      final head = body.trimLeft();
      final List<String>? out;
      if (head.startsWith('WEBVTT')) {
        out = _blocks(lines, vtt: true);
      } else if (body.contains('[Script Info]') || body.contains('[Events]') || RegExp(r'^Dialogue:', multiLine: true).hasMatch(body)) {
        out = _ass(lines);
      } else {
        out = _blocks(lines, vtt: false);
      }
      return out == null ? content : '$bom${out.join(nl)}';
    } catch (_) {
      return content;
    }
  }


  static List<String>? _blocks(List<String> lines, {required bool vtt}) {
    final timings = <int>[for (var i = 0; i < lines.length; i++) if (_timing.hasMatch(lines[i])) i];
    if (timings.isEmpty) return null;

    int startOf(int t) {
      if (t == 0) return t;
      final above = lines[t - 1];
      if (above.trim().isEmpty) return t;
      if (!vtt) return _number.hasMatch(above) ? t - 1 : t;
      final named = !above.contains('-->') && !RegExp(r'^(NOTE|STYLE|REGION|WEBVTT)\b').hasMatch(above) && (t - 2 < 0 || lines[t - 2].trim().isEmpty);
      return named ? t - 1 : t;
    }

    final starts = [for (final t in timings) startOf(t)];
    var numbered = false;
    final out = <String>[...lines.sublist(0, starts.first)];
    if (vtt && out.isNotEmpty && out.last.trim().isNotEmpty) out.add('');
    final at = out.length;
    for (var k = 0; k < timings.length; k++) {
      final from = starts[k], to = k + 1 < starts.length ? starts[k + 1] : lines.length;
      if (!vtt && from < timings[k]) numbered = true;
      out.addAll(lines.sublist(from, to));
    }
    final ours = vtt
        ? ['00:00:00.000 --> ${_stamp(vtt: true)} line:0', text, '']
        : [if (numbered) '0', '00:00:00,000 --> ${_stamp(vtt: false)}', '{\\an8}$text', ''];
    out.insertAll(at, ours);
    return out;
  }

  static String _stamp({required bool vtt}) {
    final ms = length.inMilliseconds;
    String two(int n) => n.toString().padLeft(2, '0');
    final clock = '${two(ms ~/ 3600000)}:${two(ms ~/ 60000 % 60)}:${two(ms ~/ 1000 % 60)}';
    return '$clock${vtt ? '.' : ','}${(ms % 1000).toString().padLeft(3, '0')}';
  }


  static List<String>? _ass(List<String> lines) {
    var names = ['layer', 'start', 'end', 'style', 'name', 'marginl', 'marginr', 'marginv', 'effect', 'text'];
    int? formatRow, firstDialogue;
    var inEvents = false;
    final styles = <String, int>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trimLeft();
      if (line.startsWith('[')) inEvents = line.toLowerCase().startsWith('[events]');
      if (inEvents && line.startsWith('Format:') && line.toLowerCase().contains('text')) {
        final read = line.substring(7).split(',').map((n) => n.trim().toLowerCase()).toList();
        if (read.contains('start') && read.contains('end') && read.contains('text')) {
          names = read;
          formatRow = i;
        }
        continue;
      }
      if (!line.startsWith('Dialogue:')) continue;
      firstDialogue ??= i;
      final parts = line.substring(9).split(',');
      if (parts.length < names.length) continue;
      final style = names.contains('style') ? parts[names.indexOf('style')].trim() : '';
      if (style.isNotEmpty) styles[style] = (styles[style] ?? 0) + 1;
    }
    if (firstDialogue == null) return null;

    var style = 'Default';
    var most = 0;
    for (final e in styles.entries) {
      if (e.value > most || (e.value == most && e.key == 'Default')) {
        style = e.key;
        most = e.value;
      }
    }
    final seconds = length.inMilliseconds ~/ 1000;
    final end = '${seconds ~/ 3600}:${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}.00';
    final ours = 'Dialogue: ${[
      for (final n in names)
        switch (n) {
          'layer' => '0',
          'marked' => 'Marked=0',
          'start' => '0:00:00.00',
          'end' => end,
          'style' => style,
          'marginl' || 'marginr' || 'marginv' => '0',
          'text' => '{\\an8}$text',
          _ => '',
        },
    ].join(',')}';

    final at = formatRow != null && formatRow < firstDialogue ? formatRow + 1 : firstDialogue;
    return [
      for (var i = 0; i < lines.length; i++) ...[
        if (i == at) ours,
        lines[i],
      ],
    ];
  }
}
