import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show Clipboard, ClipboardData, FilteringTextInputFormatter, LengthLimitingTextInputFormatter, TextInputFormatter;
import 'package:url_launcher/url_launcher.dart';

import '../../data/subtitles/whisper_sync.dart' show WhisperModel, WhisperModels, whisperOffered;
import '../../widgets/image_link_editor.dart' show dismissKeyboard;
import '../../data/sources/addons.dart';
import '../../data/sources/plugins/js_plugins.dart' show PluginEntry, PluginLog, PluginRepoInfo, PluginRepos;
import '../../data/sources/plugins/plugin_catalogs.dart' show PluginCatalogs;
import 'plugin_index_page.dart';
import '../../core/nav.dart' show ShellRoute;
import '../../data/catalog/meta_addons.dart' show MetaAddons;
import '../../data/catalog/tmdb_key.dart' show TmdbKey;
import '../../data/discord/discord_presence.dart' show DiscordPresence;
import '../../data/discord/discord_status.dart' show DiscordStatus;
import '../../data/net.dart' show EncryptedDns;
import '../home/addon_home.dart' show AddonHome;
import '../home/home_look.dart';
import '../../data/catalog/unreleased.dart';
import '../../data/sources/film_sources/febbox.dart' show FebBoxUser;
import '../../data/sources/film_sources/febbox_account.dart';
import '../../data/sources/film_sources/film_sources.dart';
import '../../data/sources/film_sources/source_settings.dart';
import '../../data/sources/torrents.dart';
import '../../data/playback/intro_db.dart' show SegmentKind;
import '../../core/platform/device_performance.dart' show DevicePerformance;
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/platform/tizen_tv.dart';
import '../../data/phone_edit/phone_session.dart';
import '../../data/playback/playback_report.dart';
import '../../data/playback/player_engine.dart';
import '../player/player_info.dart' show showReportCard;
import 'phone_edit_dialog.dart';
import 'recent_playbacks.dart';
import '../../data/usenet/usenet.dart' show Usenet;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import '../../core/accent.dart';
import '../../core/compat.dart' show reorderTo;
import '../../core/layout.dart';
import '../../core/nav_sections.dart';
import '../telegram/telegram_settings.dart';
import '../../core/platform/smooth_motion.dart';
import '../../data/downloads/download_folder.dart';
import '../../data/downloads/downloads.dart' show Downloads;
import '../../core/theme.dart';
import '../../core/lean.dart';
import '../../core/tv_theme.dart';
import '../../data/app_settings.dart';
import '../../data/updates/updater.dart';
import '../../data/usage/usage_count.dart';
import '../../widgets/dialogs/update_dialog.dart';
import '../../data/sources/debrid/debrid.dart';
import '../../data/subtitles/subtitle_style.dart';
import '../../data/trackers/tracker.dart';
import '../../data/trackers/tracker_hub.dart';
import '../../widgets/trackers/import_dialog.dart';
import '../../widgets/trackers/tracker_signin.dart';
import '../../widgets/service_logos.dart';
import '../../data/manga/manga_library.dart';
import '../../data/novel/novel_library.dart' show NovelFontFamily, NovelHistory, NovelReaderSettings, NovelReaderTheme;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/gamepad.dart' show Gamepad;
import '../../dpad/dpad_root.dart' show DpadBackScope, backBindings;
import '../../dpad/input_mode_tracker.dart' show InputMode, InputModeTracker;
import '../../widgets/common.dart';
import '../../widgets/voice_search.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import '../../widgets/m3.dart';
import '../../widgets/tv.dart';
import 'avatar_picker.dart';
import '../../data/profiles/profiles.dart';
import '../profiles/profiles_page.dart' show openProfiles;
import '../../data/usenet/newznab.dart' show Newznab;
import '../../data/usenet/nntp.dart' show NntpResult, NntpTarget, nntpResultText, testProvider;
import '../../data/usenet/usenet_engine.dart' show UsenetEngine;
import '../../data/usenet/usenet_play.dart' show UsenetPlay;
import '../../data/usenet/usenet_profile_json.dart';
import '../../data/usenet/usenet_sources.dart';
import 'backup_settings.dart';
import 'lan_sync_settings.dart';
import 'usenet_stats_view.dart' show UsenetDiagnosticsCard, UsenetStatisticsSection;
import 'usenet_tuner_dialog.dart' show showConnectionTuner;
import '../../models/translation/translation_models.dart';
import '../../data/translation/local_llama_ffi.dart';
import '../../data/translation/local_model_manager.dart';
import '../../data/translation/translation_settings.dart';
import '../../data/translation/translation_service.dart';
import '../../widgets/ambient.dart';
import '../../core/look.dart';

part 'usenet_settings.dart';
part 'ai_translation_settings.dart';

Color get _card => Look.fill;
const _danger = Color(0xFFF26B6B);

enum _Tab {
  account('Account', 'Your name, avatar and profiles, Discord and connected services.', Icons.person_outline_rounded),
  appearance('Appearance', 'How Vesper Movies looks: the style, Home, title pages, the player and the navbar.', Icons.palette_outlined),
  playback('Playback', 'How videos play, and their subtitles. Saved on this device.', Icons.play_circle_outline_rounded),
  sources('Sources', 'Where films and shows come from: the built-in sources, your addons and your own services.', Icons.dns_outlined),
  reading('Reading', 'Novels and manga: the reader, and translating them with AI.', Icons.menu_book_outlined),
  devices('Devices & backup', 'Your other devices on this network, and backups of your settings and libraries.', Icons.devices_rounded),
  about('About', 'Vesper Movies, its version and where to find us, and resets.', Icons.info_outline_rounded);

  const _Tab(this.label, this.blurb, this.icon);
  final String label;
  final String blurb;
  final IconData icon;
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.addons = false, this.translation = false, this.backup = false});
  static const route = 'profile';

  final bool addons;

  final bool translation;

  final bool backup;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  static _Tab _last = _Tab.account;
  late _Tab _tab = _asked?.tab ?? _last;

  late ({_Tab tab, String? part, int n})? _asked = widget.backup
      ? (tab: _Tab.devices, part: 'Backup & Restore', n: 0)
      : widget.translation
          ? (tab: _Tab.reading, part: 'AI translation', n: 0)
          : widget.addons
              ? (tab: _Tab.sources, part: 'Addons', n: 0)
              : null;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    if (_asked != null) _last = _tab;
  }

  void _openPart(_Tab tab, String part) => setState(() {
        _tab = _last = tab;
        _asked = (tab: tab, part: part, n: (_asked?.n ?? 0) + 1);
      });

  ({String? part, int n})? _askedOf(_Tab tab) => _asked?.tab == tab ? (part: _asked!.part, n: _asked!.n) : null;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _pick(_Tab t) => setState(() {
        _tab = _last = t;
        _asked = (tab: t, part: null, n: (_asked?.n ?? 0) + 1);
      });

  Widget _content() => AnimatedSwitcher(
    duration: Lean.on ? Duration.zero : const Duration(milliseconds: 220),
    child: KeyedSubtree(
      key: ValueKey(_tab),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_tab.label,
              style: tvLook
                  ? Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)
                  : const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -.8)),
          const SizedBox(height: 6),
          Text(_tab.blurb, style: TextStyle(fontSize: 13, color: VesperColors.textDim)),
          const SizedBox(height: 26),
          switch (_tab) {
            _Tab.account => _Parts(tab: 'Account', open: _askedOf(_Tab.account), parts: [
                _Part('Profile', 'Your name and avatar, profiles, Discord and connected services', Icons.person_outline_rounded, (_) => const _AccountTab()),
              ]),
            _Tab.appearance => _AppearanceTab(open: _askedOf(_Tab.appearance)),
            _Tab.playback => _PlaybackTab(open: _askedOf(_Tab.playback)),
            _Tab.sources => _Parts(tab: 'Sources', open: _askedOf(_Tab.sources), parts: [
                _Part('Built-in sources', 'Where films and shows play from, and in what order. Synced with your account', Icons.dns_outlined, (_) => const _SourcesTab()),
                _Part('Addons', 'Stremio addons and plugins for catalogs, sources and subtitles. Synced with your account', Icons.extension_outlined, (_) => const _AddonsTab()),
                _Part('Debrid', 'Stream torrents from a debrid service instead of peer to peer. Saved on this device', Icons.cloud_download_outlined, (_) => const _DebridTab()),
                _Part('Usenet', 'Your own Usenet providers and Newznab indexers. Saved on this device', Icons.newspaper_outlined, (_) => const _UsenetTab()),
                _Part('Telegram', 'Videos from your Telegram chats and channels. Saved on this device', Icons.chat_bubble_outline_rounded, (_) => const TelegramSettingsView()),
              ]),
            _Tab.reading => _Parts(tab: 'Reading', open: _askedOf(_Tab.reading), parts: [
                _Part('WebNovel reader', 'Theme, font, tap navigation and auto-scroll defaults', Icons.history_edu_outlined, (_) => const _WebNovelSection()),
                _Part('AI translation', 'Google Translate, Gemini, OpenAI, OpenRouter, DeepSeek, Mistral, NVIDIA or Ollama, for novels and manga', Icons.translate_rounded, (_) => const _AiTranslationTab()),
              ]),
            _Tab.devices => _Parts(tab: 'Devices & backup', open: _askedOf(_Tab.devices), parts: [
                _Part('LAN Sync', 'Watch history, lists and settings in step across your home network, no cloud', Icons.devices_rounded, (_) => const LanSyncSettingsView()),
                _Part('Backup & Restore', 'Your settings, libraries and addons to a file, the clipboard or a browser, and back', Icons.settings_backup_restore_rounded, (_) => const BackupSettingsView()),
              ]),
            _Tab.about => _Parts(tab: 'About', open: _askedOf(_Tab.about), parts: [
                _Part('About Vesper Movies', 'Its version, updates and where to find us', Icons.info_outline_rounded, (_) => const _AboutTab()),
                _Part('Danger zone', "Resets that can't be undone", Icons.warning_amber_rounded, (_) => const _DangerTab()),
              ]),
          },
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 30);

    return Material(
      color: Ambient.base(context),
      child: Stack(
        children: [
          PageScrollbar(
            controller: _scroll,
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, top, right, 0),
                  sliver: SliverToBoxAdapter(
                    child: RepaintBoundary(
                      child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1100),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (Navigator.of(context).canPop()) ...[
                              Transform.translate(
                                offset: const Offset(-8, 0),
                                child: BackLink(onTap: () => Navigator.of(context).maybePop()),
                              ),
                              const SizedBox(height: 14),
                            ],
                            const _Header(),
                            const SizedBox(height: 34),
                            if (phone) ...[
                              SizedBox(
                                height: 40,
                                child: DpadRail(
                                  child: ListView(
                                    scrollDirection: Axis.horizontal,
                                    children: [
                                      for (final t in _Tab.values)
                                        Padding(
                                          padding: const EdgeInsets.only(right: 6),
                                          child: FilterChipPill(label: t.label, selected: _tab == t, tab: true, onTap: () => _pick(t)),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 20),
                              _content(),
                            ] else
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 220,
                                    child: DpadRail(
                                      axis: Axis.vertical,
                                      child: Column(
                                        children: [for (final t in _Tab.values) _SideItem(tab: t, selected: _tab == t, onTap: () => _pick(t))],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 40),
                                  Expanded(child: _content()),
                                ],
                              ),
                          ],
                        ),
                      ),
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}


class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final size = phone ? 84.0 : 116.0;
    final avatar = Pressable(
      tooltip: 'Change avatar',
      onTap: () => showAvatarPicker(context),
      builder: (context, hovered, _) => Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Look.fill,
            ),
            child: ProfileAvatar(size: size - 10),
          ),
          Positioned(
            right: 2,
            bottom: 2,
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: VesperColors.bg, width: 3),
              ),
              child: const Icon(Icons.edit_rounded, size: 13, color: Colors.black),
            ),
          ),
        ],
      ),
    );

    final info = ListenableBuilder(
      listenable: AppSettings.displayName,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppSettings.displayName.value,
            style: Look.display(phone ? 34 : 50),
          ),
          const SizedBox(height: 8),
          Text('Local profile', style: TextStyle(fontSize: 14, color: VesperColors.textDim)),
          const SizedBox(height: 3),
          Text('Everything stays on this device', style: TextStyle(fontSize: 12.5, color: VesperColors.textFaint)),
        ],
      ),
    );

    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (PlatformDetector.isTV() && PhoneSession.available)
          _SmallButton(label: 'Edit on your phone', icon: Icons.qr_code_2_rounded, onTap: () => showPhoneEditDialog(context)),
      ],
    );

    if (phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              avatar,
              const SizedBox(width: 18),
              Expanded(child: info),
            ],
          ),
          const SizedBox(height: 16),
          actions,
        ],
      );
    }
    return Row(
      children: [
        avatar,
        const SizedBox(width: 30),
        Expanded(child: info),
        actions,
      ],
    );
  }
}

class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: AppSettings.avatarUrl,
    builder: (context, url, _) {
      final fallback = Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: VesperColors.surfaceHi,
        ),
        child: Icon(Icons.person_rounded, size: size * .6, color: VesperColors.textDim),
      );
      return SizedBox.square(
        dimension: size,
        child: url == null
            ? fallback
            : ClipOval(
                child: CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  fadeInDuration: const Duration(milliseconds: 200),
                  errorWidget: (_, _, _) => fallback,
                ),
              ),
      );
    },
  );
}


class _SmallButton extends StatelessWidget {
  const _SmallButton({required this.label, required this.onTap, this.icon, this.primary = false, this.danger = false});
  final String label;
  final IconData? icon;
  final VoidCallback onTap;
  final bool primary;
  final bool danger;

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => tvLook
      ? primary
          ? TvButton(icon: icon, label: label, onTap: onTap)
          : TvButton.outlined(icon: icon, label: label, onTap: onTap)
      : M3Button(icon: icon, label: label, onTap: onTap, danger: danger, kind: primary ? M3Kind.filled : M3Kind.tonal);

  Widget _vyse(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) {
      final fg = primary ? VesperColors.onPill : (danger ? _danger : VesperColors.text);
      return AnimatedScale(
        scale: pressed ? .95 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.fromLTRB(icon == null ? 18 : 14, 11, 18, 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: primary
                ? VesperColors.pill(hovered, rest: const Color(0xFFF1F1F5), lit: Colors.white)
                : danger
                ? _danger.withValues(alpha: hovered ? .2 : .1)
                : VesperColors.ink.withValues(alpha: hovered ? .14 : .07),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 16, color: fg), const SizedBox(width: 7)],
              Text(
                label,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _SideItem extends StatelessWidget {
  const _SideItem({required this.tab, required this.selected, required this.onTap});
  final _Tab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) {
    const pad = EdgeInsets.only(bottom: 4);
    if (tvLook) {
      return Padding(
        padding: pad,
        child: TvListItem(
          headline: tab.label,
          leading: Icon(tab.icon),
          selected: selected,
          dense: true,
          autofocusFallback: selected,
          content: selected ? null : Theme.of(context).colorScheme.onSurfaceVariant,
          onTap: onTap,
        ),
      );
    }
    return Padding(
      padding: pad,
      child: M3NavPill(
        label: tab.label,
        icon: Icon(tab.icon),
        selected: selected,
        autofocusFallback: selected,
        onTap: onTap,
      ),
    );
  }

  Widget _vyse(BuildContext context) {
    final fg = selected ? VesperColors.text : VesperColors.textDim;
    return Pressable(
      onTap: onTap,
      autofocusFallback: selected,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: VesperColors.ink.withValues(alpha: hovered && !selected ? .06 : 0),
        ),
        child: Row(
          children: [
            Padding(padding: const EdgeInsets.only(right: 12), child: Visor(on: selected, axis: Axis.vertical, length: 20, thickness: 4)),
            Icon(tab.icon, size: 19, color: fg),
            const SizedBox(width: 12),
            Text(
              tab.label,
              style: TextStyle(fontSize: 15.5, letterSpacing: -.2, fontWeight: FontWeight.w600, color: hovered ? VesperColors.text : fg),
            ),
          ],
        ),
      ),
    );
  }
}

class _StreamingModeNote extends StatelessWidget {
  const _StreamingModeNote();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AppSettings.streamingMode,
    builder: (context, on, _) {
      final text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(on ? 'Streaming mode is on' : 'Streaming mode is off', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            on
                ? "Videos play from Vesper Movies's own sources, so your addons and plugins aren't used for sources. To use them, turn Streaming mode off."
                : 'When you play something, you pick a source from your addons and plugins.',
            style: TextStyle(fontSize: 13, color: VesperColors.textDim, height: 1.35),
          ),
        ],
      );
      final button = _SmallButton(
        label: on ? 'Turn off Streaming mode' : 'Turn Streaming mode back on',
        icon: on ? Icons.toggle_off_outlined : Icons.toggle_on_outlined,
        primary: on,
        onTap: () => AppSettings.streamingMode.set(!on),
      );
      final icon = Icon(on ? Icons.info_outline_rounded : Icons.check_circle_outline_rounded, size: 20, color: on ? VesperColors.accent : VesperColors.textDim);
      return Container(
        margin: const EdgeInsets.only(bottom: 30),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: on ? VesperColors.accent.withValues(alpha: .1) : Colors.white.withValues(alpha: .03),
          borderRadius: BorderRadius.circular(18),
        ),
        child: LayoutBuilder(
          builder: (context, c) => c.maxWidth >= 560
              ? Row(
                  children: [
                    icon,
                    const SizedBox(width: 14),
                    Expanded(child: text),
                    const SizedBox(width: 16),
                    button,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [icon, const SizedBox(width: 12), Expanded(child: text)],
                    ),
                    const SizedBox(height: 14),
                    button,
                  ],
                ),
        ),
      );
    },
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.subtitle});
  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 34),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: tvLook
                ? Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)
                : Look.heading),
        if (subtitle != null) ...[const SizedBox(height: 5), Text(subtitle!, style: TextStyle(fontSize: 13, color: VesperColors.textDim))],
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            color: _card,
            borderRadius: BorderRadius.circular(Look.panel),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 4),
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[if (i > 0) Divider(height: 1, thickness: 1, color: VesperColors.stroke), children[i]],
            ],
          ),
        ),
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.title, this.subtitle, this.subtitleWidget, this.trailing, this.below, this.leading});
  final String title;

  final Widget? leading;
  final String? subtitle;

  final Widget? subtitleWidget;
  final Widget? trailing;
  final Widget? below;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 14)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  if (subtitleWidget != null || subtitle != null) ...[
                    const SizedBox(height: 4),
                    subtitleWidget ?? Text(subtitle!, style: TextStyle(fontSize: 13, color: VesperColors.textDim, height: 1.35)),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 16), trailing!],
          ],
        ),
        if (below != null) ...[const SizedBox(height: 14), below!],
      ],
    ),
  );
}

