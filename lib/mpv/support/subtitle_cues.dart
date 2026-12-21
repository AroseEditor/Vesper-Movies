
class SubtitleCue {
  const SubtitleCue(this.start, this.end, this.text);

  final double start;
  final double end;

  final String text;

  @override
  String toString() => '[${start.toStringAsFixed(3)} → ${end.toStringAsFixed(3)}] $text';
}

class SubtitleCues {
  SubtitleCues(List<SubtitleCue> cues) : cues = List.unmodifiable(cues..sort((a, b) => a.start.compareTo(b.start))) {
    var longest = 0.0;
    for (final c in this.cues) {
      if (c.end - c.start > longest) longest = c.end - c.start;
    }
    _longest = longest;
  }

  static final empty = SubtitleCues(<SubtitleCue>[]);

  final List<SubtitleCue> cues;
  late final double _longest;

  bool get isEmpty => cues.isEmpty;

  static SubtitleCues parse(String content) {
    var text = content;
    if (text.startsWith('﻿')) text = text.substring(1);
    text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final head = text.trimLeft();
    final List<SubtitleCue> cues;
    if (head.startsWith('WEBVTT')) {
      cues = _blocks(text, vtt: true);
    } else if (text.contains('[Script Info]') || text.contains('[Events]') || RegExp(r'^Dialogue:', multiLine: true).hasMatch(text)) {
      cues = _ass(text);
    } else {
      cues = _blocks(text, vtt: false);
    }
    return cues.isEmpty ? empty : SubtitleCues(cues);
  }

  String textAt(double seconds) {
    if (cues.isEmpty) return '';
    var lo = 0, hi = cues.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (cues[mid].start <= seconds) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final from = seconds - _longest;
    String? one;
    List<String>? many;
    for (var i = lo - 1; i >= 0 && cues[i].start >= from; i--) {
      final c = cues[i];
      if (seconds >= c.end) continue;
      if (one == null) {
        one = c.text;
      } else {
        (many ??= [one]).insert(0, c.text);
      }
    }
    if (many != null) return many.join('\n');
    return one ?? '';
  }

  double? nextChangeAfter(double seconds) {
    double? next;
    void take(double t) {
      if (t > seconds && (next == null || t < next!)) next = t;
    }

    var lo = 0, hi = cues.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (cues[mid].start <= seconds) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo < cues.length) take(cues[lo].start);
    final from = seconds - _longest;
    for (var i = lo - 1; i >= 0 && cues[i].start >= from; i--) {
      take(cues[i].end);
    }
    return next;
  }


  static final _timing = RegExp(
    r'^\s*((?:\d+:)?\d{1,2}:\d{1,2}(?:[.,]\d{1,3})?)\s*-->\s*((?:\d+:)?\d{1,2}:\d{1,2}(?:[.,]\d{1,3})?)',
  );

  static List<SubtitleCue> _blocks(String text, {required bool vtt}) {
    final out = <SubtitleCue>[];
    final lines = text.split('\n');
    var i = 0;
    while (i < lines.length) {
      final m = _timing.firstMatch(lines[i]);
      if (m == null) {
        if (vtt && RegExp(r'^(NOTE|STYLE|REGION)\b').hasMatch(lines[i])) {
          while (i < lines.length && lines[i].trim().isNotEmpty) {
            i++;
          }
        }
        i++;
        continue;
      }
      final start = _clock(m[1]!), end = _clock(m[2]!);
      i++;
      final rows = <String>[];
      while (i < lines.length && lines[i].trim().isNotEmpty) {
        if (_timing.hasMatch(lines[i])) {
          if (rows.isNotEmpty && RegExp(r'^\s*\d+\s*$').hasMatch(rows.last)) rows.removeLast();
          break;
        }
        rows.add(lines[i]);
        i++;
      }
      final said = _plain(rows.join('\n'));
      if (start != null && end != null && end > start && said.isNotEmpty) out.add(SubtitleCue(start, end, said));
    }
    return out;
  }

  static double? _clock(String s) {
    final parts = s.replaceAll(',', '.').split(':');
    if (parts.length < 2 || parts.length > 3) return null;
    var total = 0.0;
    for (final p in parts) {
      final v = double.tryParse(p);
      if (v == null) return null;
      total = total * 60 + v;
    }
    return total;
  }

  static String _plain(String s) {
    var t = s.replaceAll(RegExp(r'\{\\[^}]*\}'), '').replaceAll(RegExp(r'</?[A-Za-z0-9:.][^>\n]*>'), '');
    t = t.replaceAll('&nbsp;', ' ').replaceAll('&amp;', '&').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&lrm;', '').replaceAll('&rlm;', '');
    return t.split('\n').map((r) => r.trim()).where((r) => r.isNotEmpty).join('\n');
  }


  static List<SubtitleCue> _ass(String text) {
    final out = <SubtitleCue>[];
    var startAt = 1, endAt = 2, textAt = 9, fields = 10;
    for (final raw in text.split('\n')) {
      final line = raw.trimLeft();
      if (line.startsWith('Format:') && line.toLowerCase().contains('text')) {
        final names = line.substring(7).split(',').map((n) => n.trim().toLowerCase()).toList();
        final s = names.indexOf('start'), e = names.indexOf('end'), t = names.indexOf('text');
        if (s >= 0 && e >= 0 && t >= 0) {
          startAt = s;
          endAt = e;
          textAt = t;
          fields = names.length;
        }
        continue;
      }
      if (!line.startsWith('Dialogue:')) continue;
      final parts = line.substring(9).split(',');
      if (parts.length < fields) continue;
      final said = textAt == fields - 1 ? parts.sublist(textAt).join(',') : parts[textAt];
      final start = _clock(parts[startAt].trim()), end = _clock(parts[endAt].trim());
      if (start == null || end == null || end <= start) continue;
      if (RegExp(r'\{[^}]*\\p[1-9]').hasMatch(said)) continue;
      final plain = said
          .replaceAll(RegExp(r'\{[^}]*\}'), '')
          .replaceAll(r'\N', '\n')
          .replaceAll(r'\n', '\n')
          .replaceAll(r'\h', ' ')
          .split('\n')
          .map((r) => r.trim())
          .where((r) => r.isNotEmpty)
          .join('\n');
      if (plain.isNotEmpty) out.add(SubtitleCue(start, end, plain));
    }
    return out;
  }
}
