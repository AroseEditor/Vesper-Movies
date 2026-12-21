import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'iptv_network.dart';

enum HeroStyle {
  immersive('Immersive Cinematic Carousel'),
  compact('Compact Spotlight'),
  minimalist('Minimalist Header');

  final String label;
  const HeroStyle(this.label);
}

enum CardDensity {
  compact('Compact (Dense Grid)'),
  standard('Standard Balanced'),
  cinematic('Cinematic (Large Posters)');

  final String label;
  const CardDensity(this.label);
}

enum PortalCardStyle {
  rich('Rich Card with Badges'),
  compact('Compact Row');

  final String label;
  const PortalCardStyle(this.label);
}

enum PortalBrowserLayout {
  grid('Grid Cards'),
  list('Detailed List with EPG'),
  compactList('Compact Channel List');

  final String label;
  const PortalBrowserLayout(this.label);
}

abstract final class IptvSettings {
  static const _keyEnableSpotlight = 'iptv_enable_spotlight';
  static const _keyHeroStyle = 'iptv_hero_style';
  static const _keyHeroAutoRotate = 'iptv_hero_auto_rotate';
  static const _keyHeroRotateSeconds = 'iptv_hero_rotate_seconds';
  static const _keyCardDensity = 'iptv_card_density';
  static const _keyCardHoverZoom = 'iptv_card_hover_zoom';
  static const _keyShowHdBadge = 'iptv_show_hd_badge';
  static const _keyShowCategoryTag = 'iptv_show_category_tag';
  static const _keyEnableAmbientLights = 'iptv_enable_ambient_lights';
  static const _keyVisibleCategories = 'iptv_visible_categories';

  static const _keyPortalCardStyle = 'iptv_portal_card_style';
  static const _keyShowPortalExpiry = 'iptv_show_portal_expiry';
  static const _keyShowPortalConnections = 'iptv_show_portal_connections';
  static const _keyDefaultPortalTab = 'iptv_default_portal_tab';
  static const _keyDefaultScrapeSource = 'iptv_default_scrape_source';

  static const _keyBrowserLayout = 'iptv_browser_layout';
  static const _keyBrowserGridColumns = 'iptv_browser_grid_columns';
  static const _keyShowStreamLogos = 'iptv_show_stream_logos';
  static const _keyShowEpgSnippet = 'iptv_show_epg_snippet';
  static const _keyShowCategoryCount = 'iptv_show_category_count';
  static const _keySidebarWidth = 'iptv_sidebar_width';

  static const List<String> defaultCategories = [
    'Premier Live Broadcasts',
    'ESPN & College Basketball (NCAA)',
    'US Major Leagues & Sports',
    'Global Football & Soccer',
    'Combat & Martial Arts',
    'Motorsport & Racing',
    'Movies & Premium Networks',
    '24/7 Global News Networks',
    'Arabic & Regional Hub',
    'Discovery & Documentaries',
    'Kids & Family',
    'US Region',
    'UK Region',
    'Canada Region',
    'Bay Area',
    'International Sports',
  ];

  static final ValueNotifier<bool> enableSpotlight = ValueNotifier<bool>(true);
  static final ValueNotifier<HeroStyle> heroStyle =
      ValueNotifier<HeroStyle>(HeroStyle.immersive);
  static final ValueNotifier<bool> heroAutoRotate = ValueNotifier<bool>(true);
  static final ValueNotifier<int> heroRotateSeconds = ValueNotifier<int>(7);
  static final ValueNotifier<CardDensity> cardDensity =
      ValueNotifier<CardDensity>(CardDensity.standard);
  static final ValueNotifier<double> cardHoverZoom = ValueNotifier<double>(1.06);
  static final ValueNotifier<bool> showHdBadge = ValueNotifier<bool>(true);
  static final ValueNotifier<bool> showCategoryTag = ValueNotifier<bool>(true);
  static final ValueNotifier<bool> enableAmbientLights = ValueNotifier<bool>(true);
  static final ValueNotifier<List<String>> visibleCategories =
      ValueNotifier<List<String>>(List.from(defaultCategories));

  static final ValueNotifier<PortalCardStyle> portalCardStyle =
      ValueNotifier<PortalCardStyle>(PortalCardStyle.rich);
  static final ValueNotifier<bool> showPortalExpiry = ValueNotifier<bool>(true);
  static final ValueNotifier<bool> showPortalConnections = ValueNotifier<bool>(true);
  static final ValueNotifier<int> defaultPortalTab = ValueNotifier<int>(0);
  static final ValueNotifier<CatalogSource> defaultScrapeSource =
      ValueNotifier<CatalogSource>(CatalogSource.cloudVault);