class _SyncByWordsRow extends StatefulWidget {
  const _SyncByWordsRow();

  @override
  State<_SyncByWordsRow> createState() => _SyncByWordsRowState();
}

class _SyncByWordsRowState extends State<_SyncByWordsRow> {
  final _models = WhisperModels.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_models.find().then((path) {
      if (path == null && _models.progress.value == null && AppSettings.subtitleSyncAi.value) AppSettings.subtitleSyncAi.set(false);
    }));
  }

  Future<void> _set(bool on) async {
    if (!on) {
      _models.cancel();
      AppSettings.subtitleSyncAi.set(false);
      await _models.delete();
      return;
    }
    AppSettings.subtitleSyncAi.set(true);
    if (!await _models.download()) AppSettings.subtitleSyncAi.set(false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.subtitleSyncAi, _models.progress, _models.status, _models.ready]),
    builder: (context, _) {
      final model = WhisperModel.forDevice;
      final busy = _models.progress.value != null;
      final note = _models.status.value ??
          (_models.ready.value != null
              ? 'Speech model on this device (${model.size}). Turn off to remove it'
              : 'Hears the words spoken and matches them to the lines: exact, even under music. Downloads a ${model.size} speech model once; it runs on this device');
      return _Row(
        title: 'Recognise the words spoken',
        subtitle: busy ? null : note,
        subtitleWidget: busy
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(note, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim)),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: _models.progress.value, minHeight: 3),
                ],
              )
            : null,
        trailing: _Switch(value: AppSettings.subtitleSyncAi.value, onChanged: (v) => unawaited(_set(v))),
      );
    },
  );
}

class _Toggle extends StatelessWidget {
  const _Toggle(this.setting);
  final Setting<bool> setting;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: setting,
    builder: (context, on, _) => _Switch(value: on, onChanged: setting.set),
  );
}

class _Switch extends StatelessWidget {
  const _Switch({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => M3Switch(value: value, onChanged: onChanged);

  Widget _vyse(BuildContext context) {
    final on = value;
    return Pressable(
      onTap: () => onChanged(!on),
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        width: 50,
        height: 28,
        padding: const EdgeInsets.all(3),
        alignment: on ? Alignment.centerRight : Alignment.centerLeft,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: on ? VesperColors.accent : VesperColors.ink.withValues(alpha: hovered ? .2 : .12),
        ),
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(color: on ? VesperColors.onAccent : Colors.white, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

class _Segmented<T> extends StatelessWidget {
  const _Segmented({required this.setting, required this.options, required this.label});
  final Setting<T> setting;
  final List<T> options;
  final String Function(T) label;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<T>(
    valueListenable: setting,
    builder: (context, value, _) => _Choice<T>(value: value, options: options, label: label, onChanged: setting.set),
  );
}

class _Choice<T> extends StatelessWidget {
  const _Choice({required this.value, required this.options, required this.label, required this.onChanged});
  final T value;
  final List<T> options;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) => M3Segments<T>(value: value, options: options, label: label, onChanged: onChanged);

  Widget _vyse(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(color: VesperColors.ink.withValues(alpha: .05), borderRadius: BorderRadius.circular(14)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final o in options)
          Pressable(
            onTap: () => onChanged(o),
            builder: (context, hovered, _) => AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                color: o == value ? VesperColors.ink.withValues(alpha: .16) : VesperColors.ink.withValues(alpha: hovered ? .06 : 0),
              ),
              child: Text(
                label(o),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: o == value ? VesperColors.text : VesperColors.textDim),
              ),
            ),
          ),
      ],
    ),
  );
}

class _Part {
  const _Part(this.title, this.blurb, this.icon, this.build);
  final String title;
  final String blurb;
  final IconData icon;
  final Widget Function(BuildContext context) build;
}

class _Parts extends StatefulWidget {
  const _Parts({required this.tab, required this.parts, this.open});

  final String tab;
  final List<_Part> parts;

  final ({String? part, int n})? open;

  @override
  State<_Parts> createState() => _PartsState();
}

class _PartsState extends State<_Parts> {
  late String? _open = widget.open?.part;

  @override
  void didUpdateWidget(_Parts old) {
    super.didUpdateWidget(old);
    final ask = widget.open;
    if (ask == null || ask.n == old.open?.n) return;
    final part = ask.part;
    part == null ? _close(refocus: false) : _show(part);
  }
  final _rows = <String, FocusNode>{};
  final _back = FocusNode(debugLabel: 'Settings part: back');
  final _inside = FocusNode(debugLabel: 'Settings part: its settings', canRequestFocus: false, skipTraversal: true);

  FocusNode _row(String title) => _rows.putIfAbsent(title, () => FocusNode(debugLabel: 'Settings part: $title'));

  @override
  void dispose() {
    for (final n in _rows.values) {
      n.dispose();
    }
    _back.dispose();
    _inside.dispose();
    super.dispose();
  }

  bool get _dpad => InputModeTracker.currentMode == InputMode.keyboard;

  void _show(String title) {
    setState(() => _open = title);
    if (!_dpad) return;
    void land() {
      if (!mounted || _open != title) return;
      final f = FocusManager.instance.primaryFocus;
      if (f != null && f != _back && _inside.hasFocus) return;
      if (!_back.canRequestFocus) return;
      _back.requestFocus();
      _back.focusInDirection(TraversalDirection.down);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      land();
      Timer(const Duration(milliseconds: 80), land);
    });
  }

  void _close({bool refocus = true}) {
    final was = _open;
    if (was == null) return;
    setState(() => _open = null);
    if (!_dpad || !refocus) return;
    void land() {
      final n = _row(was);
      if (mounted && !n.hasFocus && n.canRequestFocus) n.requestFocus();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      land();
      Timer(const Duration(milliseconds: 80), land);
    });
  }

  @override
  Widget build(BuildContext context) {
    final part = widget.parts.where((p) => p.title == _open).firstOrNull;
    if (part == null) {
      return Container(
        margin: const EdgeInsets.only(bottom: 34),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(Look.panel)),
        child: DpadRail(
          axis: Axis.vertical,
          child: Column(children: [
            for (var i = 0; i < widget.parts.length; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 1, color: VesperColors.stroke),
              _PartRow(part: widget.parts[i], focusNode: _row(widget.parts[i].title), onTap: () => _show(widget.parts[i].title)),
            ],
          ]),
        ),
      );
    }
    return DpadBackScope(
      onBack: () {
        if (_open == null) return false;
        _close();
        return true;
      },
      child: CallbackShortcuts(
        bindings: backBindings(_close),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Transform.translate(offset: const Offset(-8, 0), child: _PartBack(label: 'Back to ${widget.tab}', focusNode: _back, onTap: _close)),
          const SizedBox(height: 10),
          Row(children: [
            Text(part.title,
                style: tvLook
                    ? Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)
                    : Look.display(28)),
          ]),
          const SizedBox(height: 4),
          Text(part.blurb, style: TextStyle(fontSize: 13, color: VesperColors.textDim)),
          const SizedBox(height: 20),
            Focus(focusNode: _inside, child: part.build(context)),
          ],
        ),
      ),
    );
  }
}

class _PartRow extends StatelessWidget {
  const _PartRow({required this.part, required this.focusNode, required this.onTap});
  final _Part part;
  final FocusNode focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusNode: focusNode,
    focusRadius: 20,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: hovered ? Look.fill : Colors.transparent,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(children: [
        Icon(part.icon, size: 22, color: hovered ? VesperColors.text : VesperColors.textDim),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(part.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text(part.blurb, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim, height: 1.3)),
          ]),
        ),
        const SizedBox(width: 10),
        Icon(Icons.chevron_right_rounded, color: VesperColors.textFaint),
      ]),
    ),
  );
}

class _PartBack extends StatelessWidget {
  const _PartBack({required this.label, required this.focusNode, required this.onTap});
  final String label;
  final FocusNode focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusNode: focusNode,
    focusRadius: 8,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.fromLTRB(6, 5, 12, 5),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: hovered ? VesperColors.ink.withValues(alpha: .1) : Colors.transparent),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.chevron_left_rounded, size: 20, color: hovered ? VesperColors.text : VesperColors.textDim),
        Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: hovered ? VesperColors.text : VesperColors.textDim)),
      ]),
    ),
  );
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({required this.setting, required this.options, required this.label});
  final Setting<T> setting;
  final List<T> options;
  final String Function(T) label;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<T>(
    valueListenable: setting,
    builder: (context, value, _) => PopupMenuButton<T>(
      tooltip: '',
      color: VesperColors.surfaceHi,
      initialValue: value,
      onSelected: setting.set,
      itemBuilder: (_) => [for (final o in options) PopupMenuItem(value: o, height: 38, child: Text(label(o)))],
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
        decoration: BoxDecoration(color: VesperColors.ink.withValues(alpha: .07), borderRadius: BorderRadius.circular(14)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label(value), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
          const SizedBox(width: 6),
          Icon(Icons.expand_more_rounded, size: 18, color: VesperColors.textDim),
        ]),
      ),
    ),
  );
}


class _AccountTab extends StatelessWidget {
  const _AccountTab();

  Future<void> _rename(BuildContext context) async {
    final c = TextEditingController(text: AppSettings.displayName.value);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: const Text('Display name', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: c,
            autofocus: true,
            maxLength: 24,
            onSubmitted: (v) => Navigator.pop(ctx, v),
            decoration: const InputDecoration(hintText: 'Your name'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    );
    c.dispose();
    if (name != null && name.trim().isNotEmpty) AppSettings.displayName.set(name.trim());
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _Section(
        title: 'Profile',
        children: [
          ValueListenableBuilder(
            valueListenable: AppSettings.avatarLabel,
            builder: (context, label, _) => _Row(
              title: 'Avatar',
              subtitle: label ?? 'Default',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ProfileAvatar(size: 44),
                  const SizedBox(width: 12),
                  _SmallButton(label: 'Change avatar', onTap: () => showAvatarPicker(context)),
                ],
              ),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: AppSettings.displayName,
            builder: (context, name, _) => _Row(
              title: 'Display name',
              subtitle: name,
              trailing: _SmallButton(label: 'Rename', onTap: () => _rename(context)),
            ),
          ),
          ValueListenableBuilder<List<Profile>>(
            valueListenable: Profiles.list,
            builder: (context, list, _) => _Row(
              title: 'Profiles',
              subtitle: list.isEmpty
                  ? 'Up to ${Profiles.most} people, each with their own Continue watching, lists, settings and Trakt, Simkl and AniList'
                  : 'Watching as ${Profiles.current?.name ?? 'you'} · ${list.length} of ${Profiles.most} profiles',
              trailing: _SmallButton(label: list.isEmpty ? 'Add a profile' : 'Switch', onTap: () => openProfiles(context)),
            ),
          ),
        ],
      ),
      const _ConnectedServices(),
      if (DiscordStatus.here) const _DiscordSection(),
    ],
  );
}

class _DiscordSection extends StatelessWidget {
  const _DiscordSection();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AppSettings.discord,
    builder: (context, on, _) => _Section(
      title: 'Discord',
      subtitle: 'Your Discord status shows what you watch, listen to and read here while the Discord app is open on this computer. '
          'Private Parties never show. Saved on this device.',
      children: [
        _Row(
          title: 'Show on Discord',
          subtitleWidget: ValueListenableBuilder<bool>(
            valueListenable: DiscordPresence.connected,
            builder: (context, linked, _) => Text(
              !on ? 'Off: nothing from Vesper Movies on your status' : (linked ? 'Connected to Discord' : 'Waiting for the Discord app'),
              style: TextStyle(fontSize: 13, color: VesperColors.textDim, height: 1.35),
            ),
          ),
          trailing: _Toggle(AppSettings.discord),
        ),
        if (on)
          _Row(
            title: 'Show titles',
            subtitle: 'Names and posters of films, shows, songs, books and manga. Off: only "Watching a movie", "Listening to music" and the like',
            trailing: _Toggle(AppSettings.discordTitles),
          ),
      ],
    ),
  );
}

class _ConnectedServices extends StatelessWidget {
  const _ConnectedServices();

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }

  static String _status(TrackerState s) {
    if (!s.configured) return 'Not set up yet';
    if (!s.connected) return 'Not connected';
    if (s.reconnect) return 'Sign in again to keep it updated${s.pending > 0 ? ' · ${s.pending} waiting' : ''}';
    return [
      s.userName.isEmpty ? 'Connected' : 'Connected as ${s.userName}',
      if (s.expiresSoon) 'sign-in ends soon',
      if (s.pending > 0) '${s.pending} waiting' else if (s.lastSync != null) 'updated ${_ago(s.lastSync!)}',
      if (s.note != null && s.pending > 0) s.note!,
      if (s.unmatched > 0) '${s.unmatched} not found there',
      if (s.problem != null) "last update didn't go through: ${s.problem}",
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Map<TrackerId, TrackerState>>(
    valueListenable: TrackerHub.states,
    builder: (context, states, _) {
      final anime = states[TrackerId.anilist]?.connected ?? false;
      return _Section(
        title: 'Connected services',
        subtitle: 'What you watch in Vesper Movies keeps your lists there up to date. Signing in stays on this device.',
        children: [
          for (final id in TrackerId.values) ...[
            if (states[id] case final s?) ...[
              _Row(
                leading: ServiceLogo(switch (id) {
                  TrackerId.anilist => Service.anilist,
                  TrackerId.simkl => Service.simkl,
                  TrackerId.trakt => Service.trakt,
                }, size: 38),
                title: id.label,
                subtitle: _status(s),
                trailing: !s.configured
                    ? null
                    : !s.connected
                    ? _SmallButton(label: 'Connect', onTap: () => connectTracker(context, id))
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (s.reconnect || s.expiresSoon) ...[
                            _SmallButton(label: 'Reconnect', primary: true, onTap: () => connectTracker(context, id)),
                            const SizedBox(width: 8),
                          ],
                          _SmallButton(label: 'Disconnect', onTap: () => TrackerHub.disconnect(id)),
                        ],
                      ),
              ),
              if (s.connected && !s.reconnect)
                _Row(
                  title: 'Import from ${id.label}',
                  subtitle: id == TrackerId.simkl
                      ? 'Plan to watch, watching and on hold into My List; every film and episode you watched ticked in History'
                      : 'Your watchlist into My List, what you watched into History',
                  trailing: _SmallButton(label: 'Import', onTap: () => importFromTracker(context, id)),
                ),
              if (s.connected && id == TrackerId.anilist)
                _Row(
                  title: 'Update ${id.label} progress',
                  subtitle: 'Anime episodes you finish here count there',
                  trailing: _Toggle(AppSettings.trackAniList),
                ),
              if (s.connected && id == TrackerId.anilist)
                _Row(
                  title: 'Update ${id.label} manga progress',
                  subtitle: 'Manga chapters you read to the end here count on your manga list there',
                  trailing: _Toggle(AppSettings.trackAniListManga),
                ),
              if (s.connected && id == TrackerId.simkl) ...[
                _Row(title: 'Scrobble what I watch', subtitle: 'Films, shows and anime, as you play them', trailing: _Toggle(AppSettings.simklScrobble)),
                _Row(title: 'Sync My List', subtitle: 'Adding here puts it on your Simkl plan to watch', trailing: _Toggle(AppSettings.simklList)),
                _Row(
                  title: 'History removals reach Simkl',
                  subtitle: 'Removing a title from History here also clears its watch history on Simkl',
                  trailing: _Toggle(AppSettings.simklHistory),
                ),
              ],
              if (s.connected && id == TrackerId.trakt) ...[
                _Row(title: 'Scrobble what I watch', subtitle: 'Films, shows and anime, as you play them', trailing: _Toggle(AppSettings.traktScrobble)),
                _Row(title: 'Sync My List', subtitle: 'Adding here puts it on your Trakt watchlist', trailing: _Toggle(AppSettings.traktList)),
                _Row(
                  title: 'History removals reach Trakt',
                  subtitle: 'Removing a title from History here also removes the plays Vesper Movies sent to Trakt',
                  trailing: _Toggle(AppSettings.traktHistory),
                ),
              ],
            ],
          ],
          if (anime)
            _Row(
              title: 'Count rewatches',
              subtitle: 'Finishing episode 1 of something you completed starts a rewatch there',
              trailing: _Toggle(AppSettings.trackRewatches),
            ),
        ],
      );
    },
  );
}

class _AppearanceTab extends StatelessWidget {
  const _AppearanceTab({this.open});
  final ({String? part, int n})? open;

