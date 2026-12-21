
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/lean.dart';
import '../../core/theme.dart';
import '../../data/telegram/telegram.dart';
import '../../widgets/common.dart';

const _palette = [0xFFE17076, 0xFFFAA774, 0xFFA695E7, 0xFF7BC862, 0xFF6EC9CB, 0xFF65AADD, 0xFFEE7AAE];

Color tgChatColor(String key) => Color(_palette[key.codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff) % _palette.length]);

String tgDate(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final day = DateTime(d.year, d.month, d.day), today = DateTime(n.year, n.month, n.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final m = months[d.month - 1];
  return d.year == n.year ? '${d.day} $m' : '${d.day} $m ${d.year}';
}

class _Bytes extends StatelessWidget {
  const _Bytes(this.bytes, {required this.width, this.soft = false});
  final Uint8List bytes;
  final double width;

  final bool soft;

  @override
  Widget build(BuildContext context) {
    final px = (width * MediaQuery.devicePixelRatioOf(context)).round().clamp(16, 960);
    return Image.memory(
      bytes,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      cacheWidth: soft ? null : px,
      filterQuality: soft ? FilterQuality.medium : FilterQuality.low,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }
}

class TgAvatar extends StatefulWidget {
  const TgAvatar({super.key, required this.chat, this.size = 44});
  final TgChat chat;
  final double size;

  @override
  State<TgAvatar> createState() => _TgAvatarState();
}

class _TgAvatarState extends State<TgAvatar> {
  Future<Uint8List?>? _photo;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(TgAvatar old) {
    super.didUpdateWidget(old);
    if (old.chat.key != widget.chat.key) _load();
  }

  void _load() => _photo = widget.chat.hasPhoto ? Telegram.i.photo(widget.chat) : null;

  @override
  Widget build(BuildContext context) {
    final c = widget.chat;
    final s = widget.size;
    final initials = Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [tgChatColor(c.key), Color.lerp(tgChatColor(c.key), Colors.black, .25)!]),
      ),
      child: c.kind == TgChatKind.saved
          ? Icon(Icons.bookmark_rounded, color: Colors.white, size: s * .48)
          : Text(c.initials, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: s * .36, letterSpacing: -.3)),
    );
    return SizedBox.square(
      dimension: s,
      child: ClipOval(
        child: FutureBuilder<Uint8List?>(
          future: _photo,
          builder: (context, snap) {
            final photo = snap.data;
            if (photo != null) return _Bytes(photo, width: s);
            if (c.preview != null) return _Bytes(c.preview!, width: s, soft: true);
            return initials;
          },
        ),
      ),
    );
  }
}

class TgChatTile extends StatelessWidget {
  const TgChatTile({super.key, required this.chat, required this.onTap});
  final TgChat chat;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = chat;
    final line = [c.kindLabel, if (c.username != null && c.username!.isNotEmpty) '@${c.username}'].join(' · ');
    return Pressable(
      onTap: onTap,
      focusScale: 1.02,
      builder: (context, hovered, pressed) => AnimatedScale(
        scale: pressed ? .98 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: Lean.time(const Duration(milliseconds: 160)),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: VesperColors.ink.withValues(alpha: hovered ? .1 : .045),
          ),
          child: Row(children: [
            TgAvatar(chat: c),
            const SizedBox(width: 12),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                const SizedBox(height: 3),
                Text(line, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: VesperColors.textDim)),
              ]),
            ),
            if (c.unread > 0) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(color: VesperColors.accent, borderRadius: BorderRadius.circular(14)),
                child: Text(c.unread > 999 ? '999+' : '${c.unread}', style: TextStyle(color: VesperColors.onAccent, fontSize: 11, fontWeight: FontWeight.w800)),
              ),
            ],
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, size: 20, color: hovered ? VesperColors.text : VesperColors.textFaint),
          ]),
        ),
      ),
    );
  }
}