  static final ValueNotifier<PortalBrowserLayout> browserLayout =
      ValueNotifier<PortalBrowserLayout>(PortalBrowserLayout.grid);
  static final ValueNotifier<int> browserGridColumns = ValueNotifier<int>(4);
  static final ValueNotifier<bool> showStreamLogos = ValueNotifier<bool>(true);
  static final ValueNotifier<bool> showEpgSnippet = ValueNotifier<bool>(true);
  static final ValueNotifier<bool> showCategoryCount = ValueNotifier<bool>(true);
  static final ValueNotifier<double> sidebarWidth = ValueNotifier<double>(260.0);

  static final ValueNotifier<int> changeNotifier = ValueNotifier<int>(0);

  static Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    enableSpotlight.value = prefs.getBool(_keyEnableSpotlight) ?? true;

    final heroStr = prefs.getString(_keyHeroStyle);
    heroStyle.value = HeroStyle.values.firstWhere(
      (h) => h.name == heroStr,
      orElse: () => HeroStyle.immersive,
    );

    heroAutoRotate.value = prefs.getBool(_keyHeroAutoRotate) ?? true;
    heroRotateSeconds.value = prefs.getInt(_keyHeroRotateSeconds) ?? 7;

    final densityStr = prefs.getString(_keyCardDensity);
    cardDensity.value = CardDensity.values.firstWhere(
      (d) => d.name == densityStr,
      orElse: () => CardDensity.standard,
    );

    cardHoverZoom.value = prefs.getDouble(_keyCardHoverZoom) ?? 1.06;
    showHdBadge.value = prefs.getBool(_keyShowHdBadge) ?? true;
    showCategoryTag.value = prefs.getBool(_keyShowCategoryTag) ?? true;
    enableAmbientLights.value = prefs.getBool(_keyEnableAmbientLights) ?? true;

    final savedCats = prefs.getStringList(_keyVisibleCategories);
    if (savedCats != null && savedCats.isNotEmpty) {
      final merged = List<String>.from(savedCats);
      for (final d in defaultCategories) {
        if (!merged.contains(d)) merged.add(d);
      }
      visibleCategories.value = merged;
    } else {
      visibleCategories.value = List.from(defaultCategories);
    }

    final pStyleStr = prefs.getString(_keyPortalCardStyle);
    portalCardStyle.value = PortalCardStyle.values.firstWhere(
      (s) => s.name == pStyleStr,
      orElse: () => PortalCardStyle.rich,
    );
    showPortalExpiry.value = prefs.getBool(_keyShowPortalExpiry) ?? true;
    showPortalConnections.value = prefs.getBool(_keyShowPortalConnections) ?? true;
    defaultPortalTab.value = prefs.getInt(_keyDefaultPortalTab) ?? 0;

    final scrapeSrcStr = prefs.getString(_keyDefaultScrapeSource);
    defaultScrapeSource.value = CatalogSource.values.firstWhere(
      (s) => s.name == scrapeSrcStr,
      orElse: () => CatalogSource.cloudVault,
    );