  @override
  Widget build(BuildContext context) => _Parts(
    tab: 'Appearance',
    open: open,
    parts: [
      _Part('Look', 'Style, light or dark, interface size and the accent', Icons.palette_outlined, (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
            _Section(title: 'Look', children: [
              ValueListenableBuilder<String>(
                valueListenable: AppSettings.themeStyle,
                builder: (context, style, _) => _Row(
                  title: 'Style',
                  subtitle: style == 'solid'
                      ? "Solid: Material 3's controls, in your accent"
                      : "Vesper Movies: its own controls. Either way pages are black, lit by the artwork they're about",
                  below: _Segmented<String>(
                    setting: AppSettings.themeStyle,
                    options: const ['glow', 'solid'],
                    label: (s) => s == 'solid' ? 'Solid' : 'Vesper Movies',
                  ),
                ),
              ),
              if (!PlatformDetector.isTV())
                _Row(
                  title: 'Light or dark',
                  subtitle: 'Dark by default. System follows your device',
                  below: _Segmented<String>(
                    setting: AppSettings.themeMode,
                    options: const ['dark', 'light', 'system'],
                    label: (m) => switch (m) {
                      'light' => 'Light',
                      'system' => 'System',
                      _ => 'Dark',
                    },
                  ),
                ),
              const _ScaleRow(),
              if (SmoothMotion.offered)
                _Row(
                  title: 'Smooth motion',
                  subtitle: "Draws Vesper Movies at your screen's fastest refresh rate (90 or 120 Hz) when it has one. Uses a little more battery",
                  trailing: _Toggle(AppSettings.smoothMotion),
                ),
            ]),
            Padding(
              padding: const EdgeInsets.only(bottom: 34),
              child: ValueListenableBuilder(
                valueListenable: AppSettings.themeId,
                builder: (context, id, _) => LayoutBuilder(
                  builder: (context, c) {
                    const gap = 14.0;
                    final cols = c.maxWidth > 760 ? 3 : (c.maxWidth > 460 ? 2 : 1);
                    final w = (c.maxWidth - gap * (cols - 1)) / cols;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final t in appThemes)
                          SizedBox(
                            width: w,
                            child: _ThemeCard(theme: t, selected: t.id == id, onTap: () => AppSettings.themeId.set(t.id)),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
        ],
      )),
      _Part('Home', 'Cards, rows, the hero, and titles not out yet', Icons.home_outlined, (context) => const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [_HomeLookSection(), _UnreleasedSection()],
      )),
      _Part('Title pages', 'What a film or show page shows', Icons.movie_outlined, (context) => const _TitlePagesSection()),
      _Part('Player', 'What shows over the video', Icons.smart_display_outlined, (context) => _Section(
        title: 'Player',
        children: [
          _Row(
            title: 'Content warning',
            subtitle: "For a few seconds when a film or an episode starts: its age rating and what's in it "
                '(violence, language, nudity, drugs), top left',
            trailing: _Toggle(AppSettings.contentWarning),
          ),
          if (_handheld) const _SidewaysRow(),
        ],
      )),
      if (PlatformDetector.isTV())
        _Part('Interface', 'Animations, frame timing and the renderer on this TV', Icons.tv_rounded, (context) => _Section(
          title: 'Interface',
          children: [const _LeanRow(), const _FrameTimingRow(), if (defaultTargetPlatform == TargetPlatform.android) const _RendererRow()],
        )),
      _Part('Navigation', 'The tabs in the navigation bar and their order', Icons.view_sidebar_outlined, (context) => const _Navigation()),
    ],
  );
}

class _UnreleasedSection extends StatelessWidget {
  const _UnreleasedSection();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.unreleased,
    builder: (context, _, _) {
      final mode = Unreleased.mode;
      return _Section(
        title: 'Not out yet',
        children: [
          _Row(
            title: 'Unreleased titles',
            subtitle: mode.blurb,
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<UnreleasedMode>(
                value: mode,
                options: UnreleasedMode.values,
                label: (m) => m.label,
                onChanged: (m) => AppSettings.unreleased.set(m.name),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _TitlePagesSection extends StatelessWidget {
  const _TitlePagesSection();

  @override
  Widget build(BuildContext context) => _Section(
    title: 'Title pages',
    children: [
      _Row(
        title: 'Complete franchise',
        subtitle: "A film's page lists every film of its series, numbered in release order, in a Franchise tab",
        trailing: _Toggle(AppSettings.franchise),
      ),
    ],
  );
}

class _WebNovelSection extends StatelessWidget {
  const _WebNovelSection();

  Widget _step({required double value, required double min, required double max, required double by, required String Function(double) label, required ValueChanged<double> onChanged}) {
    double to(double v) => double.parse(v.clamp(min, max).toStringAsFixed(2));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _RoundIcon(icon: Icons.remove_rounded, onTap: value > min + 1e-6 ? () => onChanged(to(value - by)) : null),
        SizedBox(
          width: 78,
          child: Text(label(value), textAlign: TextAlign.center, maxLines: 1, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        _RoundIcon(icon: Icons.add_rounded, onTap: value < max - 1e-6 ? () => onChanged(to(value + by)) : null),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<NovelReaderSettings>(
    valueListenable: NovelReaderSettings.current,
    builder: (context, s, _) {
      void save(NovelReaderSettings n) => NovelReaderSettings.save(n);
      return _Section(
        title: 'WebNovel reader',
        subtitle: 'How chapters open: the page, the text and the reading controls. The reader changes them for itself too.',
        children: [
          _Row(
            title: 'Theme',
            subtitle: 'The page and the text colours',
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<NovelReaderTheme>(value: s.theme, options: NovelReaderTheme.values, label: (t) => t.label, onChanged: (t) => save(s.copyWith(theme: t))),
            ),
          ),
          _Row(
            title: 'Font',
            subtitle: "The chapters' typeface",
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<NovelFontFamily>(value: s.fontFamily, options: NovelFontFamily.values, label: (f) => f.label, onChanged: (f) => save(s.copyWith(fontFamily: f))),
            ),
          ),
          _Row(
            title: 'Text size',
            subtitle: 'How big the text is',
            trailing: _step(value: s.fontSize, min: 13, max: 30, by: 1, label: (v) => '${v.round()} px', onChanged: (v) => save(s.copyWith(fontSize: v))),
          ),
          _Row(
            title: 'Line height',
            subtitle: 'Space between lines',
            trailing: _step(value: s.lineHeight, min: 1.25, max: 2.25, by: .05, label: (v) => v.toStringAsFixed(2), onChanged: (v) => save(s.copyWith(lineHeight: v))),
          ),
          _Row(
            title: 'Paragraph spacing',
            subtitle: 'Space between paragraphs',
            trailing: _step(value: s.paragraphSpacing, min: 6, max: 32, by: 2, label: (v) => '${v.round()} px', onChanged: (v) => save(s.copyWith(paragraphSpacing: v))),
          ),
          _Row(
            title: 'Column width',
            subtitle: 'How wide the text runs at most',
            trailing: _step(value: s.maxWidth, min: 540, max: 1080, by: 30, label: (v) => '${v.round()} px', onChanged: (v) => save(s.copyWith(maxWidth: v))),
          ),
          _Row(
            title: 'Brightness',
            subtitle: 'The page dimmed for reading in the dark',
            trailing: _step(value: s.brightness, min: .35, max: 1, by: .05, label: (v) => '${(v * 100).round()}%', onChanged: (v) => save(s.copyWith(brightness: v))),
          ),
          _Row(
            title: 'Justify text',
            subtitle: 'Paragraphs straight on both sides',
            trailing: _Switch(value: s.justifyText, onChanged: (v) => save(s.copyWith(justifyText: v))),
          ),
          _Row(
            title: 'Tap the edges to scroll',
            subtitle: 'A tap on the left or right margin moves a page; in the middle it shows the controls',
            trailing: _Switch(value: s.tapToScroll, onChanged: (v) => save(s.copyWith(tapToScroll: v))),
          ),
          _Row(
            title: 'Smooth page turns',
            subtitle: 'A page glides into place instead of jumping',
            trailing: _Switch(value: s.pageTurnAnimation, onChanged: (v) => save(s.copyWith(pageTurnAnimation: v))),
          ),
          if (PlatformDetector.isMobile(context))
            _Row(
              title: 'Volume buttons turn pages',
              subtitle: 'Volume up and down move a page',
              trailing: _Switch(value: s.volumeKeyTurn, onChanged: (v) => save(s.copyWith(volumeKeyTurn: v))),
            ),
          _Row(
            title: 'Auto-scroll speed',
            subtitle: 'How fast the page moves by itself',
            trailing: _step(value: s.autoScrollSpeed, min: 10, max: 120, by: 5, label: (v) => '${v.round()} px/s', onChanged: (v) => save(s.copyWith(autoScrollSpeed: v))),
          ),
          _Row(
            title: 'Keep the screen on',
            subtitle: "The screen doesn't go to sleep while you read",
            trailing: _Switch(value: s.keepScreenAwake, onChanged: (v) => save(s.copyWith(keepScreenAwake: v))),
          ),
          _Row(
            title: 'Progress bar',
            subtitle: "A thin line along the bottom: how far into the chapter you are",
            trailing: _Switch(value: s.showProgressBar, onChanged: (v) => save(s.copyWith(showProgressBar: v))),
          ),
          _Row(
            title: 'Back to the defaults',
            subtitle: 'Every choice above as it first was',
            trailing: _SmallButton(label: 'Reset', icon: Icons.restart_alt_rounded, onTap: NovelReaderSettings.reset),
          ),
        ],
      );
    },
  );
}

class _ControllersSection extends StatelessWidget {
  const _ControllersSection();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
    valueListenable: Gamepad.instance.connected,
    builder: (context, name, _) => _Section(
      title: 'Controllers',
      children: [
        _Row(
          title: 'Game controllers',
          subtitle: '${name != null ? '$name connected. ' : ''}A or Cross selects, B or Circle goes back, X or Square opens the menu, '
              'Y or Start plays and pauses, the bumpers skip episodes and the triggers seek',
          trailing: _Toggle(AppSettings.gamepad),
        ),
      ],
    ),
  );
}

class _HomeLookSection extends StatelessWidget {
  const _HomeLookSection();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: HomeLook.changes,
    builder: (context, _) {
      final cards = HomeLook.cards;
      return _Section(
        title: 'Home',
        subtitle: 'How Home lays out its rows of films and shows.',
        children: [
          _Row(
            title: 'Cards',
            subtitle: cards.blurb,
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<HomeCards>(
                value: cards,
                options: HomeCards.values,
                label: (c) => c.label,
                onChanged: (c) => AppSettings.homeCards.set(c.name),
              ),
            ),
          ),
          _Row(
            title: 'Card size',
            subtitle: 'Larger reads better from across the room; smaller fits more on the screen',
            below: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _Choice<HomeCardSize>(
                value: HomeLook.size,
                options: HomeCardSize.values,
                label: (s) => s.label,
                onChanged: (s) => AppSettings.homeCardSize.set(s.name),
              ),
            ),
          ),
          _Row(
            title: 'Hero carousel',
            subtitle: 'The big slideshow of featured titles at the top. Off: Home is only rows',
            trailing: _Toggle(AppSettings.homeHero),
          ),
          _Row(
            title: 'Genre and collection cards',
            subtitle: "Explore genres, and each addon's More from cards. Off: they're still in Discover",
            trailing: _Toggle(AppSettings.homeCategories),
          ),
          if (Addons.list.value.any((a) => !a.builtIn && !a.plugins && a.catalogs.isNotEmpty))
            _Row(
              title: 'Addon rows',
              subtitle: "Your Stremio addons' catalogs as rows on Home. Off: Home leaves them out; they're still in Discover",
              trailing: _Toggle(AppSettings.homeAddonRows),
            ),
          if (Addons.list.value.any((a) => a.plugins && a.catalogs.isNotEmpty))
            _Row(
              title: 'Plugin rows',
              subtitle: "Your plugin repositories' catalogs as rows on Home. Off: Home leaves them out; they're still in Discover",
              trailing: _Toggle(AppSettings.homePluginRows),
            ),
          _Row(
            title: 'On backdrop cards',
            subtitle: "The title's logo art, or its name in plain letters",
            trailing: _Choice<bool>(
              value: HomeLook.logos,
              options: const [true, false],
              label: (v) => v ? 'Logo' : 'Name',
              onChanged: AppSettings.homeLogos.set,
            ),
          ),
          _Row(
            title: 'Names under posters',
            subtitle: "The title and its year under every poster: Home, Discover, Movies, TV Shows, Anime, My List and a title's rows. On a TV they're always there",
            trailing: _Toggle(AppSettings.homeNames),
          ),
        ],
      );
    },
  );
}

bool get _handheld => (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) && !PlatformDetector.isTV();

class _SidewaysRow extends StatelessWidget {
  const _SidewaysRow();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AppSettings.playSideways,
    builder: (context, on, _) => _Row(
      title: 'Play videos sideways',
      subtitle: 'The player turns the screen sideways by itself. Off: it follows how you hold your phone',
      trailing: _Switch(value: on, onChanged: AppSettings.playSideways.set),
    ),
  );
}

class _AutoPipRow extends StatelessWidget {
  const _AutoPipRow();

  static bool get offered =>
      !kIsWeb &&
      !PlatformDetector.isTV() &&
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: AppSettings.autoPip,
    builder: (context, on, _) => _Row(
      title: 'Picture-in-picture when you leave',
      subtitle: defaultTargetPlatform == TargetPlatform.macOS
          ? "A playing video carries on in a small window when Vesper Movies's window is covered, minimised or hidden. "
                'Off: it stays where it is'
          : 'A playing video carries on in a small window when you go to the home screen. Off: it stays in the app',
      trailing: _Switch(value: on, onChanged: AppSettings.autoPip.set),
    ),
  );
}

class _LeanRow extends StatelessWidget {
  const _LeanRow();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: Lean.changes,
    builder: (context, on, _) => _Row(
      title: 'Lighter interface',
      subtitle: 'Fewer animations and effects, so Vesper Movies stays quick on this TV. Switch it off for the full look if your TV keeps up',
      trailing: _Switch(value: on, onChanged: Lean.choose),
    ),
  );
}

class _FrameTimingRow extends StatelessWidget {
  const _FrameTimingRow();

  @override
  Widget build(BuildContext context) => _Row(
    title: 'Show frame timing',
    subtitle: 'Graphs of how long each frame takes to draw, over every page, with the renderer, the picture memory in use and the screen size. For testing: a photo of it shows how this TV copes',
    trailing: _Toggle(AppSettings.frameTiming),
  );
}

class _RendererRow extends StatelessWidget {
  const _RendererRow();

  static String _label(String v) => switch (v) {
    'skia' => 'Skia',
    'impeller' => 'Impeller',
    _ => 'Automatic',
  };

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.renderer,
    builder: (context, chosen, _) {
      final auto = DevicePerformance.rendererAutomatic, now = DevicePerformance.renderer;
      return _Row(
        title: 'Renderer',
        subtitle: 'What draws Vesper Movies. One can be quicker than the other on a given TV: compare them with the frame timing. '
            'Automatic picks for this TV${auto == null ? '' : ' ($auto here)'}. A change applies the next time Vesper Movies starts'
            '${now == null ? '' : '; $now draws it now'}',
        below: _Choice<String>(
          value: const ['skia', 'impeller'].contains(chosen) ? chosen : '',
          options: const ['', 'skia', 'impeller'],
          label: _label,
          onChanged: AppSettings.renderer.set,
        ),
      );
    },
  );
}

class _Navigation extends StatelessWidget {
  const _Navigation();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([NavLayout.changes, AppSettings.phoneNav]),
    builder: (context, _) {
      final list = NavLayout.all;
      final more = AppSettings.phoneNav.value == 'more';
      final shown = NavLayout.visible;
      void move(int from, int to) {
        final next = [...list];
        next.insert(to, next.removeAt(from));
        NavLayout.setOrder(next);
      }

      return _Section(
        title: 'Navigation',
        subtitle: 'The sections in the navbar, in order: top to bottom on the rail; on a phone, ${more ? 'the first three in the bar and the rest under More' : 'left to right in a bar that slides'}. '
            'Drag a row or use the arrows to move it; switch one off to hide it. '
            'Vesper Movies opens on the first one showing, and Back returns to it. Profile and settings are always there.',
        children: [
          if (!PlatformDetector.isTV())
            _Row(
              title: 'Phone navbar',
              subtitle: more ? 'The first sections, and the rest behind More' : 'Every section, in a bar you slide sideways',
              below: _Segmented<String>(
                setting: AppSettings.phoneNav,
                options: const ['slide', 'more'],
                label: (v) => v == 'more' ? 'More button' : 'Sliding',
              ),
            ),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: list.length,
            // ignore: deprecated_member_use
            onReorder: reorderTo(move),
            proxyDecorator: (child, _, _) => Material(
              color: Colors.transparent,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: VesperColors.surfaceHi,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: child,
              ),
            ),
            itemBuilder: (context, i) {
              final on = shown.contains(list[i]);
              return _NavRow(
                key: ValueKey(list[i].id),
                item: list[i],
                index: i,
                count: list.length,
                on: on,
                first: list[i] == shown.first,
                locked: on && shown.length == 1,
                onMove: (d) => move(i, i + d),
              );
            },
          ),
          _Row(
            title: 'Default order',
            subtitle: 'Home first and every section showing',
            trailing: _SmallButton(label: 'Reset', icon: Icons.restart_alt_rounded, onTap: NavLayout.reset),
          ),
        ],
      );
    },
  );
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    super.key,
    required this.item,
    required this.index,
    required this.count,
    required this.on,
    required this.first,
    required this.locked,
    required this.onMove,
  });
  final NavItem item;
  final int index;
  final int count;
  final bool on;

  final bool first;

  final bool locked;
  final ValueChanged<int> onMove;

  @override
  Widget build(BuildContext context) {
    final accent = accentOf(context);
    final phone = Layout.isPhone(context);
    final handle = ReorderableDragStartListener(
      index: index,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Padding(
          padding: EdgeInsets.only(right: 10),
          child: Icon(Icons.drag_indicator_rounded, size: 20, color: VesperColors.textFaint),
        ),
      ),
    );
    final tint = on ? accent : VesperColors.textFaint;
    final badge = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        color: on ? accent.withValues(alpha: .16) : VesperColors.ink.withValues(alpha: .06),
      ),
      child: item.glyph != null
          ? Text(item.glyph!, style: TextStyle(fontSize: 16, height: 1, fontWeight: FontWeight.w700, color: tint))
          : Icon(on ? item.activeIcon : item.icon, size: 18, color: tint),
    );
    final info = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(item.label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: on ? VesperColors.text : VesperColors.textDim)),
        if (first) const _Kind('Opens first', Icons.flag_rounded),
        if (!on) const _Kind('Hidden', Icons.visibility_off_outlined),
      ],
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _IconAction(icon: Icons.arrow_upward_rounded, tooltip: 'Move up', onTap: index == 0 ? null : () => onMove(-1)),
        _IconAction(icon: Icons.arrow_downward_rounded, tooltip: 'Move down', onTap: index == count - 1 ? null : () => onMove(1)),
        const SizedBox(width: 8),
        Tooltip(
          message: locked ? 'At least one section stays on' : (on ? 'Hide this section' : 'Show this section'),
          child: _Switch(value: on, onChanged: (v) => NavLayout.setOn(item, v)),
        ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (index > 0) Divider(height: 1, thickness: 1, color: VesperColors.stroke),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: phone
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [handle, badge, const SizedBox(width: 14), Expanded(child: info)]),
                    const SizedBox(height: 6),
                    Align(alignment: Alignment.centerRight, child: controls),
                  ],
                )
              : Row(children: [handle, badge, const SizedBox(width: 16), Expanded(child: info), const SizedBox(width: 16), controls]),
        ),
      ],
    );
  }
}

class _ScaleRow extends StatelessWidget {
  const _ScaleRow();

  static const _sizes = [75, 85, 100, 115, 130, 150];

