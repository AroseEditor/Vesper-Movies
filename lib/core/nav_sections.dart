import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/app_settings.dart';
import 'platform/apple_tv.dart';
import 'platform/platform_detector.dart';
import 'platform/tizen_tv.dart';

class NavItem {
  const NavItem(this.id, this.label, this.icon, this.activeIcon, {this.glyph});

  final String id;
  final String label;
  final IconData icon;
  final IconData activeIcon;

  final String? glyph;
}

const navItems = [
  NavItem('home', 'Home', Icons.home_outlined, Icons.home_rounded),
  NavItem('discover', 'Discover', Icons.explore_outlined, Icons.explore_rounded),
  NavItem('search', 'Search', Icons.search_rounded, Icons.search_rounded),
  NavItem('movies', 'Movies', Icons.movie_creation_outlined, Icons.movie_creation_rounded),
  NavItem('tv', 'TV Shows', Icons.tv_outlined, Icons.tv_rounded),
  NavItem('anime', 'Anime', Icons.circle, Icons.circle, glyph: 'ヴ'),
  NavItem('shorts', 'Shorts', Icons.smart_display_outlined, Icons.smart_display_rounded),
  NavItem('top', 'Top Rated', Icons.star_border_rounded, Icons.star_rounded),
  NavItem('list', 'My List', Icons.bookmark_border_rounded, Icons.bookmark_rounded),
  NavItem('downloads', 'Downloads', Icons.download_outlined, Icons.download_rounded),
  NavItem('history', 'History', Icons.history_rounded, Icons.history_rounded),
  NavItem('servers', 'Servers', Icons.dns_outlined, Icons.dns_rounded),
  NavItem('manga', 'Manga', Icons.menu_book_outlined, Icons.menu_book_rounded),
  NavItem('novels', 'Novels', Icons.history_edu_outlined, Icons.history_edu_rounded),
  NavItem('music', 'Music', Icons.music_note_outlined, Icons.music_note_rounded),
  NavItem('audiobooks', 'Audiobooks', Icons.headphones_outlined, Icons.headphones_rounded),
  NavItem('radio', 'Radio', Icons.radio_outlined, Icons.radio_rounded),
  NavItem('live', 'Live TV', Icons.live_tv_outlined, Icons.live_tv_rounded),
];

NavItem navItem(String id) => navItems.firstWhere((s) => s.id == id, orElse: () => navItems.first);

abstract final class NavLayout {
  static final Listenable changes = Listenable.merge([AppSettings.navOrder, AppSettings.navOff, AppSettings.disableLiveTvSources]);

  static List<String> _ids(String raw) => [for (final s in raw.split(',')) if (s.trim().isNotEmpty) s.trim()];

  static List<NavItem> get all {
    final byId = {for (final s in navItems) if (_here(s)) s.id: s};
    final out = <NavItem>[];
    for (final id in _ids(AppSettings.navOrder.value)) {
      final s = byId[id];
      if (s != null && !out.contains(s)) out.add(s);
    }
    for (var i = 0; i < navItems.length; i++) {
      if (out.contains(navItems[i]) || !_here(navItems[i])) continue;
      var at = 0;
      for (var j = i - 1; j >= 0; j--) {
        final k = out.indexOf(navItems[j]);
        if (k >= 0) {
          at = k + 1;
          break;
        }
      }
      out.insert(at, navItems[i]);
    }
    return out;
  }

  static bool _here(NavItem s) =>
      !(s.id == 'downloads' && !downloadsHere) && !(s.id == 'live' && AppSettings.disableLiveTvSources.value);

  static bool get downloadsHere =>
      !(AppleTv.isTv || LinuxTv.isTv) && (!PlatformDetector.isTVDevice() || (!kIsWeb && defaultTargetPlatform == TargetPlatform.android));

  static List<NavItem> get visible {
    final list = all, off = _ids(AppSettings.navOff.value).toSet();
    final on = [for (final s in list) if (!off.contains(s.id)) s];
    return on.isEmpty ? [list.first] : on;
  }

  static bool shows(String id) => visible.any((s) => s.id == id);

  static void setOrder(List<NavItem> order) {
    final ids = [for (final s in order) s.id].join(',');
    AppSettings.navOrder.set(ids == [for (final s in navItems) s.id].join(',') ? '' : ids);
  }

  static void setOn(NavItem s, bool on) {
    final shown = visible;
    if (on == shown.contains(s)) return;
    if (!on && shown.length == 1) return;
    final off = _ids(AppSettings.navOff.value)..remove(s.id);
    if (!on) off.add(s.id);
    AppSettings.navOff.set(off.join(','));
  }

  static bool get isDefault => AppSettings.navOrder.value.isEmpty && AppSettings.navOff.value.isEmpty;

  static void reset() {
    AppSettings.navOrder.set('');
    AppSettings.navOff.set('');
  }
}
