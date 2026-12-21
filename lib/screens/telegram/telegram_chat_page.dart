
import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../data/telegram/telegram.dart';
import '../../widgets/common.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'telegram_page.dart' show TgVideoFeed, tgVideoGrid;
import 'telegram_widgets.dart';
import '../../widgets/ambient.dart';

class TelegramChatPage extends StatefulWidget {
  const TelegramChatPage({super.key, required this.chat});
  final TgChat chat;

  @override
  State<TelegramChatPage> createState() => _TelegramChatPageState();
}

class _TelegramChatPageState extends State<TelegramChatPage> {
  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _feed = TgVideoFeed();
  final TelegramBackend _tg = Telegram.i;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _feed.addListener(_changed);
    _tg.places.addListener(_changed);
    _scroll.addListener(_nearEnd);
    _feed.start(_tg.videos(widget.chat));
  }

  @override
  void dispose() {
    _feed.removeListener(_changed);
    _tg.places.removeListener(_changed);
    _feed.dispose();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _nearEnd() {
    if (_scroll.hasClients && _scroll.position.extentAfter < 700) unawaited(_feed.more());
  }

  void _find(String text) {
    final q = text.trim();
    if (q == _query) return;
    setState(() => _query = q);
    _feed.start(_tg.videos(widget.chat, query: q));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.chat;
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context), right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    final kind = [c.kindLabel, if (c.username != null && c.username!.isNotEmpty) '@${c.username}'].join(' · ');
    final count = _feed.videos.length;
    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const Positioned(top: -220, right: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, top, right, 18),
              sliver: SliverToBoxAdapter(
                child: SectionHeader(
                  title: c.title,
                  subtitle: _feed.done && count > 0 ? '$kind · $count ${count == 1 ? 'video' : 'videos'}' : kind,
                  trailing: Padding(padding: const EdgeInsets.only(left: 12), child: TgAvatar(chat: c, size: phone ? 44 : 56)),
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: FadeSlideIn(
                      delay: const Duration(milliseconds: 90),
                      offset: 10,
                      child: VesperSearchField(controller: _search, hint: 'Search this chat', busy: _feed.loading && _feed.videos.isEmpty && _query.isNotEmpty, onSubmit: _find),
                    ),
                  ),
                ),
              ),
            ),
            ...tgVideoGrid(
              context,
              _feed,
              empty: _query.isEmpty ? 'No videos here' : 'Nothing found',
              emptyBody: _query.isEmpty ? 'Videos and video files sent to this chat show up here.' : 'No video in this chat matches "$_query".',
            ),
            SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
          ]),
        ),
      ]),
    );
  }
}