  @override
  Widget build(BuildContext context) => _Row(
    title: 'Interface size',
    subtitle: 'Everything bigger or smaller, on this device. Smaller fits more on the screen; bigger reads better from across the room',
    below: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: _Segmented<int>(
        setting: AppSettings.uiScale,
        options: _sizes,
        label: (s) => '$s%',
      ),
    ),
  );
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({required this.theme, required this.selected, required this.onTap});
  final AppTheme theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: selected ? Look.fillStrong : Look.fillFor(hovered),
        borderRadius: BorderRadius.circular(Look.panel),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: theme.swatch,
            ),
            child: selected ? Icon(Icons.check_rounded, size: 20, color: theme.swatch.computeLuminance() > .5 ? Colors.black : Colors.white) : null,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(theme.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                Text(
                  theme.about,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: VesperColors.textDim),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _PlaybackTab extends StatelessWidget {
  const _PlaybackTab({this.open});
  final ({String? part, int n})? open;

  static const _qualities = ['auto', 'best', '2160', '1080', '720', '480'];

  static String _quality(String q) => switch (q) {
    'best' => 'Best there is',
    '2160' => '4K',
    'auto' => 'Automatic',
    _ => '${q}p',
  };

  @override
  Widget build(BuildContext context) => _Parts(
    tab: 'Playback',
    open: open,
    parts: [
      _Part('Player', 'The engine, streaming mode, picture-in-picture and brightness', Icons.play_circle_outline_rounded, (context) => _Section(
        title: 'Player',
        children: [
          if (PlayerEngine.offered) const _EngineRow(),
          if (_AutoPipRow.offered) const _AutoPipRow(),
          if (!kIsWeb && !LinuxTv.isTv) ...[
            _Row(
              title: 'Prefer external player',
              subtitle: 'Open streams directly in VLC, MPC-HC, PotPlayer or your device player and keep Vesper Movies paused',
              trailing: _Toggle(AppSettings.preferExternalPlayer),
            ),
            ValueListenableBuilder<String>(
              valueListenable: AppSettings.externalPlayerName,
              builder: (context, picked, _) => _Row(
                title: 'External player app',
                subtitle: picked.isEmpty ? 'Automatic (first available app on this device)' : 'Prefers $picked when available',
                trailing: _Dropdown<String>(
                  setting: AppSettings.externalPlayerName,
                  options: const ['', 'VLC', 'MPC-HC', 'MPC-BE', 'PotPlayer', 'Infuse', 'Another app'],
                  label: (v) => v.isEmpty ? 'Automatic' : v,
                ),
              ),
            ),
          ],
          if (TizenTv.isTv)
            _Row(
              title: 'Convert films for the TV',
              subtitle: "Film files play the way this TV plays best. Sound it can't play (DTS, TrueHD) becomes Dolby Digital. "
                  'Off: files go to the TV as they are',
              trailing: _Toggle(AppSettings.tvConverter),
            ),
          _Row(
            title: 'Streaming mode',
            subtitle: "On: videos play right away from Vesper Movies's servers. Off: pick a source from your addons first",
            trailing: _Toggle(AppSettings.streamingMode),
          ),
          _Row(
            title: 'Autoplay the best source',
            subtitle: 'With streaming mode off: the Next episode button plays the best match from your addons. '
                'Nothing starts by itself, and opening a title still shows its sources first. '
                'What counts as best is yours to set: Autoplay order',
            trailing: _Toggle(AppSettings.autoplayBest),
          ),
          _Row(
            title: 'Auto-swap stalled sources',
            subtitle: 'Move on to the next source automatically when a stream fails to start or stalls while loading',
            trailing: _Toggle(AppSettings.autoSourceSwap),
          ),
          _Row(
            title: 'Hide CAM / TS copies',
            subtitle: 'Hide camera and telesync releases from addon source lists and autoplay',
            trailing: _Toggle(AppSettings.hideCamStreams),
          ),
          _Row(
            title: 'P2P streaming',
            subtitle: 'Play torrent sources. You connect directly to other people, who can see your IP address',
            trailing: _Toggle(AppSettings.p2pStreaming),
          ),
          ValueListenableBuilder<int>(
            valueListenable: AppSettings.videoBrightness,
            builder: (context, b, _) => _Row(
              title: 'Brightness',
              subtitle: b == 100
                  ? 'The picture as it comes. Brighter helps dark films, dimmer helps at night. On this device'
                  : 'The picture at $b%. Also in the player: [ dimmer, ] brighter, \\ as it comes',
              below: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: _Segmented<int>(setting: AppSettings.videoBrightness, options: const [70, 85, 100, 115, 130, 160, 200], label: (v) => '$v%'),
              ),
            ),
          ),
          const _RecentPlaybacksRow(),
        ],
      )),
      _Part('Quality and sound', 'The quality a video starts in, and its language', Icons.high_quality_outlined, (context) => _Section(
        title: 'Quality and sound',
        children: [
          ValueListenableBuilder<String>(
            valueListenable: AppSettings.preferredQuality,
            builder: (context, q, _) => _Row(
              title: 'Preferred quality',
              subtitle: switch (q) {
                'auto' => 'Each source starts where it plays best (most on 1080p). The player\'s Quality menu changes it',
                'best' => askAllSourcesAtOnce
                    ? 'The highest there is, 4K when a source has it. Links are gathered for a few seconds and the best of them plays'
                    : 'The highest a source has, 4K when there is one',
                _ => askAllSourcesAtOnce
                    ? '${_quality(q)} when a source has it, or the nearest below. Links are gathered for a few seconds and the nearest plays'
                    : '${_quality(q)} when a source has it, or the nearest below',
              },
              trailing: _Dropdown<String>(setting: AppSettings.preferredQuality, options: _qualities, label: _quality),
            ),
          ),
          _Row(
            title: 'Audio language',
            subtitle: "The sound a video starts in when it has several. If it doesn't have that language, its own default plays",
            trailing: _Dropdown<String>(
              setting: AppSettings.audioLanguage,
              options: const ['', ...subtitleLanguages],
              label: (l) => l.isEmpty ? "The video's own" : l,
            ),
          ),
          ValueListenableBuilder<String>(
            valueListenable: AppSettings.audioLanguage,
            builder: (context, l, _) => l.isEmpty
                ? const SizedBox.shrink()
                : _Row(
                    title: 'Servers in $l first',
                    subtitle: "When a title isn't in $l already, the servers that say they're in it (a dubbed server, a $l link) are tried before the rest",
                    trailing: _Toggle(AppSettings.audioServers),
                  ),
          ),
        ],
      )),
      _Part('Subtitles', 'The language they start in, how they look, and their timing', Icons.closed_caption_outlined, (context) => const _SubtitlesTab()),
      _Part('Episodes', 'Next episode, its countdown, skip buttons and seeking', Icons.video_library_outlined, (context) => _Section(
        title: 'Episodes',
        children: [
          _Row(title: 'Auto next episode', subtitle: 'Play the next episode when one ends', trailing: _Toggle(AppSettings.autoNext)),
          ValueListenableBuilder<int>(
            valueListenable: AppSettings.autoNextSeconds,
            builder: (context, s, _) => _Row(
              title: 'Next episode countdown',
              subtitle: 'The next episode starts ${s}s after the card comes up',
              below: _Segmented<int>(setting: AppSettings.autoNextSeconds, options: const [5, 10, 15, 30, 60], label: (v) => '${v}s'),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: AppSettings.seekSeconds,
            builder: (context, s, _) => _Row(
              title: 'Seek amount',
              subtitle: '${s}s per skip (← → in the player)',
              below: _Segmented<int>(setting: AppSettings.seekSeconds, options: const [5, 10, 15, 30], label: (v) => '${v}s'),
            ),
          ),
          const _SkipButtons(),
        ],
      )),
      _Part('Autoplay order', 'What counts as the best source for the Next episode button', Icons.format_list_numbered_rounded, (context) => const _AutoplayOrder()),
      _Part('Controllers', 'Xbox, PlayStation and other game controllers', Icons.sports_esports_outlined, (context) => const _ControllersSection()),
      if (Torrents.supported) _Part('Torrents', 'The torrent engine and its limits', Icons.swap_vert_rounded, (context) => const _TorrentSection()),
      _Part('Network', 'Encrypted DNS', Icons.lan_outlined, (context) => const _NetworkSection()),
      if (NavLayout.downloadsHere && DownloadFolder.changeable)
        _Part('Downloads', 'The folder or drive new downloads go in', Icons.download_outlined, (context) => const _DownloadsSection()),
    ],
  );
}

class _DownloadsSection extends StatefulWidget {
  const _DownloadsSection();

  @override
  State<_DownloadsSection> createState() => _DownloadsSectionState();
}

class _DownloadsSectionState extends State<_DownloadsSection> {
  Future<List<DownloadDrive>>? _drives = DownloadFolder.drives ? DownloadFolder.androidDrives() : null;
  String? _inUse;
  bool _reachable = true;

  @override
  void initState() {
    super.initState();
    AppSettings.downloadFolder.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    AppSettings.downloadFolder.removeListener(_changed);
    super.dispose();
  }

  Future<void> _changed() async {
    final want = AppSettings.downloadFolder.value;
    final ok = await Downloads.reachable(want);
    final root = await Downloads.instance.root();
    if (mounted) {
      setState(() {
        _reachable = ok;
        _inUse = root.path;
      });
    }
  }

  void _said(String text, IconData icon) => showToast(context, Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: icon);

  Future<void> _pick() async {
    final picked = await DownloadFolder.pick(start: _inUse);
    if (picked == null || !mounted) return;
    if (!await Downloads.reachable(picked)) {
      if (mounted) _said("Vesper Movies can't save to that folder. Pick another one", Icons.block_rounded);
      return;
    }
    DownloadFolder.use(picked);
    if (mounted) _said('New downloads go to $picked', Icons.check_circle_rounded);
  }

  @override
  Widget build(BuildContext context) {
    final chosen = AppSettings.downloadFolder.value;
    final note = Text(
      'What was downloaded before stays where it went.${DownloadFolder.drives ? ' A drive keeps Vesper Movies\'s downloads in its own Vesper Movies folder, which Android removes if Vesper Movies is uninstalled' : ''}',
      style: TextStyle(fontSize: 12.5, color: VesperColors.textFaint, height: 1.4),
    );
    return _Section(
      title: 'Downloads',
      children: [
        if (DownloadFolder.picks)
          _Row(
            title: 'Folder',
            subtitle: [
              _inUse ?? '…',
              if (chosen.isEmpty) '(the usual one)',
              if (!_reachable) "· the folder you picked can't be reached now, so the usual one is used",
            ].join(' '),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (chosen.isNotEmpty) ...[
                  _SmallButton(label: 'Usual folder', icon: Icons.undo_rounded, onTap: () => DownloadFolder.use('')),
                  const SizedBox(width: 8),
                ],
                _SmallButton(label: 'Change', icon: Icons.folder_open_rounded, primary: true, onTap: _pick),
              ],
            ),
            below: note,
          ),
        if (DownloadFolder.drives)
          FutureBuilder<List<DownloadDrive>>(
            future: _drives,
            builder: (context, snap) {
              final drives = snap.data ?? const <DownloadDrive>[];
              final known = drives.any((d) => d.path == chosen);
              return _Row(
                title: 'Drive',
                subtitle: !_reachable || (chosen.isNotEmpty && snap.hasData && !known)
                    ? "The drive you picked isn't plugged in, so downloads go on this device until it's back"
                    : drives.length > 1
                    ? 'Where new downloads go'
                    : 'Plug in a USB drive or put in a memory card to save downloads on it',
                trailing: _SmallButton(
                  label: 'Look again',
                  icon: Icons.refresh_rounded,
                  onTap: () => setState(() => _drives = DownloadFolder.androidDrives()),
                ),
                below: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (drives.length > 1)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: _Choice<String>(
                          value: chosen,
                          options: [for (final d in drives) d.path],
                          label: (p) => drives.firstWhere((d) => d.path == p).label,
                          onChanged: DownloadFolder.use,
                        ),
                      ),
                    if (drives.length > 1) const SizedBox(height: 12),
                    note,
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}

class _NetworkSection extends StatelessWidget {
  const _NetworkSection();

  Future<void> _pick(BuildContext context, String choice) async {
    if (choice != EncryptedDns.custom || EncryptedDns.parseAddress(AppSettings.dnsUrl.value) != null) {
      AppSettings.dns.set(choice);
      return;
    }
    await _ask(context);
  }

  Future<void> _ask(BuildContext context) async {
    final saved = await showDialog<bool>(context: context, builder: (_) => const _DnsAddressDialog());
    if (saved != true || !context.mounted) return;
    showToast(context, const Text('Names are looked up with your server now', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.check_circle_rounded);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.dns, AppSettings.dnsUrl]),
    builder: (context, _) {
      final choice = EncryptedDns.choice;
      return _Section(
        title: 'Network',
        children: [
          _Row(
            title: 'Encrypted DNS',
            subtitle: "Look up the sites Vesper Movies uses over HTTPS with the service you pick, instead of your network's DNS. "
                "It gets past DNS blocks and keeps the lookups private. Off: your network's DNS",
            below: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: _Choice<String>(
                    value: choice,
                    options: EncryptedDns.choices,
                    label: (c) => c == EncryptedDns.custom ? 'Custom…' : EncryptedDns.label(c),
                    onChanged: (c) => _pick(context, c),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  EncryptedDns.coverage(media3: PlayerEngine.isMedia3, tvPlayer: LinuxTv.isTv),
                  style: TextStyle(fontSize: 12.5, color: VesperColors.textFaint, height: 1.4),
                ),
              ],
            ),
          ),
          if (choice == EncryptedDns.custom)
            _Row(
              title: 'Your server',
              subtitle: EncryptedDns.server?.toString() ?? "No address saved, so your network's DNS is used",
              trailing: _SmallButton(label: 'Change', icon: Icons.edit_outlined, onTap: () => _ask(context)),
            ),
        ],
      );
    },
  );
}

class _DnsAddressDialog extends StatefulWidget {
  const _DnsAddressDialog();

  @override
  State<_DnsAddressDialog> createState() => _DnsAddressDialogState();
}

class _DnsAddressDialogState extends State<_DnsAddressDialog> {
  final _address = TextEditingController(text: AppSettings.dnsUrl.value);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final text = _address.text.trim();
    if (_busy || text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final problem = await EncryptedDns.chooseCustom(text);
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context, true);
    setState(() {
      _busy = false;
      _error = problem;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: VesperColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: const Text('DNS over HTTPS address', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Your DNS service's DNS-over-HTTPS address. An IP address alone becomes https://<that address>/dns-query.",
            style: TextStyle(color: VesperColors.textDim, height: 1.35),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _address,
            autofocus: true,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _check(),
            cursorColor: VesperColors.accent,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: 'https://dns.example.com/dns-query',
              hintStyle: TextStyle(color: VesperColors.textFaint, fontSize: 14),
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
      TextButton(
        onPressed: _busy || _address.text.trim().isEmpty ? null : _check,
        child: Text(_busy ? 'Checking…' : 'Check and save', style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    ],
  );
}

class _TorrentSection extends StatelessWidget {
  const _TorrentSection();

  static String _size(int mb) => mb >= 1024 ? '${mb ~/ 1024} GB' : '$mb MB';

  Future<void> _editTrackers(BuildContext context) async {
    final c = TextEditingController(text: Torrents.yourTrackers.join('\n'));
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: const Text('Your trackers', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: c,
            autofocus: true,
            minLines: 4,
            maxLines: 8,
            keyboardType: TextInputType.multiline,
            style: const TextStyle(fontSize: 13.5, height: 1.4),
            decoration: const InputDecoration(hintText: 'One per line, like udp://tracker.example.org:1337/announce'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    );
    c.dispose();
    if (text == null) return;
    final list = Torrents.trackersIn(text);
    AppSettings.torrentTrackers.set(list.join('\n'));
    final words = text.split(RegExp(r'[\s,]+')).where((w) => w.isNotEmpty).toSet();
    final bad = words.length - list.length;
    if (!context.mounted) return;
    final saved = list.isEmpty ? 'No trackers of your own' : '${list.length} ${list.length == 1 ? 'tracker' : 'trackers'} saved';
    showToast(
      context,
      Text(bad > 0 ? '$saved. Left out $bad that ${bad == 1 ? "isn't a tracker" : "aren't trackers"}' : saved, style: const TextStyle(fontSize: 13)),
      icon: bad > 0 ? Icons.info_outline_rounded : Icons.check_circle_rounded,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.torrentMemory, AppSettings.torrentPreload, AppSettings.torrentConnections, AppSettings.torrentTrackers]),
    builder: (context, _) {
      final yours = Torrents.yourTrackers.length;
      return _Section(
        title: 'Torrents',
        subtitle: 'For torrent sources, with P2P streaming on. Changes apply from the next torrent you play',
        children: [
          _Row(
            title: 'Memory',
            subtitle: 'How much of the video is kept ready. More plays smoother; too much can close Vesper Movies on a device with little memory',
            below: _Choice<int>(value: Torrents.memory, options: Torrents.memoryChoices, label: _size, onChanged: AppSettings.torrentMemory.set),
          ),
          _Row(
            title: 'Load before playing',
            subtitle: 'More takes longer to start, with fewer stops early on',
            below: _Choice<int>(value: Torrents.preload, options: Torrents.preloadChoices, label: _size, onChanged: AppSettings.torrentPreload.set),
          ),
          _Row(
            title: 'Connections',
            subtitle: 'Peers per torrent at once. Fewer can help a slow router',
            below: _Choice<int>(value: Torrents.connections, options: Torrents.connectionChoices, label: (v) => '$v', onChanged: AppSettings.torrentConnections.set),
          ),
          _Row(title: 'Upload while watching', subtitle: 'Peers send more to those who share. Off: download only', trailing: _Toggle(AppSettings.torrentUpload)),
          _Row(title: 'Public trackers', subtitle: 'Add well-known public trackers to every torrent, to find more peers', trailing: _Toggle(AppSettings.publicTrackers)),
          _Row(
            title: 'Your trackers',
            subtitle: yours == 0 ? 'Trackers of your own, added to every torrent' : '$yours added to every torrent',
            trailing: _SmallButton(label: yours == 0 ? 'Add' : 'Edit', icon: yours == 0 ? Icons.add_rounded : Icons.edit_outlined, onTap: () => _editTrackers(context)),
          ),
        ],
      );
    },
  );
}

class _EngineRow extends StatelessWidget {
  const _EngineRow();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: PlayerEngine.changes,
    builder: (context, _) => Column(
      children: [
        _Row(
          title: 'Player engine',
          subtitle: PlayerEngine.isMedia3
              ? "Media3 is Android's own player. "
                    'Upscaling, ambient lighting, the 5.1 limit and some subtitle styling need mpv. Applies from the next video'
              : 'mpv has upscaling, ambient lighting, the 5.1 limit and every subtitle style. Applies from the next video',
          below: _Choice<String>(
            value: PlayerEngine.current,
            options: const [PlayerEngine.media3, PlayerEngine.mpv],
            label: (v) => v == PlayerEngine.media3 ? 'Media3' : 'mpv',
            onChanged: PlayerEngine.choose,
          ),
        ),
        if (PlayerEngine.isMedia3)
          _Row(
            title: "Switch to mpv when Media3 can't play",
            subtitle: 'mpv carries on from the same spot. Off: the video is said not to play, and you pick another source',
            trailing: _Toggle(AppSettings.mpvHandOver),
          ),
        if (PlayerEngine.isMedia3)
          ValueListenableBuilder<String>(
            valueListenable: AppSettings.videoDecoding,
            builder: (context, _, _) => _Row(
              title: 'Video decoding',
              subtitle: '${PlayerEngine.decodingNote(PlayerEngine.videoDecoding)}. Applies from the next video',
              below: _Choice<String>(
                value: PlayerEngine.videoDecoding,
                options: PlayerEngine.decodings,
                label: PlayerEngine.decodingLabel,
                onChanged: PlayerEngine.chooseVideoDecoding,
              ),
            ),
          ),
        _Row(
          title: 'Prefer H.264 over software AV1',
          subtitle: 'Automatically skips CPU-heavy 1080p/4K/48fps AV1 streams when this device has no hardware AV1 decoder',
          trailing: _Toggle(AppSettings.avoidSoftwareAv1),
        ),
      ],
    ),
  );
}

class _RecentPlaybacksRow extends StatefulWidget {
  const _RecentPlaybacksRow();

  @override
  State<_RecentPlaybacksRow> createState() => _RecentPlaybacksRowState();
}

class _RecentPlaybacksRowState extends State<_RecentPlaybacksRow> {
  @override
  void initState() {
    super.initState();
    PlaybackReport.load();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: PlaybackReport.recent,
    builder: (context, reports, _) => _Row(
      title: 'Recent playbacks',
      subtitle: reports.isEmpty
          ? 'Nothing played yet. The last ${PlaybackReport.keepCount} videos you open are kept here, each with a report card to photograph when one will not play'
          : 'The last ${PlaybackReport.keepCount} videos you opened. Pick one for its report card, and take a photo of it when you report a problem',
      below: reports.isEmpty ? null : RecentPlaybackList(reports: reports, onOpen: (r) => showReportCard(context, r)),
    ),
  );
}

class _SkipButtons extends StatelessWidget {
  const _SkipButtons();

  static const _names = {
    SegmentKind.intro: 'Intro',
    SegmentKind.recap: 'Recap',
    SegmentKind.preview: 'Preview',
    SegmentKind.credits: 'Credits',
  };

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.skipButtonsOff,
    builder: (context, value, _) {
      final off = value.split(',').where((s) => s.isNotEmpty).toSet();
      void flip(SegmentKind k) {
        final next = {...off};
        if (!next.remove(k.name)) next.add(k.name);
        AppSettings.skipButtonsOff.set([for (final x in SegmentKind.values) if (next.contains(x.name)) x.name].join(','));
      }

      return _Row(
        title: 'Skip buttons',
        subtitle: 'Which ones the player offers. A part you turn off just plays',
        below: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: VesperColors.ink.withValues(alpha: .05), borderRadius: BorderRadius.circular(14)),
          child: Wrap(spacing: 2, runSpacing: 2, children: [
            for (final k in SegmentKind.values)
              Pressable(
                tooltip: '${off.contains(k.name) ? 'Offer' : 'Stop offering'} ${k.action}',
                onTap: () => flip(k),
                builder: (context, hovered, _) {
                  final on = !off.contains(k.name);
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      color: on ? VesperColors.ink.withValues(alpha: .16) : VesperColors.ink.withValues(alpha: hovered ? .06 : 0),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(on ? Icons.check_rounded : Icons.close_rounded, size: 15, color: on ? VesperColors.accent : VesperColors.textFaint),
                      const SizedBox(width: 6),
                      Text(_names[k]!, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: on ? VesperColors.text : VesperColors.textDim)),
                    ]),
                  );
                },
              ),
          ]),
        ),
      );
    },
  );
}