class TgThumb extends StatefulWidget {
  const TgThumb({super.key, required this.video, this.progress, this.hovered = false, this.width = 320});
  final TgVideo video;
  final double? progress;
  final bool hovered;
  final double width;

  @override
  State<TgThumb> createState() => _TgThumbState();
}

class _TgThumbState extends State<TgThumb> {
  Future<Uint8List?>? _thumb;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(TgThumb old) {
    super.didUpdateWidget(old);
    if (old.video.id != widget.video.id) _load();
  }

  void _load() => _thumb = widget.video.hasThumb ? Telegram.i.thumbnail(widget.video) : null;

  @override
  Widget build(BuildContext context) {
    final v = widget.video;
    final dur = tgDuration(v.duration);
    final q = v.quality;
    final color = tgChatColor(v.chatKey);
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Stack(fit: StackFit.expand, children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color.lerp(color, VesperColors.bg, .55)!, Color.lerp(color, Colors.black, .7)!],
            ),
          ),
        ),
        if (v.preview != null) _Bytes(v.preview!, width: widget.width, soft: true),
        FutureBuilder<Uint8List?>(
          future: _thumb,
          builder: (context, snap) => snap.data == null ? const SizedBox.shrink() : _Bytes(snap.data!, width: widget.width),
        ),
        if (v.preview == null && !v.hasThumb) Center(child: Icon(Icons.movie_outlined, size: 34, color: Colors.white.withValues(alpha: .55))),
        const Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 46,
          child: DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Color(0x99000000)])),
          ),
        ),
        if (q.isNotEmpty)
          Positioned(
            left: 8,
            top: 8,
            child: _Badge(text: q, color: q == '4K' || q == '1440p' ? VesperColors.accent : Colors.black.withValues(alpha: .62), dark: q == '4K' || q == '1440p'),
          ),
        if (dur.isNotEmpty) Positioned(right: 8, bottom: 8, child: _Badge(text: dur, color: Colors.black.withValues(alpha: .62))),
        if (widget.hovered)
          Center(
            child: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: .55)),
              child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 28),
            ),
          ),
        if (widget.progress != null && widget.progress! > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 4,
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: widget.progress!.clamp(0.0, 1.0),
              child: ColoredBox(color: VesperColors.accent),
            ),
          ),
      ]),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.color, this.dark = false});
  final String text;
  final Color color;
  final bool dark;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: TextStyle(color: dark ? VesperColors.onAccent : Colors.white, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .2)),
      );
}

const tgCaption = 62.0;

class TgVideoCard extends StatelessWidget {
  const TgVideoCard({super.key, required this.video, required this.onTap, this.onLongPress, this.progress, this.showChat = false});
  final TgVideo video;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final double? progress;

  final bool showChat;

  @override
  Widget build(BuildContext context) {
    final v = video;
    final facts = [
      if (showChat && v.chatTitle.isNotEmpty) v.chatTitle,
      tgSize(v.size),
      if (!showChat) tgDate(v.date),
    ].where((s) => s.isNotEmpty).join(' · ');
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      focusScale: 1.03,
      focusRadius: 14,
      builder: (context, hovered, pressed) => AnimatedScale(
        scale: pressed ? .97 : 1,
        duration: const Duration(milliseconds: 120),
        child: LayoutBuilder(
          builder: (context, box) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: TgThumb(video: v, hovered: hovered, progress: progress, width: box.maxWidth)),
            SizedBox(
              height: tgCaption,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    v.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, height: 1.25, color: hovered ? VesperColors.text : VesperColors.textSoft),
                  ),
                  const Spacer(),
                  Text(facts, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: VesperColors.textDim)),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

Future<Object?> askTelegramProxy(BuildContext context) => showDialog<Object>(context: context, builder: (_) => const _ProxyDialog());

class TgRemove {
  const TgRemove();
}

class _ProxyDialog extends StatefulWidget {
  const _ProxyDialog();