    final bLayoutStr = prefs.getString(_keyBrowserLayout);
    browserLayout.value = PortalBrowserLayout.values.firstWhere(
      (l) => l.name == bLayoutStr,
      orElse: () => PortalBrowserLayout.grid,
    );
    browserGridColumns.value = prefs.getInt(_keyBrowserGridColumns) ?? 4;
    showStreamLogos.value = prefs.getBool(_keyShowStreamLogos) ?? true;
    showEpgSnippet.value = prefs.getBool(_keyShowEpgSnippet) ?? true;
    showCategoryCount.value = prefs.getBool(_keyShowCategoryCount) ?? true;
    sidebarWidth.value = prefs.getDouble(_keySidebarWidth) ?? 260.0;
  }

  static Future<void> reload() async {
    await initialize();
    changeNotifier.value++;
  }

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    await initialize();
    return {
      'prefs': {
        'enableSpotlight': enableSpotlight.value,
        'heroStyle': heroStyle.value.name,
        'heroAutoRotate': heroAutoRotate.value,
        'heroRotateSeconds': heroRotateSeconds.value,
        'cardDensity': cardDensity.value.name,
        'cardHoverZoom': cardHoverZoom.value,
        'showHdBadge': showHdBadge.value,
        'showCategoryTag': showCategoryTag.value,
        'enableAmbientLights': enableAmbientLights.value,
        'visibleCategories': List<String>.from(visibleCategories.value),
        'portalCardStyle': portalCardStyle.value.name,
        'showPortalExpiry': showPortalExpiry.value,
        'showPortalConnections': showPortalConnections.value,
        'defaultPortalTab': defaultPortalTab.value,
        'defaultScrapeSource': defaultScrapeSource.value.name,
        'browserLayout': browserLayout.value.name,
        'browserGridColumns': browserGridColumns.value,
        'showStreamLogos': showStreamLogos.value,
        'showEpgSnippet': showEpgSnippet.value,
        'showCategoryCount': showCategoryCount.value,
        'sidebarWidth': sidebarWidth.value,
      },
    };
  }

  static Future<void> syncApply(String k, Map<String, dynamic>? data) async {
    if (k != 'prefs' || data == null) return;
    await initialize();
    final prefs = await SharedPreferences.getInstance();
    if (data['enableSpotlight'] is bool) {
      final v = data['enableSpotlight'] as bool;
      enableSpotlight.value = v;
      await prefs.setBool(_keyEnableSpotlight, v);
    }
    if (data['heroStyle'] is String) {
      final v = HeroStyle.values.firstWhere((e) => e.name == data['heroStyle'], orElse: () => heroStyle.value);
      heroStyle.value = v;
      await prefs.setString(_keyHeroStyle, v.name);
    }
    if (data['heroAutoRotate'] is bool) {
      final v = data['heroAutoRotate'] as bool;
      heroAutoRotate.value = v;
      await prefs.setBool(_keyHeroAutoRotate, v);
    }
    if (data['heroRotateSeconds'] is num) {
      final v = (data['heroRotateSeconds'] as num).toInt().clamp(2, 60);
      heroRotateSeconds.value = v;
      await prefs.setInt(_keyHeroRotateSeconds, v);
    }
    if (data['cardDensity'] is String) {
      final v = CardDensity.values.firstWhere((e) => e.name == data['cardDensity'], orElse: () => cardDensity.value);
      cardDensity.value = v;
      await prefs.setString(_keyCardDensity, v.name);
    }
    if (data['cardHoverZoom'] is num) {
      final v = (data['cardHoverZoom'] as num).toDouble().clamp(1.0, 1.3);
      cardHoverZoom.value = v;
      await prefs.setDouble(_keyCardHoverZoom, v);
    }
    if (data['showHdBadge'] is bool) {
      final v = data['showHdBadge'] as bool;
      showHdBadge.value = v;
      await prefs.setBool(_keyShowHdBadge, v);
    }
    if (data['showCategoryTag'] is bool) {
      final v = data['showCategoryTag'] as bool;
      showCategoryTag.value = v;
      await prefs.setBool(_keyShowCategoryTag, v);
    }
    if (data['enableAmbientLights'] is bool) {
      final v = data['enableAmbientLights'] as bool;
      enableAmbientLights.value = v;
      await prefs.setBool(_keyEnableAmbientLights, v);
    }
    if (data['visibleCategories'] is List) {
      final v = (data['visibleCategories'] as List).map((e) => '$e').where((e) => e.isNotEmpty).toList();
      if (v.isNotEmpty) {
        visibleCategories.value = v;
        await prefs.setStringList(_keyVisibleCategories, v);
      }
    }
    if (data['portalCardStyle'] is String) {
      final v = PortalCardStyle.values.firstWhere((e) => e.name == data['portalCardStyle'], orElse: () => portalCardStyle.value);
      portalCardStyle.value = v;
      await prefs.setString(_keyPortalCardStyle, v.name);
    }
    if (data['showPortalExpiry'] is bool) {
      final v = data['showPortalExpiry'] as bool;
      showPortalExpiry.value = v;
      await prefs.setBool(_keyShowPortalExpiry, v);
    }
    if (data['showPortalConnections'] is bool) {
      final v = data['showPortalConnections'] as bool;
      showPortalConnections.value = v;
      await prefs.setBool(_keyShowPortalConnections, v);
    }
    if (data['defaultPortalTab'] is num) {
      final v = (data['defaultPortalTab'] as num).toInt().clamp(0, 10);
      defaultPortalTab.value = v;
      await prefs.setInt(_keyDefaultPortalTab, v);
    }
    if (data['defaultScrapeSource'] is String) {
      final v = CatalogSource.values.firstWhere((e) => e.name == data['defaultScrapeSource'], orElse: () => defaultScrapeSource.value);
      defaultScrapeSource.value = v;
      await prefs.setString(_keyDefaultScrapeSource, v.name);
    }
    if (data['browserLayout'] is String) {
      final v = PortalBrowserLayout.values.firstWhere((e) => e.name == data['browserLayout'], orElse: () => browserLayout.value);
      browserLayout.value = v;
      await prefs.setString(_keyBrowserLayout, v.name);
    }
    if (data['browserGridColumns'] is num) {
      final v = (data['browserGridColumns'] as num).toInt().clamp(1, 10);
      browserGridColumns.value = v;
      await prefs.setInt(_keyBrowserGridColumns, v);
    }
    if (data['showStreamLogos'] is bool) {
      final v = data['showStreamLogos'] as bool;
      showStreamLogos.value = v;
      await prefs.setBool(_keyShowStreamLogos, v);
    }
    if (data['showEpgSnippet'] is bool) {
      final v = data['showEpgSnippet'] as bool;
      showEpgSnippet.value = v;
      await prefs.setBool(_keyShowEpgSnippet, v);
    }
    if (data['showCategoryCount'] is bool) {
      final v = data['showCategoryCount'] as bool;
      showCategoryCount.value = v;
      await prefs.setBool(_keyShowCategoryCount, v);
    }
    if (data['sidebarWidth'] is num) {
      final v = (data['sidebarWidth'] as num).toDouble().clamp(180.0, 520.0);
      sidebarWidth.value = v;
      await prefs.setDouble(_keySidebarWidth, v);
    }
    changeNotifier.value++;
  }

  static Future<void> setEnableSpotlight(bool val) async {
    enableSpotlight.value = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyEnableSpotlight, val);
    changeNotifier.value++;
  }

  static Future<void> setHeroStyle(HeroStyle style) async {
    heroStyle.value = style;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyHeroStyle, style.name);
    changeNotifier.value++;
  }

  static Future<void> setHeroAutoRotate(bool val) async {
    heroAutoRotate.value = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyHeroAutoRotate, val);
    changeNotifier.value++;
  }

  static Future<void> setHeroRotateSeconds(int seconds) async {
    heroRotateSeconds.value = seconds;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyHeroRotateSeconds, seconds);
    changeNotifier.value++;
  }

  static Future<void> setCardDensity(CardDensity density) async {
    cardDensity.value = density;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyCardDensity, density.name);
    changeNotifier.value++;
  }

  static Future<void> setCardHoverZoom(double zoom) async {
    cardHoverZoom.value = zoom;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyCardHoverZoom, zoom);
    changeNotifier.value++;
  }

  static Future<void> setShowHdBadge(bool val) async {
    showHdBadge.value = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShowHdBadge, val);
    changeNotifier.value++;
  }

  static Future<void> setShowCategoryTag(bool val) async {
    showCategoryTag.value = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShowCategoryTag, val);
    changeNotifier.value++;
  }

  static Future<void> setEnableAmbientLights(bool val) async {
    enableAmbientLights.value = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyEnableAmbientLights, val);
    changeNotifier.value++;
  }

  static Future<void> toggleCategoryVisibility(String category) async {
    final list = List<String>.from(visibleCategories.value);
    if (list.contains(category)) {
      if (list.length > 1) {
        list.remove(category);
      }
    } else {
      list.add(category);
    }
    visibleCategories.value = list;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyVisibleCategories, list);
    changeNotifier.value++;
  }

  static Future<void> reorderCategories(int oldIndex, int newIndex) async {
    final list = List<String>.from(visibleCategories.value);
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    visibleCategories.value = list;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyVisibleCategories, list);
    changeNotifier.value++;
  }

  static Future<void> resetCategories() async {
    visibleCategories.value = List.from(defaultCategories);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_keyVisibleCategories, defaultCategories);
    changeNotifier.value++;
  }


  static Future<void> setPortalCardStyle(PortalCardStyle style) async {
    portalCardStyle.value = style;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPortalCardStyle, style.name);
    changeNotifier.value++;
  }

  static Future<void> setShowPortalExpiry(bool val) async {
    showPortalExpiry.value = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShowPortalExpiry, val);
    changeNotifier.value++;
  }

  static Future<void> setShowPortalConnections(bool val) async {
    showPortalConnections.value = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShowPortalConnections, val);
    changeNotifier.value++;
  }

  static Future<void> setDefaultPortalTab(int tabIndex) async {
    defaultPortalTab.value = tabIndex;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyDefaultPortalTab, tabIndex);
    changeNotifier.value++;
  }

  static Future<void> setDefaultScrapeSource(CatalogSource source) async {
    defaultScrapeSource.value = source;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyDefaultScrapeSource, source.name);
    changeNotifier.value++;
  }


  static Future<void> setBrowserLayout(PortalBrowserLayout layout) async {
    browserLayout.value = layout;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyBrowserLayout, layout.name);
    changeNotifier.value++;
  }

  static Future<void> setBrowserGridColumns(int cols) async {
    browserGridColumns.value = cols;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyBrowserGridColumns, cols);
    changeNotifier.value++;
  }

  static Future<void> setShowStreamLogos(bool val) async {
    showStreamLogos.value = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShowStreamLogos, val);
    changeNotifier.value++;
  }

  static Future<void> setShowEpgSnippet(bool val) async {
    showEpgSnippet.value = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShowEpgSnippet, val);
    changeNotifier.value++;
  }

  static Future<void> setShowCategoryCount(bool val) async {
    showCategoryCount.value = val;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShowCategoryCount, val);
    changeNotifier.value++;
  }

  static Future<void> setSidebarWidth(double width) async {
    sidebarWidth.value = width;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keySidebarWidth, width);
    changeNotifier.value++;
  }
}