class _AutoplayOrder extends StatelessWidget {
  const _AutoplayOrder();

  static const _example = [
    AutoplayStep(quality: '4K'),
    AutoplayStep(quality: '1080p', audio: 'Atmos', channels: '7.1'),
    AutoplayStep(quality: '1080p', audio: 'Dolby Digital', channels: '7.1'),
    AutoplayStep(quality: '1080p', channels: '5.1'),
    AutoplayStep(quality: '1080p'),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.autoplayOrder, AppSettings.autoplayRest]),
    builder: (context, _) {
      final steps = AutoplayOrder.steps;
      void move(int from, int to) {
        final next = [...steps];
        next.insert(to, next.removeAt(from));
        AutoplayOrder.save(next);
      }

      return _Section(
        title: 'Autoplay order',
        subtitle: 'What "Autoplay the best source" goes for, from the top down: the first step your addons have a source for plays, '
            "and if that one doesn't play, the next one down does. Leave a box on Any to take whatever it is. "
            'Dolby Digital also takes Dolby Digital+, and DTS takes DTS-HD.',
        children: [
          if (steps.isNotEmpty)
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: steps.length,
              // ignore: deprecated_member_use
              onReorder: reorderTo(move),
              proxyDecorator: (child, _, _) => Material(
                color: Colors.transparent,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF1D1D20),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: child,
                ),
              ),
              itemBuilder: (context, i) => _StepRow(
                key: ValueKey('$i ${steps[i].label}'),
                step: steps[i],
                index: i,
                count: steps.length,
                onChange: (s) => AutoplayOrder.save([...steps]..[i] = s),
                onMove: (d) => move(i, i + d),
                onRemove: () => AutoplayOrder.save([...steps]..removeAt(i)),
              ),
            ),
          _Row(
            title: steps.isEmpty ? 'No steps yet' : 'Another step',
            subtitle: steps.isEmpty ? 'Autoplay decides by itself: 4K first, then the best sound' : 'It goes at the bottom: set it, then move it to where it belongs',
            trailing: _SmallButton(label: 'Add a step', icon: Icons.add_rounded, primary: steps.isEmpty, onTap: () => AutoplayOrder.save([...steps, const AutoplayStep()])),
          ),
          if (steps.isEmpty)
            _Row(
              title: 'Start from an example',
              subtitle: '4K, then 1080p with Atmos 7.1, then with Dolby Digital 7.1, then with 5.1, then any 1080p',
              trailing: _SmallButton(label: 'Use it', icon: Icons.auto_awesome_rounded, onTap: () => AutoplayOrder.save(_example)),
            )
          else ...[
            _Row(
              title: 'When no step has a source',
              subtitle: 'On: play the best of what there is. Off: open the sources list to pick from',
              trailing: _Toggle(AppSettings.autoplayRest),
            ),
            _Row(
              title: 'Clear the order',
              subtitle: 'Back to deciding by itself',
              trailing: _SmallButton(label: 'Clear', icon: Icons.restart_alt_rounded, onTap: () => AutoplayOrder.save(const [])),
            ),
          ],
        ],
      );
    },
  );
}

class _StepRow extends StatelessWidget {
  const _StepRow({super.key, required this.step, required this.index, required this.count, required this.onChange, required this.onMove, required this.onRemove});
  final AutoplayStep step;
  final int index;
  final int count;
  final ValueChanged<AutoplayStep> onChange;
  final ValueChanged<int> onMove;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final s = step;
    final phone = Layout.isPhone(context);
    final handle = ReorderableDragStartListener(
      index: index,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Padding(
          padding: EdgeInsets.only(right: 10),
          child: Icon(Icons.drag_indicator_rounded, size: 20, color: VesperColors.textFaint),
        ),
      ),
    );
    final badge = Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), color: VesperColors.accent.withValues(alpha: .16)),
      child: Text('${index + 1}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: VesperColors.accent)),
    );
    final picks = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _StepPick(
          any: 'Any quality',
          value: s.quality,
          options: AutoplayStep.qualities,
          onPick: (v) => onChange(AutoplayStep(quality: v, audio: s.audio, channels: s.channels)),
        ),
        _StepPick(
          any: 'Any sound',
          value: s.audio,
          options: AutoplayStep.audios,
          label: (a) => a == 'Atmos' ? 'Dolby Atmos' : a,
          onPick: (v) => onChange(AutoplayStep(quality: s.quality, audio: v, channels: s.channels)),
        ),
        _StepPick(
          any: 'Any channels',
          value: s.channels,
          options: AutoplayStep.layouts,
          label: (c) => c == '2.0' ? 'Stereo' : c,
          onPick: (v) => onChange(AutoplayStep(quality: s.quality, audio: s.audio, channels: v)),
        ),
      ],
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _IconAction(icon: Icons.arrow_upward_rounded, tooltip: 'Try it sooner', onTap: index == 0 ? null : () => onMove(-1)),
        _IconAction(icon: Icons.arrow_downward_rounded, tooltip: 'Try it later', onTap: index == count - 1 ? null : () => onMove(1)),
        const SizedBox(width: 4),
        _IconAction(icon: Icons.close_rounded, tooltip: 'Remove this step', danger: true, onTap: onRemove),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (index > 0) Divider(height: 1, thickness: 1, color: VesperColors.stroke),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: phone
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [handle, badge, const SizedBox(width: 14), Expanded(child: picks)]),
                    const SizedBox(height: 8),
                    Align(alignment: Alignment.centerRight, child: controls),
                  ],
                )
              : Row(children: [handle, badge, const SizedBox(width: 16), Expanded(child: picks), const SizedBox(width: 16), controls]),
        ),
      ],
    );
  }
}

class _StepPick extends StatelessWidget {
  const _StepPick({required this.any, required this.value, required this.options, required this.onPick, this.label});
  final String any;
  final String? value;
  final List<String> options;
  final ValueChanged<String?> onPick;
  final String Function(String)? label;

  String _name(String o) => label?.call(o) ?? o;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: '',
    color: VesperColors.surfaceHi,
    initialValue: value ?? '',
    onSelected: (v) => onPick(v.isEmpty ? null : v),
    itemBuilder: (_) => [
      PopupMenuItem(value: '', height: 38, child: Text(any)),
      for (final o in options) PopupMenuItem(value: o, height: 38, child: Text(_name(o))),
    ],
    child: Container(
      padding: const EdgeInsets.fromLTRB(14, 9, 8, 9),
      decoration: BoxDecoration(
        color: value == null ? VesperColors.ink.withValues(alpha: .06) : VesperColors.accent.withValues(alpha: .16),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value == null ? any : _name(value!),
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: value == null ? VesperColors.textDim : VesperColors.text),
          ),
          const SizedBox(width: 4),
          Icon(Icons.expand_more_rounded, size: 18, color: VesperColors.textDim),
        ],
      ),
    ),
  );
}

const _captionColors = captionColors;

class _SubtitlesTab extends StatelessWidget {
  const _SubtitlesTab();

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: PlayerEngine.changes, builder: (context, _) => _body(context, PlayerEngine.isMedia3));

  Widget _body(BuildContext context, bool m3) => Column(
    children: [
      _Section(
        title: 'Language',
        children: [
          _Row(
            title: 'Default language',
            subtitle: "If a video doesn't have it, no subtitles are loaded. Off: every video starts without subtitles",
            trailing: ListenableBuilder(
              listenable: Listenable.merge([AppSettings.subtitleLanguage, AppSettings.autoSubtitles]),
              builder: (context, _) {
                final lang = AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : 'Off';
                return PopupMenuButton<String>(
                tooltip: '',
                color: VesperColors.surfaceHi,
                initialValue: lang,
                onSelected: (l) {
                  AppSettings.autoSubtitles.set(l != 'Off');
                  if (l != 'Off') AppSettings.subtitleLanguage.set(l);
                },
                itemBuilder: (_) => [for (final l in ['Off', ...subtitleLanguages]) PopupMenuItem(value: l, height: 38, child: Text(l == 'Off' ? 'None (Off)' : l))],
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
                  decoration: BoxDecoration(color: VesperColors.ink.withValues(alpha: .07), borderRadius: BorderRadius.circular(14)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(lang, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                      const SizedBox(width: 6),
                      Icon(Icons.expand_more_rounded, size: 18, color: VesperColors.textDim),
                    ],
                  ),
                ),
              );
              },
            ),
          ),
        ],
      ),
      _Section(
        title: 'Timing',
        children: [
          _Row(
            title: 'Sync automatically',
            subtitle: "Lines downloaded subtitles up with the video's own, or with the voices in it",
            trailing: _Toggle(AppSettings.autoSyncSubtitles),
          ),
          if (whisperOffered) const _SyncByWordsRow(),
        ],
      ),
      _Section(
        title: 'Caption style',
        subtitle: m3 || LinuxTv.isTv
            ? 'Drawn by the player, so the preview is close but not exact.'
            : "Drawn by the player's subtitle engine (libass), so the preview is close but not exact.",
        children: [
          const Padding(padding: EdgeInsets.only(top: 18, bottom: 4), child: _SubtitlePreview()),
          if (!m3)
            _Row(
              title: 'Font',
              subtitle: 'Go Noto covers every language. Other fonts fall back to it for letters they lack.',
              trailing: const _FontButton(),
            ),
          _Row(title: 'Bold', trailing: _Toggle(AppSettings.subtitleBold)),
          _Row(title: 'Italic', trailing: _Toggle(AppSettings.subtitleItalic)),
          ValueListenableBuilder(
            valueListenable: AppSettings.subtitleSize,
            builder: (context, size, _) => _Row(
              title: 'Text size',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _RoundIcon(icon: Icons.remove_rounded, onTap: size > captionSizeMin ? () => AppSettings.subtitleSize.set(size - captionSizeStep) : null),
                  SizedBox(
                    width: 62,
                    child: Text(
                      '${size}px',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  _RoundIcon(icon: Icons.add_rounded, onTap: size < captionSizeMax ? () => AppSettings.subtitleSize.set(size + captionSizeStep) : null),
                ],
              ),
            ),
          ),
          _Row(title: 'Text colour', trailing: _Swatches(setting: AppSettings.subtitleColor, colors: _captionColors)),
          if (!m3)
            _Row(
              title: 'Letter spacing',
              trailing: _Stepper(setting: AppSettings.subtitleSpacing, min: -20, max: 50, step: 5, label: (v) => v == 0 ? 'Normal' : _tenths(v)),
            ),
        ],
      ),
      _Section(
        title: 'Background box',
        children: [
          _Row(
            title: 'Box',
            subtitle: m3 ? 'A box behind the text. With no box, the outline below is used.' : 'A box behind the text. With no box, the outline and shadow below are used.',
            below: _Segmented<int>(setting: AppSettings.subtitleBackground, options: captionBoxLevels, label: (v) => v == 0 ? 'None' : '$v%'),
          ),
          _Row(title: 'Box colour', trailing: _Swatches(setting: AppSettings.subtitleBackColor, colors: captionBoxColors)),
        ],
      ),
      ValueListenableBuilder(
        valueListenable: AppSettings.subtitleBackground,
        builder: (context, back, _) => _Section(
          title: m3 ? 'Outline' : 'Outline & shadow',
          subtitle: back > 0 ? (m3 ? 'Turn the background box off to use it.' : 'Turn the background box off to use these.') : null,
          children: [
            _Row(
              title: 'Outline',
              subtitle: m3 ? 'On or off: Media3 draws it at one thickness' : null,
              trailing: _Stepper(setting: AppSettings.subtitleOutline, min: 0, max: 80, step: 5, label: (v) => v == 0 ? 'None' : (m3 ? 'On' : _tenths(v))),
            ),
            _Row(title: 'Outline colour', trailing: _Swatches(setting: AppSettings.subtitleOutlineColor, colors: captionOutlineColors)),
            if (!m3) ...[
              _Row(
                title: 'Shadow',
                trailing: _Stepper(setting: AppSettings.subtitleShadow, min: 0, max: 60, step: 5, label: (v) => v == 0 ? 'None' : _tenths(v)),
              ),
              _Row(
                title: 'Shadow strength',
                below: _Segmented<int>(
                  setting: AppSettings.subtitleShadowColor,
                  options: const [0x60000000, 0xA0000000, 0xFF000000],
                  label: (v) => switch (v) { 0x60000000 => 'Soft', 0xA0000000 => 'Medium', _ => 'Strong' },
                ),
              ),
              _Row(
                title: 'Soft edges',
                subtitle: 'Blurs the outline a little',
                trailing: _Stepper(setting: AppSettings.subtitleBlur, min: 0, max: 30, step: 5, label: (v) => v == 0 ? 'Off' : _tenths(v)),
              ),
            ],
          ],
        ),
      ),
      _Section(
        title: 'Position',
        children: [
          _Row(
            title: 'Place at',
            trailing: _Segmented<bool>(setting: AppSettings.subtitleTop, options: const [false, true], label: (v) => v ? 'Top' : 'Bottom'),
          ),
          _Row(
            title: 'Distance from the edge',
            subtitle: "Of the screen's height. Bottom subtitles still move up while the controls show.",
            trailing: _Stepper(setting: AppSettings.subtitleLift, min: 0, max: 45, step: 1, label: (v) => v == 0 ? 'Edge' : '$v%'),
          ),
          _Row(
            title: 'Keep on the picture',
            subtitle: "Never put subtitles in a film's black bars",
            trailing: _Toggle(AppSettings.subtitleOnPicture),
          ),
        ],
      ),
      if (!m3 && !LinuxTv.isTv) ValueListenableBuilder(
        valueListenable: AppSettings.subtitleAss,
        builder: (context, mode, _) => _Section(
          title: 'Styled subtitles',
          subtitle: 'Anime fansubs (ASS/SSA) often bring their own fonts, colours, signs and karaoke.',
          children: [
            _Row(
              title: 'Show them',
              subtitle: switch (mode) {
                'force' => 'Your font and colours on everything. Signs and karaoke can look wrong.',
                'strip' => 'Plain text in your style: no signs, karaoke or positions.',
                _ => 'As their makers styled them, only scaled to the screen.',
              },
              below: _Segmented<String>(
                setting: AppSettings.subtitleAss,
                options: const ['scale', 'force', 'strip'],
                label: (v) => switch (v) { 'force' => 'Use my style', 'strip' => 'Plain', _ => 'Keep as made' },
              ),
            ),
          ],
        ),
      ),
      _Section(
        title: 'Reset',
        children: [
          _Row(
            title: 'Caption style',
            subtitle: 'Back to how Vesper Movies draws subtitles out of the box',
            trailing: _SmallButton(label: 'Reset', icon: Icons.restart_alt_rounded, onTap: SubtitleStyle.resetCaption),
          ),
        ],
      ),
    ],
  );
}

String _tenths(int v) => (v / 10).toStringAsFixed(v % 10 == 0 ? 0 : 1);



class _Swatches extends StatelessWidget {
  const _Swatches({required this.setting, required this.colors});
  final Setting<int> setting;
  final List<int> colors;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: setting,
    builder: (context, value, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final c in colors)
          Pressable(
            onTap: () => setting.set(c),
            builder: (context, hovered, _) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              margin: const EdgeInsets.only(left: 8),
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: Color(c),
                shape: BoxShape.circle,
                border: Border.all(
                  color: c == value ? VesperColors.accent : VesperColors.ink.withValues(alpha: hovered ? .5 : .14),
                  width: c == value ? 3 : 1.5,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.setting, required this.min, required this.max, required this.step, required this.label});
  final Setting<int> setting;
  final int min, max, step;
  final String Function(int) label;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: setting,
    builder: (context, v, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _RoundIcon(icon: Icons.remove_rounded, onTap: v > min ? () => setting.set((v - step).clamp(min, max)) : null),
        SizedBox(
          width: 70,
          child: Text(label(v), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        _RoundIcon(icon: Icons.add_rounded, onTap: v < max ? () => setting.set((v + step).clamp(min, max)) : null),
      ],
    ),
  );
}