  @override
  State<_ProxyDialog> createState() => _ProxyDialogState();
}

class _ProxyDialogState extends State<_ProxyDialog> {
  final _link = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  void _save() {
    final p = TgProxy.parse(_link.text);
    if (p == null) {
      setState(() => _error = "That isn't a proxy link. It looks like tg://proxy?server=…&port=…&secret=… or socks5://host:port");
      return;
    }
    Navigator.pop(context, p);
  }

  @override
  Widget build(BuildContext context) {
    final had = Telegram.i.proxy.value;
    return AlertDialog(
      backgroundColor: VesperColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      title: const Text('Proxy for Telegram', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      content: SizedBox(
        width: 440,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            'Where Telegram is blocked, Vesper Movies can reach it through a proxy, as the Telegram app does. '
            'Paste an MTProxy link (tg://proxy?…, t.me/proxy?…) or a SOCKS5 one (tg://socks?…, socks5://host:port).',
            style: TextStyle(color: VesperColors.textDim, height: 1.35, fontSize: 13),
          ),
          if (had != null) ...[
            const SizedBox(height: 10),
            Text('Now: ${had.label}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _link,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            onSubmitted: (_) => _save(),
            cursorColor: VesperColors.accent,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: 'tg://proxy?server=…',
              hintStyle: TextStyle(color: VesperColors.textFaint, fontSize: 14),
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
        ]),
      ),
      actions: [
        if (had != null) TextButton(onPressed: () => Navigator.pop(context, const TgRemove()), child: const Text('Remove proxy', style: TextStyle(color: VesperColors.alert))),
        TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel', style: TextStyle(color: VesperColors.textDim))),
        TextButton(onPressed: _save, child: Text('Use it', style: TextStyle(color: VesperColors.accent, fontWeight: FontWeight.w800))),
      ],
    );
  }
}

Future<Object?> askTelegramAppKey(BuildContext context) => showDialog<Object>(context: context, builder: (_) => const _KeyDialog());

class _KeyDialog extends StatefulWidget {
  const _KeyDialog();

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _id = TextEditingController();
  final _hash = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _id.dispose();
    _hash.dispose();
    super.dispose();
  }

  void _save() {
    final id = int.tryParse(_id.text.trim());
    final hash = _hash.text.trim().toLowerCase();
    if (id == null || id <= 0) {
      setState(() => _error = 'The api_id is the number my.telegram.org shows.');
      return;
    }
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(hash)) {
      setState(() => _error = 'The api_hash is 32 letters and digits.');
      return;
    }
    Navigator.pop(context, (id, hash));
  }

  InputDecoration _field(String hint) => InputDecoration(hintText: hint, hintStyle: TextStyle(color: VesperColors.textFaint, fontSize: 14));

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: const Text('Your own Telegram app key', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 440,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              'Sign in at my.telegram.org, open "API development tools" and create an app (any title). '
              'It shows an api_id and an api_hash: put them here. They stay on this device.',
              style: TextStyle(color: VesperColors.textDim, height: 1.35, fontSize: 13),
            ),
            const SizedBox(height: 14),
            TextField(controller: _id, keyboardType: TextInputType.number, autocorrect: false, cursorColor: VesperColors.accent, decoration: _field('api_id (a number)')),
            const SizedBox(height: 8),
            TextField(
              controller: _hash,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) => _save(),
              cursorColor: VesperColors.accent,
              decoration: _field('api_hash (32 characters)').copyWith(errorText: _error, errorMaxLines: 3),
            ),
          ]),
        ),
        actions: [
          if (Telegram.i.ownKey.value) TextButton(onPressed: () => Navigator.pop(context, const TgRemove()), child: const Text("Use Vesper Movies's own", style: TextStyle(color: VesperColors.alert))),
          TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel', style: TextStyle(color: VesperColors.textDim))),
          TextButton(onPressed: _save, child: Text('Save', style: TextStyle(color: VesperColors.accent, fontWeight: FontWeight.w800))),
        ],
      );
}
