import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'section_chrome.dart' show NetImage;

void dismissKeyboard([PointerDownEvent? _]) => FocusManager.instance.primaryFocus?.unfocus();

class ImageLinks {
  static const maxLength = 500;

  static String? problem(String url) {
    final u = url.trim();
    if (u.isEmpty) return null;
    if (u.length > maxLength) return 'That link is too long.';
    final uri = Uri.tryParse(u);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return 'Image links must start with https://';
    final host = uri.host.toLowerCase();
    if (host == 'localhost' || RegExp(r'^[0-9.]+$').hasMatch(host) || host.contains(':') || RegExp(r'\.(local|internal|lan)$').hasMatch(host)) {
      return "That link can't be used.";
    }
    return null;
  }

  static String? warning(String url) {
    final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
    if (host.endsWith('discordapp.com') || host.endsWith('discordapp.net') || host.endsWith('discord.com')) {
      return 'Discord links expire after a while. Imgur or another image host lasts.';
    }
    return null;
  }

  static String sized(String url, {int? width, int? height}) {
    final uri = Uri.tryParse(url);
    final host = uri?.host.toLowerCase() ?? '';
    if (host == 'image.tmdb.org' || host.endsWith('.nflxso.net')) return url;
    if (host == 'i.imgur.com' && uri != null) return _imgur(uri, (width ?? 0) > (height ?? 0) ? width! : (height ?? 0));
    return Uri.https('wsrv.nl', '/', {
      'url': url,
      if (width != null) 'w': '$width',
      if (height != null) 'h': '$height',
      if (width != null && height != null) 'fit': 'cover',
      'output': 'webp',
      'n': '-1',
    }).toString();
  }

  static String _imgur(Uri uri, int size) {
    final m = RegExp(r'^/([A-Za-z0-9]{5,8})\.(png|jpe?g|webp)$', caseSensitive: false).firstMatch(uri.path);
    if (m == null) return uri.toString();
    final copy = size <= 0 ? '' : (size <= 320 ? 'm' : (size <= 640 ? 'l' : (size <= 1024 ? 'h' : '')));
    return Uri.https('i.imgur.com', '/${m[1]}$copy.${m[2]}').toString();
  }
}

class LinkedImage extends StatelessWidget {
  const LinkedImage({super.key, required this.url, required this.width, required this.height, required this.fallback});
  final String url;
  final double width;
  final double height;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) return fallback;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return CachedNetworkImage(
      imageUrl: ImageLinks.sized(url, width: (width * dpr).round(), height: (height * dpr).round()),
      width: width,
      height: height,
      fit: BoxFit.cover,
      memCacheWidth: NetImage.decodeWidthFor(context, width),
      fadeInDuration: const Duration(milliseconds: 160),
      placeholder: (_, _) => fallback,
      errorWidget: (_, _, _) => fallback,
    );
  }
}

class ImageLinkEditor extends StatefulWidget {
  const ImageLinkEditor({super.key, this.initial = '', this.circle = false, required this.onValid});
  final String initial;
  final bool circle;
  final ValueChanged<String?> onValid;

  @override
  State<ImageLinkEditor> createState() => _ImageLinkEditorState();
}

enum _Check { empty, checking, ok, bad }

class _ImageLinkEditorState extends State<ImageLinkEditor> {
  late final _c = TextEditingController(text: widget.initial);
  Timer? _debounce;
  _Check _state = _Check.empty;
  String? _note;
  String _loaded = '';
  ImageStream? _stream;
  ImageStreamListener? _listener;

  Size get _size => widget.circle ? const Size(128, 128) : const Size(600, 240);

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
    if (widget.initial.isNotEmpty) _check(widget.initial);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _stopListening();
    _c.dispose();
    super.dispose();
  }

  void _stopListening() {
    if (_stream != null && _listener != null) _stream!.removeListener(_listener!);
    _stream = null;
    _listener = null;
  }

  void _changed() {
    _debounce?.cancel();
    final url = _c.text.trim();
    if (url == _loaded && _state == _Check.ok) return;
    widget.onValid(null);
    if (url.isEmpty) {
      _stopListening();
      setState(() {
        _state = _Check.empty;
        _note = null;
      });
      return;
    }
    final problem = ImageLinks.problem(url);
    if (problem != null) {
      _stopListening();
      setState(() {
        _state = _Check.bad;
        _note = problem;
      });
      return;
    }
    setState(() {
      _state = _Check.checking;
      _note = null;
    });
    _debounce = Timer(const Duration(milliseconds: 500), () => _check(url));
  }

  void _check(String url) {
    _stopListening();
    final provider = CachedNetworkImageProvider(ImageLinks.sized(url, width: _size.width.round(), height: _size.height.round()));
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (_, _) {
        if (!mounted || _c.text.trim() != url) return;
        setState(() {
          _state = _Check.ok;
          _loaded = url;
          _note = ImageLinks.warning(url);
        });
        widget.onValid(url);
      },
      onError: (_, _) {
        if (!mounted || _c.text.trim() != url) return;
        setState(() {
          _state = _Check.bad;
          _note = "That link doesn't open as an image.";
        });
      },
    );
    stream.addListener(listener);
    _stream = stream;
    _listener = listener;
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.circle ? 112.0 : 340.0;
    final h = widget.circle ? 112.0 : 136.0;
    final frame = Container(
      width: w,
      height: h,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: VesperColors.ink.withValues(alpha: .05),
        shape: widget.circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: widget.circle ? null : BorderRadius.circular(18),
      ),
      child: switch (_state) {
        _Check.checking => SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.textDim)),
        _Check.bad => const Icon(Icons.broken_image_outlined, color: Color(0xFFFF8A8C)),
        _Check.empty => Icon(Icons.image_outlined, color: VesperColors.textFaint),
        _Check.ok => const SizedBox.shrink(),
      },
    );
    final preview = _state == _Check.ok
        ? ClipRRect(
            borderRadius: BorderRadius.circular(widget.circle ? w : 14),
            child: LinkedImage(url: _loaded, width: w, height: h, fallback: frame),
          )
        : frame;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: KeyedSubtree(key: ValueKey('$_state$_loaded'), child: preview),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          onTapOutside: dismissKeyboard,
          controller: _c,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          maxLength: ImageLinks.maxLength,
          style: const TextStyle(fontSize: 14),
          cursorColor: VesperColors.accent,
          decoration: InputDecoration(
            counterText: '',
            hintText: 'https://i.imgur.com/….png',
            hintStyle: TextStyle(color: VesperColors.textFaint),
            prefixIcon: Icon(Icons.link_rounded, size: 19, color: VesperColors.textFaint),
            filled: true,
            fillColor: VesperColors.ink.withValues(alpha: .05),
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: BorderSide(color: VesperColors.ink.withValues(alpha: .06)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(18),
              borderSide: BorderSide(color: VesperColors.accent.withValues(alpha: .7), width: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _note ??
              switch (_state) {
                _Check.ok => 'Looks good. This is how others will see it.',
                _Check.checking => 'Checking the link…',
                _ => 'Paste a direct link to a JPG, PNG, GIF or WebP. GIFs stay animated.',
              },
          style: TextStyle(
            fontSize: 12.5,
            color: _state == _Check.bad
                ? const Color(0xFFFF8A8C)
                : (_note != null ? VesperColors.star : (_state == _Check.ok ? const Color(0xFF3DDC97) : VesperColors.textDim)),
          ),
        ),
      ],
    );
  }
}