class _SubtitlePreview extends StatelessWidget {
  const _SubtitlePreview();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([...SubtitleStyle.settings, PlayerEngine.changes]),
    builder: (context, _) {
      const h = 190.0;
      final m3 = PlayerEngine.isMedia3;
      final size = AppSettings.subtitleSize.value * .8;
      final back = AppSettings.subtitleBackground.value;
      final box = back > 0;
      final top = AppSettings.subtitleTop.value;
      final edge = 14 + AppSettings.subtitleLift.value / 100 * h;
      final outline = box ? 0.0 : (m3 ? (AppSettings.subtitleOutline.value > 0 ? 1.6 : 0.0) : AppSettings.subtitleOutline.value / 10 * 1.2);
      final shadow = box || m3 ? 0.0 : AppSettings.subtitleShadow.value / 10 * 1.2;
      final blur = m3 ? 0.0 : AppSettings.subtitleBlur.value / 10 * 1.5;
      final base = TextStyle(
        fontFamily: m3 ? null : SubtitleStyle.choiceFor(AppSettings.subtitleFont.value).preview,
        fontSize: size,
        height: 1.25,
        fontWeight: AppSettings.subtitleBold.value ? FontWeight.w700 : FontWeight.w400,
        fontStyle: AppSettings.subtitleItalic.value ? FontStyle.italic : FontStyle.normal,
        letterSpacing: m3 ? 0 : AppSettings.subtitleSpacing.value / 10 * 1.2,
      );
      const sample = 'This is how subtitles will look';
      Widget text = Stack(
        children: [
          if (outline > 0)
            Text(
              sample,
              textAlign: TextAlign.center,
              style: base.copyWith(
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = outline * 2
                  ..strokeJoin = StrokeJoin.round
                  ..color = Color(AppSettings.subtitleOutlineColor.value)
                  ..maskFilter = blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur) : null,
              ),
            ),
          Text(
            sample,
            textAlign: TextAlign.center,
            style: base.copyWith(
              color: Color(AppSettings.subtitleColor.value),
              shadows: shadow > 0 ? [Shadow(offset: Offset(shadow, shadow), blurRadius: blur, color: Color(AppSettings.subtitleShadowColor.value))] : null,
            ),
          ),
        ],
      );
      if (box) {
        text = Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: Color(AppSettings.subtitleBackColor.value).withValues(alpha: back / 100),
            borderRadius: BorderRadius.circular(10),
          ),
          child: text,
        );
      }
      return Container(
        height: h,
        alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
        padding: EdgeInsets.only(top: top ? edge : 0, bottom: top ? 0 : edge, left: 16, right: 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: const LinearGradient(colors: [Color(0xFF2A1F3D), Color(0xFF16263A), Color(0xFF3A1F1F)]),
        ),
        child: text,
      );
    },
  );
}

class _FontButton extends StatelessWidget {
  const _FontButton();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: AppSettings.subtitleFont,
    builder: (context, family, _) {
      final choice = SubtitleStyle.choiceFor(family);
      return Pressable(
        onTap: () => _pickFont(context),
        builder: (context, hovered, _) => Container(
          constraints: const BoxConstraints(maxWidth: 240),
          padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
          decoration: BoxDecoration(color: VesperColors.ink.withValues(alpha: hovered ? .11 : .07), borderRadius: BorderRadius.circular(14)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  choice.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: choice.preview, fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.expand_more_rounded, size: 18, color: VesperColors.textDim),
            ],
          ),
        ),
      );
    },
  );

  static Future<void> _pickFont(BuildContext context) async {
    final picked = await showDialog<String>(context: context, builder: (_) => const _FontDialog());
    if (picked == null) return;
    AppSettings.subtitleFont.set(picked == SubtitleStyle.defaultFamily ? '' : picked);
  }
}

class _FontDialog extends StatefulWidget {
  const _FontDialog();

  @override
  State<_FontDialog> createState() => _FontDialogState();
}

class _FontDialogState extends State<_FontDialog> {
  final _search = TextEditingController();
  late final Future<List<SubtitleFontChoice>> _fonts = SubtitleStyle.available();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = SubtitleStyle.family;
    return Dialog(
      backgroundColor: VesperColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Subtitle font', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              TextField(
                controller: _search,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Search fonts',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: withVoiceSearch(null, controller: _search, onHeard: (_) => setState(() {}), prompt: 'Search fonts'),
                  filled: true,
                  fillColor: VesperColors.ink.withValues(alpha: .06),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: FutureBuilder<List<SubtitleFontChoice>>(
                  future: _fonts,
                  builder: (context, snap) {
                    final q = _search.text.trim().toLowerCase();
                    final list = [for (final f in snap.data ?? const <SubtitleFontChoice>[]) if (q.isEmpty || f.name.toLowerCase().contains(q)) f];
                    if (!snap.hasData) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                    return ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (context, i) {
                        final f = list[i];
                        final on = f.family == current;
                        return Pressable(
                          onTap: () => Navigator.of(context).pop(f.family),
                          builder: (context, hovered, _) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                            decoration: BoxDecoration(
                              color: on ? VesperColors.accent.withValues(alpha: .14) : VesperColors.ink.withValues(alpha: hovered ? .06 : 0),
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    f.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontFamily: f.preview, fontSize: 15, fontWeight: on ? FontWeight.w700 : FontWeight.w500),
                                  ),
                                ),
                                if (on) Icon(Icons.check_rounded, size: 18, color: VesperColors.accent),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: VesperColors.ink.withValues(alpha: onTap == null ? .03 : (hovered ? .16 : .08)),
      ),
      child: Icon(icon, size: 18, color: onTap == null ? VesperColors.textFaint : VesperColors.text),
    ),
  );
}

class _AboutTab extends StatelessWidget {
  const _AboutTab();

  @override
  Widget build(BuildContext context) => Column(
    children: [
      ListenableBuilder(
        listenable: Updater.instance,
        builder: (context, _) {
          final up = Updater.instance;
          final newer = up.newer;
          return _Section(
            title: 'Vesper Movies',
            children: [
              _Row(
                title: 'Version',
                trailing: Text(
                  up.current.isEmpty ? '…' : up.current,
                  style: TextStyle(fontWeight: FontWeight.w700, color: VesperColors.textDim),
                ),
              ),
              _Row(
                title: 'Updates',
                subtitle: switch (up.stage) {
                  UpdateStage.checking => 'Checking…',
                  UpdateStage.failed => up.error ?? "Couldn't check for updates.",
                  _ when newer != null => 'Version ${newer.version} is ready',
                  UpdateStage.upToDate => "You're on the newest version",
                  _ => 'Not checked yet',
                },
                trailing: _SmallButton(
                  label: newer != null ? 'Update' : 'Check now',
                  icon: newer != null ? Icons.system_update_alt_rounded : Icons.refresh_rounded,
                  primary: newer != null,
                  onTap: () async {
                    if (up.busy) return;
                    if (up.newer == null) await up.check();
                    if (up.newer != null && context.mounted) await showUpdateDialog(context);
                  },
                ),
              ),
              _Row(
                title: 'Check automatically',
                subtitle: 'Looks for a new version when Vesper Movies starts, and tells you',
                trailing: _Toggle(AppSettings.updateAuto),
              ),
              if (UsageCount.available)
                _Row(
                  title: 'Count this device',
                  subtitle: 'Lets Vesper Movies know how many devices use it: a random number, the kind of device and the version. No account, nothing you watch',
                  trailing: _Toggle(AppSettings.usageCount),
                ),
              const _Row(title: 'Movies, Music, Manga, Audiobooks and Live TV', subtitle: 'Everything you watch, read and listen to in one place.'),
            ],
          );
        },
      ),
      _Section(
        title: 'Community',
        children: [
          _Row(
            title: 'Discord',
            subtitle: 'News, help and a place to say what you want next.',
            trailing: _SmallButton(label: 'Join', icon: Icons.open_in_new_rounded, onTap: () => openDiscord(context)),
          ),
        ],
      ),
    ],
  );
}

class _DangerTab extends StatelessWidget {
  const _DangerTab();

  Future<bool> _confirm(BuildContext context, String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: VesperColors.surfaceHi,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          title: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          content: Text(body, style: TextStyle(color: VesperColors.textDim)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action, style: const TextStyle(color: _danger, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ) ??
      false;

  static void _done(BuildContext context, String message, IconData icon) {
    if (context.mounted) showToast(context, Text(message, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: icon);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _Section(
        title: 'Reset',
        children: [
          _Row(
            title: 'Reset preferences',
            subtitle: 'Appearance, home, playback, subtitle and sync settings go back to defaults. Your name, avatar and addons stay.',
            trailing: _SmallButton(
              label: 'Reset',
              danger: true,
              onTap: () async {
                if (!await _confirm(context, 'Reset preferences?', 'Every setting goes back to its default. Your name, avatar and addons stay.', 'Reset')) return;
                AppSettings.resetPreferences();
                if (context.mounted) _done(context, 'Preferences reset', Icons.restart_alt_rounded);
              },
            ),
          ),
          _Row(
            title: 'Forget Usenet setup',
            subtitle: 'Removes your Usenet providers and indexers, with their passwords and API keys, from this device, and forgets what releases did and the statistics.',
            trailing: _SmallButton(
              label: 'Forget',
              danger: true,
              onTap: () async {
                final u = UsenetSourcesStore.current.value;
                if (u.providers.isEmpty && u.indexers.isEmpty) return _done(context, 'No Usenet setup on this device', Icons.dns_outlined);
                if (!await _confirm(
                  context,
                  'Forget Usenet setup?',
                  'Your ${u.providers.length} ${u.providers.length == 1 ? 'provider' : 'providers'} and ${u.indexers.length} ${u.indexers.length == 1 ? 'indexer' : 'indexers'} are removed from this device, with what releases did and the statistics.',
                  'Forget',
                )) {
                  return;
                }
                await Usenet.reset();
                if (context.mounted) _done(context, 'Usenet setup forgotten', Icons.dns_outlined);
              },
            ),
          ),
          _Row(
            title: 'Clear manga reading history',
            subtitle: 'Empties Continue reading and forgets every saved page.',
            trailing: _SmallButton(
              label: 'Clear',
              danger: true,
              onTap: () async {
                final all = await MangaHistory.load();
                if (!context.mounted) return;
                if (all.isEmpty) return _done(context, 'No reading history to clear', Icons.menu_book_rounded);
                if (!await _confirm(context, 'Clear reading history?', 'Continue reading will be empty (${all.length} ${all.length == 1 ? 'title' : 'titles'}).', 'Clear')) return;
                for (final p in all) {
                  await MangaHistory.remove(p.manga);
                }
                if (context.mounted) _done(context, 'Reading history cleared', Icons.menu_book_rounded);
              },
            ),
          ),
          _Row(
            title: 'Clear novel reading history',
            subtitle: 'Empties Continue reading and forgets every saved chapter position.',
            trailing: _SmallButton(
              label: 'Clear',
              danger: true,
              onTap: () async {
                final all = await NovelHistory.load();
                if (!context.mounted) return;
                if (all.isEmpty) return _done(context, 'No novel history to clear', Icons.auto_stories_rounded);
                if (!await _confirm(context, 'Clear novel reading history?', 'Continue reading will be empty (${all.length} ${all.length == 1 ? 'novel' : 'novels'}).', 'Clear')) return;
                for (final p in all) {
                  await NovelHistory.remove(p.novel);
                }
                if (context.mounted) _done(context, 'Novel reading history cleared', Icons.auto_stories_rounded);
              },
            ),
          ),
        ],
      ),
    ],
  );
}


class _AddonsTab extends StatefulWidget {
  const _AddonsTab();

  @override
  State<_AddonsTab> createState() => _AddonsTabState();
}

class _AddonsTabState extends State<_AddonsTab> {
  final _link = TextEditingController();
  bool _busy = false;
  String? _message;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    Addons.start();
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _install() async {
    final text = _link.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final a = await Addons.install(text);
      _link.clear();
      _failed = false;
      final gives = [if (a.catalogs.isNotEmpty) 'catalogs', if (a.meta) 'details', if (a.streams) 'sources', if (a.subtitles) 'subtitles'];
      final what = gives.length < 2 ? gives.join() : '${gives.take(gives.length - 1).join(', ')} and ${gives.last}';
      _message = a.plugins
          ? '${a.name} is installed (${a.description}). Their sources show with your other addons.'
          : '${a.name} is installed ($what).${a.catalogs.isNotEmpty ? ' Its catalogs are on Home, Discover and search.' : ''}';
    } catch (e) {
      _failed = true;
      _message = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const _StreamingModeNote(),
      _Section(
        title: 'Add an addon',
        subtitle: 'Paste a Stremio addon link, or a plugin repository (a repo.json or a scraper list). Metadata addons add their catalogs to Home, Discover and search; '
            'stream addons and plugins fill the sources screen (with Streaming mode off); subtitle addons add their files to every video.',
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _link,
                        enabled: !_busy,
                        onSubmitted: (_) => _install(),
                        style: const TextStyle(fontSize: 14),
                        decoration: InputDecoration(
                          hintText: 'https://…/manifest.json,  stremio://…  or a repo.json',
                          hintStyle: TextStyle(color: VesperColors.textFaint),
                          isDense: true,
                          filled: true,
                          fillColor: VesperColors.ink.withValues(alpha: .05),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                          prefixIcon: Icon(Icons.link_rounded, size: 18, color: VesperColors.textDim),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: VesperColors.stroke)),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: VesperColors.stroke)),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: VesperColors.accent.withValues(alpha: .7)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    _busy
                        ? const SizedBox(width: 92, child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))))
                        : _SmallButton(label: 'Install', icon: Icons.add_rounded, primary: true, onTap: _install),
                  ],
                ),
                if (_busy)
                  ValueListenableBuilder(
                    valueListenable: PluginRepos.installing,
                    builder: (context, i, _) => i == null || i.total == 0
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text('Downloading its plugins: ${i.done} of ${i.total}', style: TextStyle(fontSize: 13, color: VesperColors.textDim)),
                          ),
                  ),
                if (_message != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(_failed ? Icons.error_outline_rounded : Icons.check_circle_rounded, size: 16, color: _failed ? _danger : const Color(0xFF3DDC97)),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_message!, style: TextStyle(fontSize: 13, color: _failed ? _danger : VesperColors.textDim, height: 1.35))),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      _Section(
        title: 'Find plugins',
        subtitle: 'Scraper repositories from the community, checked every day. Search them and add one with a press.',
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _SmallButton(
                label: 'Browse plugins',
                icon: Icons.travel_explore_rounded,
                primary: true,
                onTap: () => Navigator.of(context).push(ShellRoute<void>(child: const PluginIndexPage())),
              ),
            ),
          ),
        ],
      ),
      _Section(
        title: 'Sources mode',
        children: [
          _Row(
            title: 'Use your own sources only',
            subtitle: 'Hides built-in film, anime, manga, and novel scrapers so only repositories and addons you add are used (supports repo.json, manifest.json, and vyse://plugin?repo=… links)',
            trailing: _Toggle(AppSettings.userSourcesOnly),
          ),
        ],
      ),
      const _TmdbKeySection(),
      _Section(
        title: 'Content visibility',
        children: [
          _Row(
            title: 'Show 18+ extension rows on Home',
            subtitle: 'Off keeps 18+ extensions out of Home while leaving them in Search and Discover',
            trailing: _Toggle(AppSettings.showAdultHomeCatalogs),
          ),
        ],
      ),
      ValueListenableBuilder<List<Addon>>(
        valueListenable: Addons.list,
        builder: (context, list, _) => _Section(
          title: 'Your addons',
          subtitle: list.isEmpty
              ? null
              : 'Home rows and sources follow this order. Torrent results play with P2P streaming (Playback) or your debrid service (Debrid).',
          children: [
            _Row(
              title: 'Auto-update addons & repos on launch',
              subtitle: 'Checks installed addon manifests and plugin repositories once a day automatically',
              trailing: _Toggle(AppSettings.addonsAutoUpdate),
            ),
            if (list.any((a) => !a.builtIn))
              _Row(
                title: 'Addon health & updates',
                subtitle: 'Refresh manifests and check whether each remote addon responds',
                trailing: _SmallButton(
                  label: 'Check updates now',
                  icon: Icons.refresh_rounded,
                  onTap: () => unawaited(Addons.refresh(force: true)),
                ),
              ),
            if (list.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 22),
                child: Text('No addons yet. Paste one above.', style: TextStyle(fontSize: 13.5, color: VesperColors.textDim)),
              )
            else
              for (final (i, a) in list.indexed) _AddonRow(addon: a, first: i == 0, last: i == list.length - 1),
          ],
        ),
      ),
      const _AddonLists(),
    ],
  );
}

class _TmdbKeySection extends StatelessWidget {
  const _TmdbKeySection();

  Future<void> _ask(BuildContext context) async {
    final saved = await showDialog<bool>(context: context, builder: (_) => const _TmdbKeyDialog());
    if (saved != true || !context.mounted) return;
    showToast(context, const Text('Your TMDB key is used now', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.check_circle_rounded);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([TmdbKey.own, TmdbKey.stale]),
    builder: (context, _) {
      final own = TmdbKey.own.value;
      final stale = TmdbKey.stale.value;
      return _Section(
        title: 'TMDB key',
        subtitle: "Use your own key from themoviedb.org (Settings > API) instead of Vesper Movies's. It stays in this device's keychain and never goes to your Vesper Movies account.",
        children: [
          _Row(
            title: !own ? "Vesper Movies's key is used" : (stale ? 'Key not accepted' : 'Your key'),
            subtitle: !own
                ? 'Add yours to use it instead'
                : (stale ? "TMDB no longer accepts your key, so Vesper Movies's is used. Add a new one" : 'TMDB is asked with your key'),
            trailing: own ? null : _SmallButton(label: 'Add your key', icon: Icons.key_rounded, primary: true, onTap: () => _ask(context)),
            below: !own
                ? null
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _SmallButton(label: 'Change key', icon: Icons.key_rounded, onTap: () => _ask(context)),
                      _SmallButton(label: 'Remove', icon: Icons.delete_outline_rounded, danger: true, onTap: TmdbKey.remove),
                    ],
                  ),
          ),
        ],
      );
    },
  );
}

class _TmdbKeyDialog extends StatefulWidget {
  const _TmdbKeyDialog();

  @override
  State<_TmdbKeyDialog> createState() => _TmdbKeyDialogState();
}

class _TmdbKeyDialogState extends State<_TmdbKeyDialog> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final text = _key.text.trim();
    if (_busy || text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    var saved = false;
    var problem = "TMDB didn't accept that key. Check you copied all of it";
    try {
      saved = await TmdbKey.save(text);
    } catch (_) {
      problem = "Couldn't reach TMDB. Try again in a moment";
    }
    if (!mounted) return;
    if (saved) return Navigator.pop(context, true);
    setState(() {
      _busy = false;
      _error = problem;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: VesperColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: const Text('TMDB key', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Sign in at themoviedb.org, open Settings > API, and copy your API key or your API Read Access Token.',
            style: TextStyle(color: VesperColors.textDim, height: 1.35),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _key,
            autofocus: true,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _check(),
            cursorColor: VesperColors.accent,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: 'Paste your API key or API Read Access Token',
              hintStyle: TextStyle(color: VesperColors.textFaint, fontSize: 14),
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
      TextButton(
        onPressed: _busy || _key.text.trim().isEmpty ? null : _check,
        child: Text(_busy ? 'Checking…' : 'Check and save', style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    ],
  );
}

class _AddonLists extends StatefulWidget {
  const _AddonLists();

  @override
  State<_AddonLists> createState() => _AddonListsState();
}

class _AddonListsState extends State<_AddonLists> {
  static const _first = 20;
  final _search = TextEditingController();
  String _query = '';
  String? _picked;
  Future<List<Addon>>? _future;
  String? _futureOf;
  bool _all = false;
  final _busy = <String>{};
  final _failed = <String, String>{};

  @override
  void initState() {
    super.initState();
    _search.addListener(() {
      final q = _search.text.trim();
      if (q != _query) setState(() => _query = q);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static String _key((Addon, AddonCatalog) l) => '${l.$1.manifestUrl}|${l.$2.id}';

  static List<(Addon, AddonCatalog)> _lists(List<Addon> installed) {
    final out = <String, (Addon, AddonCatalog)>{};
    for (final a in installed) {
      if (!a.enabled || a.builtIn) continue;
      for (final c in a.addonCatalogs) {
        final k = _key((a, c));
        if (out[k] == null || c.type == 'all') out[k] = (a, c);
      }
    }
    return out.values.toList();
  }

  Future<void> _install(Addon a) async {
    setState(() {
      _busy.add(a.manifestUrl);
      _failed.remove(a.manifestUrl);
    });
    try {
      await Addons.install(a.manifestUrl);
    } catch (e) {
      _failed[a.manifestUrl] = '$e';
    }
    if (mounted) setState(() => _busy.remove(a.manifestUrl));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<Addon>>(
    valueListenable: Addons.list,
    builder: (context, installed, _) {
      final lists = _lists(installed);
      if (lists.isEmpty) return const SizedBox.shrink();
      final picked = lists.where((l) => _key(l) == _picked).firstOrNull ?? lists.first;
      if (_futureOf != _key(picked)) {
        _futureOf = _key(picked);
        _future = MetaAddons.addonList(picked.$1, picked.$2);
      }
      bool has(Addon a) => installed.any((x) => x.manifestUrl == a.manifestUrl || x.id == a.id);
      return _Section(
        title: 'Find addons',
        subtitle: 'From the lists your addons offer. Installing one adds it to Your addons.',
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final l in lists)
                  _SmallButton(
                    label: '${l.$2.name} · ${l.$1.name}',
                    primary: _key(l) == _key(picked),
                    onTap: () => setState(() {
                      _picked = _key(l);
                      _all = false;
                    }),
                  ),
              ],
            ),
          ),
          FutureBuilder<List<Addon>>(
            future: _future,
            builder: (context, snap) {
              if (snap.hasError) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text("Couldn't load this list from ${picked.$1.name}.", style: TextStyle(fontSize: 13.5, color: VesperColors.textDim)),
                );
              }
              final found = snap.data;
              if (found == null) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))),
                );
              }
              if (found.isEmpty) {
                return Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text('This list is empty.', style: TextStyle(fontSize: 13.5, color: VesperColors.textDim)),
                );
              }
              final q = _query.toLowerCase();
              final filtered = q.isEmpty
                  ? found
                  : [
                      for (final a in found)
                        if (a.name.toLowerCase().contains(q) || a.description.toLowerCase().contains(q)) a,
                    ];
              final shown = (_all || q.isNotEmpty) ? filtered : filtered.take(_first).toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextField(
                      controller: _search,
                      autocorrect: false,
                      enableSuggestions: false,
                      cursorColor: VesperColors.accent,
                      style: const TextStyle(fontSize: 14),
                      decoration: InputDecoration(
                        hintText: 'Search ${picked.$2.name} (${found.length} addons)',
                        hintStyle: TextStyle(color: VesperColors.textFaint, fontSize: 13.5),
                        prefixIcon: Icon(Icons.search_rounded, size: 18, color: VesperColors.textDim),
                        suffixIcon: _query.isEmpty
                            ? null
                            : IconButton(
                                icon: Icon(Icons.close_rounded, size: 18, color: VesperColors.textDim),
                                onPressed: () => _search.clear(),
                              ),
                        isDense: true,
                        filled: true,
                        fillColor: VesperColors.bg,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: VesperColors.stroke),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: VesperColors.stroke),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: VesperColors.accent),
                        ),
                      ),
                    ),
                  ),
                  if (filtered.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Text('No addons match "$_query".', style: TextStyle(fontSize: 13.5, color: VesperColors.textDim)),
                    ),
                  for (final (i, a) in shown.indexed) ...[
                    if (i > 0) Divider(height: 1, thickness: 1, color: VesperColors.stroke),
                    _ListedAddon(
                      addon: a,
                      installed: has(a),
                      busy: _busy.contains(a.manifestUrl),
                      error: _failed[a.manifestUrl],
                      onInstall: () => _install(a),
                    ),
                  ],
                  if (q.isEmpty && shown.length < filtered.length) ...[
                    Divider(height: 1, thickness: 1, color: VesperColors.stroke),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _SmallButton(label: 'Show all ${filtered.length}', onTap: () => setState(() => _all = true)),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      );
    },
  );
}

class _ListedAddon extends StatelessWidget {
  const _ListedAddon({required this.addon, required this.installed, required this.busy, required this.onInstall, this.error});
  final Addon addon;
  final bool installed;
  final bool busy;
  final String? error;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final a = addon;
    final phone = Layout.isPhone(context);
    final logo = ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: SizedBox.square(
        dimension: 42,
        child: a.logo == null ? _Initial(a.name) : CachedNetworkImage(imageUrl: a.logo!, fit: BoxFit.cover, errorWidget: (_, _, _) => _Initial(a.name)),
      ),
    );
    final Widget action = installed
        ? const _Kind('Installed', Icons.check_rounded)
        : busy
        ? const SizedBox(width: 92, child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))))
        : a.needsSetup
        ? _SmallButton(
            label: 'Set up',
            icon: Icons.tune_rounded,
            onTap: () => launchUrl(Uri.parse(a.configureUrl ?? '${a.base}/configure'), mode: LaunchMode.externalApplication),
          )
        : _SmallButton(label: 'Install', icon: Icons.add_rounded, primary: true, onTap: onInstall);
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(a.name, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
            if (a.version.isNotEmpty) Text('v${a.version}', style: TextStyle(fontSize: 12, color: VesperColors.textFaint)),
            if (a.catalogs.isNotEmpty) const _Kind('Catalogs', Icons.view_carousel_outlined),
            if (a.meta) const _Kind('Details', Icons.info_outline_rounded),
            if (a.streams) const _Kind('Sources', Icons.play_circle_outline_rounded),
            if (a.subtitles) const _Kind('Subtitles', Icons.closed_caption_outlined),
          ],
        ),
        if (a.description.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(a.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim, height: 1.35)),
        ],
        if (error != null) ...[
          const SizedBox(height: 6),
          Text(error!, style: const TextStyle(fontSize: 12.5, color: _danger, height: 1.35)),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [logo, const SizedBox(width: 14), Expanded(child: info)]),
                const SizedBox(height: 10),
                Align(alignment: Alignment.centerRight, child: action),
              ],
            )
          : Row(children: [logo, const SizedBox(width: 16), Expanded(child: info), const SizedBox(width: 16), action]),
    );
  }
}

Future<void> _showPluginLog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    backgroundColor: VesperColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: const Text('Plugin log', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: double.maxFinite,
      height: 360,
      child: ValueListenableBuilder<List<String>>(
        valueListenable: PluginLog.lines,
        builder: (context, lines, _) => lines.isEmpty
            ? Center(
                child: Text('Nothing yet. Plugins write here when they look for a title.', textAlign: TextAlign.center, style: TextStyle(color: VesperColors.textDim)),
              )
            : ListView(
                reverse: true,
                children: [
                  for (final l in lines.reversed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(l, style: TextStyle(fontSize: 12, height: 1.35, fontFamily: 'monospace', color: VesperColors.textDim)),
                    ),
                ],
              ),
      ),
    ),
    actions: [
      _SmallButton(label: 'Clear', icon: Icons.delete_sweep_outlined, onTap: PluginLog.clear),
      _SmallButton(label: 'Close', icon: Icons.close_rounded, primary: true, onTap: () => Navigator.pop(ctx)),
    ],
  ),
);

Future<void> _showPluginCatalogs(BuildContext context, Addon a) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    backgroundColor: VesperColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: const Text('Catalogs to browse', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(width: double.maxFinite, height: 420, child: _PluginCatalogList(addon: a)),
    actions: [_SmallButton(label: 'Done', icon: Icons.check_rounded, primary: true, onTap: () => Navigator.pop(ctx))],
  ),
);

class _PluginCatalogList extends StatefulWidget {
  const _PluginCatalogList({required this.addon});
  final Addon addon;

  @override
  State<_PluginCatalogList> createState() => _PluginCatalogListState();
}

class _PluginCatalogListState extends State<_PluginCatalogList> {
  late final Future<PluginRepoInfo> _info = _read();
  late final Set<String> _on = {...?widget.addon.browse};

  late final Set<String> _comicsOff = {...widget.addon.comicsOff};
  late final Set<String> _novelsOff = {...widget.addon.novelsOff};

  Future<PluginRepoInfo> _read() async {
    final url = widget.addon.manifestUrl;
    var info = await PluginRepos.local(url) ?? await PluginRepos.install(url);
    final stale = info.plugins.any((p) => p.stale);
    if (stale) info = await PluginRepos.install(url);
    final unpicked = widget.addon.browse == null;
    if (unpicked) _on.addAll([for (final p in info.plugins) if (!p.vega && !p.comic && !p.novel && p.catalogs.isNotEmpty) p.id]);
    if (stale || unpicked) await Addons.setBrowse(widget.addon, [..._on]);
    return info;
  }

  bool _isOn(PluginEntry p) => p.comic ? !_comicsOff.contains(p.id) : p.novel ? !_novelsOff.contains(p.id) : _on.contains(p.id);

  void _flip(PluginEntry p) {
    setState(() {
      final set = p.comic ? _comicsOff : p.novel ? _novelsOff : _on;
      set.contains(p.id) ? set.remove(p.id) : set.add(p.id);
    });
    unawaited(Addons.setBrowse(widget.addon, [..._on], comicsOff: [..._comicsOff], novelsOff: [..._novelsOff]));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<PluginRepoInfo>(
    future: _info,
    builder: (context, snap) {
      if (snap.hasError) {
        return Center(
          child: Text("Couldn't read its plugins: ${snap.error}", textAlign: TextAlign.center, style: TextStyle(color: VesperColors.textDim)),
        );
      }
      final info = snap.data;
      if (info == null) {
        return Center(
          child: ValueListenableBuilder(
            valueListenable: PluginRepos.installing,
            builder: (context, i, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(height: 14),
                Text(
                  i == null || i.total == 0 ? 'Reading its plugins…' : 'Reading its plugins: ${i.done} of ${i.total}',
                  style: TextStyle(fontSize: 13, color: VesperColors.textDim),
                ),
              ],
            ),
          ),
        );
      }
      final listing = [for (final p in info.plugins) if (p.catalogs.isNotEmpty || p.novel) p];
      if (listing.isEmpty) {
        return Center(
          child: Text(
            "None of its plugins lists titles to browse. They still find sources for what you play.",
            textAlign: TextAlign.center,
            style: TextStyle(color: VesperColors.textDim, height: 1.35),
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Turned on, a plugin's catalogs show on Home, Discover and search, and its titles open on their own pages. Comic and novel plugins show in Manga and Novels.",
            style: TextStyle(fontSize: 13, color: VesperColors.textDim, height: 1.35),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView(
              children: [
                for (final (i, p) in listing.indexed)
                  _PluginBrowseRow(plugin: p, on: _isOn(p), first: i == 0, onTap: () => _flip(p)),
              ],
            ),
          ),
        ],
      );
    },
  );
}

class _PluginBrowseRow extends StatelessWidget {
  const _PluginBrowseRow({required this.plugin, required this.on, required this.first, required this.onTap});
  final PluginEntry plugin;
  final bool on;
  final bool first;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final names = [for (final c in plugin.catalogs) if (!c.searchOnly) c.name];
    final what = [
      if (plugin.comic) 'In Manga',
      if (names.isNotEmpty) '${names.length} catalog${names.length == 1 ? '' : 's'}: ${names.take(4).join(', ')}${names.length > 4 ? '…' : ''}',
      if (plugin.catalogs.any((c) => c.search)) 'search',
    ].join(' · ');
    return Pressable(
      onTap: onTap,
      autofocus: first,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: Colors.white.withValues(alpha: hovered ? .08 : .04)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(PluginCatalogs.plainName(plugin.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                  if (what.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(what, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim, height: 1.3)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            ExcludeFocus(child: IgnorePointer(child: _Switch(value: on, onChanged: (_) {}))),
          ],
        ),
      ),
    );
  }
}

Future<void> _showAddonCatalogs(BuildContext context, Addon a) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    backgroundColor: VesperColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text('Rows on Home · ${a.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(width: double.maxFinite, height: 420, child: _AddonCatalogList(addon: a)),
    actions: [_SmallButton(label: 'Done', icon: Icons.check_rounded, primary: true, onTap: () => Navigator.pop(ctx))],
  ),
);

class _AddonCatalogList extends StatefulWidget {
  const _AddonCatalogList({required this.addon});
  final Addon addon;

  static List<AddonCatalog> listed(Addon a) => [for (final c in a.catalogs) if (c.board || c.browsable) c];

  @override
  State<_AddonCatalogList> createState() => _AddonCatalogListState();
}

class _AddonCatalogListState extends State<_AddonCatalogList> {
  late final Set<String> _off = {...widget.addon.catalogsOff};

  void _flip(AddonCatalog c) {
    final key = Addon.catalogKey(c);
    setState(() => _off.contains(key) ? _off.remove(key) : _off.add(key));
    Addons.setCatalogsOff(widget.addon, [..._off]);
  }

  @override
  Widget build(BuildContext context) {
    final all = _AddonCatalogList.listed(widget.addon);
    var rows = 0;
    String where(AddonCatalog c) {
      if (_off.contains(Addon.catalogKey(c))) return 'Off';
      if (c.board && rows < AddonHome.rows) {
        rows++;
        return 'A row on Home';
      }
      return 'A card under "More from ${widget.addon.name}", and on Discover';
    }

    final rowsOf = [for (final c in all.where((c) => c.board)) (c, where(c)), for (final c in all.where((c) => !c.board)) (c, where(c))];
    final order = {for (final r in rowsOf) r.$1: r.$2};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Turned off, a catalog leaves Home and Discover, and the next one takes its place. Search still asks it.',
          style: TextStyle(fontSize: 13, color: VesperColors.textDim, height: 1.35),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView(
            children: [
              for (final (i, c) in all.indexed)
                _CatalogSwitchRow(
                  name: MetaAddons.catalogTitle(c),
                  what: order[c] ?? '',
                  on: !_off.contains(Addon.catalogKey(c)),
                  first: i == 0,
                  onTap: () => _flip(c),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CatalogSwitchRow extends StatelessWidget {
  const _CatalogSwitchRow({required this.name, required this.what, required this.on, required this.first, required this.onTap});
  final String name;
  final String what;
  final bool on;
  final bool first;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    autofocus: first,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: Colors.white.withValues(alpha: hovered ? .08 : .04)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                if (what.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(what, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim, height: 1.3)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          ExcludeFocus(child: IgnorePointer(child: _Switch(value: on, onChanged: (_) {}))),
        ],
      ),
    ),
  );
}

class _AddonRow extends StatelessWidget {
  const _AddonRow({required this.addon, required this.first, required this.last});
  final Addon addon;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final a = addon;
    final usenet = a.manifestUrl == Addon.usenet.manifestUrl;
    final phone = Layout.isPhone(context);
    final logo = ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: SizedBox.square(
        dimension: 46,
        child: a.logo == null
            ? _Initial(a.name)
            : CachedNetworkImage(imageUrl: a.logo!, fit: BoxFit.cover, errorWidget: (_, _, _) => _Initial(a.name)),
      ),
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _IconAction(icon: Icons.arrow_upward_rounded, tooltip: 'Move up', onTap: first ? null : () => Addons.move(a, -1)),
        _IconAction(icon: Icons.arrow_downward_rounded, tooltip: 'Move down', onTap: last ? null : () => Addons.move(a, 1)),
        if (a.configureUrl != null)
          _IconAction(
            icon: Icons.tune_rounded,
            tooltip: 'Configure (then paste the new link above)',
            onTap: () => launchUrl(Uri.parse(a.configureUrl!), mode: LaunchMode.externalApplication),
          ),
        if (a.plugins) _IconAction(icon: Icons.view_carousel_outlined, tooltip: 'Catalogs to browse', onTap: () => _showPluginCatalogs(context, a)),
        if (!a.plugins && !a.builtIn && _AddonCatalogList.listed(a).isNotEmpty)
          _IconAction(icon: Icons.view_carousel_outlined, tooltip: 'Rows on Home', onTap: () => _showAddonCatalogs(context, a)),
        if (a.plugins) _IconAction(icon: Icons.receipt_long_rounded, tooltip: 'Plugin log', onTap: () => _showPluginLog(context)),
        if (usenet) _IconAction(icon: Icons.tune_rounded, tooltip: 'Usenet settings', onTap: () => _openUsenetTab(context)),
        if (!a.builtIn) _IconAction(icon: Icons.delete_outline_rounded, tooltip: 'Remove', danger: true, onTap: () => Addons.remove(a)),
        const SizedBox(width: 8),
        _Switch(value: a.enabled, onChanged: (on) => _setAddonOn(context, a, on)),
      ],
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(a.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: a.enabled ? VesperColors.text : VesperColors.textDim)),
            if (a.version.isNotEmpty) Text('v${a.version}', style: TextStyle(fontSize: 12, color: VesperColors.textFaint)),
            for (final tag in a.categoryTags) _Kind(tag.label, _categoryIcon(tag.label), accent: tag.adult),
            if (!a.builtIn)
              ValueListenableBuilder<Map<String, AddonHealth>>(
                valueListenable: Addons.health,
                builder: (context, map, _) {
                  final status = map[a.manifestUrl] ?? AddonHealth.unknown;
                  if (status == AddonHealth.unknown) return const SizedBox.shrink();
                  final ok = status == AddonHealth.ok;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: ok ? const Color(0xFF3DDC97) : const Color(0xFFFF6B6B)),
                      ),
                      const SizedBox(width: 4),
                      Text(ok ? 'Reachable' : 'Unreachable', style: TextStyle(fontSize: 11.5, color: ok ? const Color(0xFF3DDC97) : const Color(0xFFFF6B6B), fontWeight: FontWeight.w600)),
                    ],
                  );
                },
              ),
            if (a.builtIn) const _Kind('Built in', Icons.verified_outlined),
            if (a.plugins) const _Kind('Plugins', Icons.code_rounded),
            if (a.catalogs.isNotEmpty || a.manifestUrl == Addon.tmdb.manifestUrl) const _Kind('Catalogs', Icons.view_carousel_outlined),
            if (a.meta) const _Kind('Details', Icons.info_outline_rounded),
            if (a.streams) const _Kind('Sources', Icons.play_circle_outline_rounded),
            if (a.subtitles) const _Kind('Subtitles', Icons.closed_caption_outlined),
          ],
        ),
        if (a.description.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(a.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim, height: 1.35)),
        ],
        if (usenet) _UsenetAddonNote(on: a.enabled),
        if (a.manifestUrl == Addon.tmdb.manifestUrl && !a.enabled && Addons.catalogAddons.isEmpty) ...[
          const SizedBox(height: 6),
          const Text(
            'With TMDB off and no metadata addon on, Home, Discover and search have nothing to show.',
            style: TextStyle(fontSize: 12.5, color: _danger, height: 1.35),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [logo, const SizedBox(width: 14), Expanded(child: info)]),
                const SizedBox(height: 10),
                Align(alignment: Alignment.centerRight, child: controls),
              ],
            )
          : Row(
              children: [
                logo,
                const SizedBox(width: 16),
                Expanded(child: info),
                const SizedBox(width: 16),
                controls,
              ],
            ),
    );
  }
}

class _Initial extends StatelessWidget {
  const _Initial(this.name);
  final String name;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: VesperColors.accent.withValues(alpha: .18),
    child: Center(
      child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
    ),
  );
}

IconData _categoryIcon(String label) => switch (label) {
  '18+' => Icons.local_fire_department_rounded,
  'Shorts' => Icons.smart_display_rounded,
  'Anime' => Icons.auto_awesome_rounded,
  'Asian Drama' => Icons.theaters_rounded,
  'Manga' => Icons.menu_book_outlined,
  'Novels' => Icons.history_edu_outlined,
  'Movies' => Icons.movie_outlined,
  'Series' => Icons.tv_rounded,
  _ => Icons.category_outlined,
};

class _Kind extends StatelessWidget {
  const _Kind(this.label, this.icon, {this.accent = false});
  final String label;
  final IconData icon;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final fg = accent ? VesperColors.accent : VesperColors.textDim;
    final bg = accent ? VesperColors.accent.withValues(alpha: .16) : VesperColors.ink.withValues(alpha: .07);
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 3, 9, 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(26)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg)),
        ],
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({required this.icon, required this.tooltip, required this.onTap, this.danger = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Pressable(
      onTap: onTap ?? () {},
      builder: (context, hovered, _) => Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          color: onTap != null && hovered ? (danger ? _danger.withValues(alpha: .14) : VesperColors.ink.withValues(alpha: .08)) : Colors.transparent,
        ),
        child: Icon(
          icon,
          size: 18,
          color: onTap == null ? VesperColors.textFaint.withValues(alpha: .4) : (danger && hovered ? _danger : VesperColors.textDim),
        ),
      ),
    ),
  );
}


class _SourcesTab extends StatelessWidget {
  const _SourcesTab();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.sourceOrder, AppSettings.sourcesOff, AppSettings.sourcesAllAtOnce, FebBox.signedIn]),
    builder: (context, _) {
      final list = orderedFilmSources();
      final firstOn = list.indexWhere(filmSourceOn);
      final onCount = list.where(filmSourceOn).length;
      final together = askAllSourcesAtOnce;
      void save(int from, int to) {
        final next = [...list];
        next.insert(to, next.removeAt(from));
        setFilmSourceOrder(next);
      }

      return Column(children: [
        const _FebBoxSection(),
        _Section(
        title: 'Film and TV sources',
        subtitle: together
            ? 'When a film or episode starts, every source that is on is asked at once, and the best link of the first few seconds '
                'plays (Playback > Preferred quality; on Automatic, the first that plays). '
                'Switch a source off to leave it out; the order is the one the player lists them in. Anime has servers of its own.'
            : 'When a film or episode starts these are asked from the top down, and the first to answer plays. '
                'Drag a row or use the arrows to change the order; switch one off to skip it. Anime has servers of its own.',
        children: [
          _Row(
            title: 'Ask every source at once',
            subtitle: 'Instead of one after another. Links are gathered for up to five seconds and the best plays, and the other '
                "sources keep looking while you watch: their links show up in the player's Sources menu as they come. "
                'Uses more data at the start. This device only',
            trailing: _Toggle(AppSettings.sourcesAllAtOnce),
          ),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: list.length,
            // ignore: deprecated_member_use
            onReorder: reorderTo(save),
            proxyDecorator: (child, _, _) => Material(
              color: Colors.transparent,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFF1D1D20),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: child,
              ),
            ),
            itemBuilder: (context, i) => _SourceRow(
              key: ValueKey(list[i].id),
              source: list[i],
              index: i,
              count: list.length,
              first: !together && i == firstOn,
              locked: onCount == 1 && filmSourceOn(list[i]),
              onMove: (d) => save(i, i + d),
            ),
          ),
          _Row(
            title: 'Default order',
            subtitle: 'Movy first and every source on',
            trailing: _SmallButton(
              label: 'Reset',
              icon: Icons.restart_alt_rounded,
              onTap: () {
                AppSettings.sourceOrder.set('');
                AppSettings.sourcesOff.set('');
              },
            ),
          ),
        ],
        ),
      ]);
    },
  );
}

class _FebBoxSection extends StatefulWidget {
  const _FebBoxSection();

  @override
  State<_FebBoxSection> createState() => _FebBoxSectionState();
}

class _FebBoxSectionState extends State<_FebBoxSection> {
  bool _stale = false;

  @override
  void initState() {
    super.initState();
    if (FebBox.signedIn.value && FebBox.user.value == null) _look();
  }

  Future<void> _look() async {
    try {
      final u = await FebBox.check();
      if (mounted) setState(() => _stale = u == null);
    } catch (_) {}
  }

  Future<void> _ask() async {
    final u = await showDialog<FebBoxUser>(context: context, builder: (_) => const _FebBoxTokenDialog());
    if (u == null || !mounted) return;
    setState(() => _stale = false);
    showToast(context, const Text('FebBox is on and asked first', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.check_circle_rounded);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([FebBox.signedIn, FebBox.user]),
    builder: (context, _) {
      final on = FebBox.signedIn.value;
      final u = FebBox.user.value;
      return _Section(
        title: 'FebBox',
        subtitle: "Films and shows from your own FebBox account. Its token stays in this device's keychain and never goes to your Vesper Movies account.",
        children: [
          _Row(
            title: !on ? 'FebBox UI token' : (_stale ? 'Token not accepted' : (u == null ? 'Token saved' : 'Signed in')),
            subtitle: !on
                ? 'Add it, and FebBox is switched on and asked first'
                : _stale
                ? 'FebBox no longer takes the saved token. Add a new one'
                : (u?.describe ?? 'FebBox is asked with it'),
            trailing: on ? null : _SmallButton(label: 'Add token', icon: Icons.key_rounded, primary: true, onTap: _ask),
            below: !on
                ? null
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _SmallButton(label: 'Change token', icon: Icons.key_rounded, onTap: _ask),
                      _SmallButton(
                        label: 'Remove',
                        icon: Icons.logout_rounded,
                        danger: true,
                        onTap: () {
                          setState(() => _stale = false);
                          FebBox.signOut();
                        },
                      ),
                    ],
                  ),
          ),
        ],
      );
    },
  );
}

class _FebBoxTokenDialog extends StatefulWidget {
  const _FebBoxTokenDialog();

  @override
  State<_FebBoxTokenDialog> createState() => _FebBoxTokenDialogState();
}

class _FebBoxTokenDialogState extends State<_FebBoxTokenDialog> {
  final _token = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final text = _token.text.trim();
    if (_busy || text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    FebBoxUser? u;
    var problem = "FebBox didn't accept that token. Check you copied all of it";
    try {
      u = await FebBox.signIn(text);
    } catch (_) {
      problem = "Couldn't reach FebBox. Try again in a moment";
    }
    if (!mounted) return;
    if (u != null) return Navigator.pop(context, u);
    setState(() {
      _busy = false;
      _error = problem;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: VesperColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: const Text('FebBox UI token', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Sign in at febbox.com in a browser, then copy the value of its "ui" cookie and paste it here.',
            style: TextStyle(color: VesperColors.textDim, height: 1.35),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _token,
            autofocus: true,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _check(),
            cursorColor: VesperColors.accent,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: 'Paste your FebBox UI token',
              hintStyle: TextStyle(color: VesperColors.textFaint, fontSize: 14),
              errorText: _error,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
      TextButton(
        onPressed: _busy || _token.text.trim().isEmpty ? null : _check,
        child: Text(_busy ? 'Checking…' : 'Check and save', style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    ],
  );
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    super.key,
    required this.source,
    required this.index,
    required this.count,
    required this.first,
    required this.locked,
    required this.onMove,
  });
  final FilmSource source;
  final int index;
  final int count;
  final bool first;
  final bool locked;
  final ValueChanged<int> onMove;

  @override
  Widget build(BuildContext context) {
    final s = source;
    final on = filmSourceOn(s);
    final ready = filmSourceReady(s);
    final phone = Layout.isPhone(context);
    final handle = ReorderableDragStartListener(
      index: index,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Padding(
          padding: EdgeInsets.only(right: 10),
          child: Icon(Icons.drag_indicator_rounded, size: 20, color: VesperColors.textFaint),
        ),
      ),
    );
    final badge = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        color: on ? VesperColors.accent.withValues(alpha: .16) : VesperColors.ink.withValues(alpha: .06),
      ),
      child: Text(
        '${index + 1}',
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: on ? VesperColors.accent : VesperColors.textFaint),
      ),
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(s.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: on ? VesperColors.text : VesperColors.textDim)),
            if (first) const _Kind('Asked first', Icons.bolt_rounded),
            if (s.filmsOnly) const _Kind('Films only', Icons.movie_outlined),
            if (s.showsOnly) const _Kind('Shows only', Icons.live_tv_rounded),
            if (!ready) const _Kind('Needs its token', Icons.key_rounded) else if (!on) const _Kind('Off', Icons.block_rounded),
          ],
        ),
        const SizedBox(height: 4),
        Text(s.note, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim, height: 1.35)),
      ],
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _IconAction(icon: Icons.arrow_upward_rounded, tooltip: 'Move up', onTap: index == 0 ? null : () => onMove(-1)),
        _IconAction(icon: Icons.arrow_downward_rounded, tooltip: 'Move down', onTap: index == count - 1 ? null : () => onMove(1)),
        const SizedBox(width: 8),
        Tooltip(
          message: !ready ? 'Add its token above first' : (locked ? 'At least one source stays on' : (on ? 'Skip this source' : 'Use this source')),
          child: _Switch(value: on, onChanged: (v) => locked || !ready ? null : setFilmSourceOn(s, v)),
        ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (index > 0) Divider(height: 1, thickness: 1, color: VesperColors.stroke),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: phone
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [handle, badge, const SizedBox(width: 14), Expanded(child: info)]),
                    const SizedBox(height: 8),
                    Align(alignment: Alignment.centerRight, child: controls),
                  ],
                )
              : Row(children: [handle, badge, const SizedBox(width: 16), Expanded(child: info), const SizedBox(width: 16), controls]),
        ),
      ],
    );
  }
}


class _DebridTab extends StatefulWidget {
  const _DebridTab();

  @override
  State<_DebridTab> createState() => _DebridTabState();
}

class _DebridTabState extends State<_DebridTab> {
  final _key = TextEditingController();
  bool _show = false;
  bool _busy = false;
  String? _message;
  bool _failed = false;
  String? _account;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = Debrid.provider;
    _key.clear();
    _account = null;
    _message = null;
    if (p == null) {
      if (mounted) setState(() {});
      return;
    }
    final k = await Debrid.keyOf(p) ?? '';
    if (!mounted || Debrid.provider != p) return;
    setState(() => _key.text = k);
    if (k.isEmpty) return;
    final user = await Debrid.verify(p, k);
    if (!mounted || Debrid.provider != p) return;
    setState(() {
      _account = user == null ? null : Debrid.describe(user);
      _failed = user == null;
      _message = user == null ? "${p.label} didn't accept the saved key. Paste a new one." : null;
    });
  }

  void _pick(DebridProvider? p) {
    AppSettings.debridProvider.set(p?.id ?? '');
    _load();
  }

  Future<void> _save() async {
    final p = Debrid.provider;
    final k = _key.text.trim();
    if (p == null || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    if (k.isEmpty) {
      await Debrid.saveKey(p, '');
      _account = null;
      _failed = false;
      _message = 'Key removed.';
    } else {
      final user = await Debrid.verify(p, k);
      if (user == null) {
        _failed = true;
        _message = "${p.label} didn't accept that key. Check you copied all of it.";
      } else {
        await Debrid.saveKey(p, k);
        _failed = false;
        _account = Debrid.describe(user);
        _message = 'Connected to ${p.label}.';
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([AppSettings.debridProvider, AppSettings.debridOn, Debrid.keyed]),
    builder: (context, _) {
      final p = Debrid.provider;
      return Column(
        children: [
          _Section(
            title: 'Service',
            subtitle: 'A debrid service downloads the torrent on its own servers and streams it to you over HTTPS. Nothing is shared peer to peer from your device.',
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final o in <DebridProvider?>[null, ...DebridProvider.values])
                      Pressable(
                        onTap: () => _pick(o),
                        builder: (context, hovered, _) {
                          final on = o == p;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              color: on ? VesperColors.ink.withValues(alpha: .16) : VesperColors.ink.withValues(alpha: hovered ? .08 : .04),
                            ),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Text(o?.label ?? 'None', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: on ? VesperColors.text : VesperColors.textDim)),
                              if (o != null && Debrid.keyed.value.contains(o)) ...[
                                const SizedBox(width: 8),
                                const Icon(Icons.check_circle_rounded, size: 15, color: Color(0xFF3DDC97)),
                              ],
                            ]),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (p != null)
            _Section(
              title: '${p.label} key',
              subtitle: "Kept in this device's keychain. It never goes to your Vesper Movies account.",
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _key,
                              enabled: !_busy,
                              obscureText: !_show,
                              onSubmitted: (_) => _save(),
                              onChanged: (_) => setState(() {}),
                              style: const TextStyle(fontSize: 14),
                              decoration: InputDecoration(
                                hintText: 'Paste your ${p.label} API key',
                                hintStyle: TextStyle(color: VesperColors.textFaint),
                                isDense: true,
                                filled: true,
                                fillColor: VesperColors.ink.withValues(alpha: .05),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                                prefixIcon: Icon(Icons.key_rounded, size: 18, color: VesperColors.textDim),
                                suffixIcon: IconButton(
                                  tooltip: _show ? 'Hide' : 'Show',
                                  iconSize: 18,
                                  color: VesperColors.textDim,
                                  onPressed: () => setState(() => _show = !_show),
                                  icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                                ),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: VesperColors.stroke)),
                                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: VesperColors.stroke)),
                                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: VesperColors.accent.withValues(alpha: .7))),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          _busy
                              ? const SizedBox(width: 92, child: Center(child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))))
                              : _SmallButton(
                                  label: _key.text.trim().isEmpty && Debrid.keyed.value.contains(p) ? 'Remove' : 'Save',
                                  icon: Icons.check_rounded,
                                  primary: true,
                                  onTap: _save,
                                ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(children: [
                        Pressable(
                          onTap: () => launchUrl(Uri.parse(p.keyPage), mode: LaunchMode.externalApplication),
                          builder: (context, hovered, _) => Text(
                            'Get your key from ${p.label} ↗',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: hovered ? VesperColors.text : VesperColors.accent),
                          ),
                        ),
                        const Spacer(),
                        if (_account != null)
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.verified_rounded, size: 16, color: Color(0xFF3DDC97)),
                            const SizedBox(width: 6),
                            Text(_account!, style: TextStyle(fontSize: 13, color: VesperColors.textDim)),
                          ]),
                      ]),
                      if (_message != null) ...[
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(_failed ? Icons.error_outline_rounded : Icons.check_circle_rounded, size: 16, color: _failed ? _danger : const Color(0xFF3DDC97)),
                            const SizedBox(width: 8),
                            Expanded(child: Text(_message!, style: TextStyle(fontSize: 13, color: _failed ? _danger : VesperColors.textDim, height: 1.35))),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          _Section(
            title: 'Streaming',
            children: [
              _Row(
                title: 'Play torrents through debrid',
                subtitle: Debrid.active
                    ? 'On: torrents play from ${Debrid.name} instead of peer to peer. In a watch party you host, everyone streams your link.'
                    : p == null
                    ? 'Pick a service and save its key first.'
                    : !Debrid.keyed.value.contains(p)
                    ? 'Save your ${p.label} key first.'
                    : 'Off: torrents play peer to peer (when P2P streaming is allowed in Playback).',
                trailing: _Toggle(AppSettings.debridOn),
              ),
              _Row(
                title: 'Sync debrid keys across my devices',
                subtitle: 'Opt-in: saves your debrid API keys to your Vesper Movies account so other signed-in devices receive them automatically',
                trailing: ValueListenableBuilder<bool>(
                  valueListenable: AppSettings.syncDebridKeys,
                  builder: (context, v, _) => _Switch(
                    value: v,
                    onChanged: (next) {
                      AppSettings.syncDebridKeys.set(next);
                      if (next) Debrid.syncRevision.value++;
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}
