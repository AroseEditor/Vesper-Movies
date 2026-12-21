import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/catalog/discover.dart';
import 'package:vyse_tv/data/catalog/meta_addons.dart';
import 'package:vyse_tv/data/sources/addons.dart';
import 'package:vyse_tv/screens/discover/discover_page.dart';
import 'package:vyse_tv/widgets/section_chrome.dart' show VesperSearchField;

void main() {
  test('DiscoverCatalogGroup collapses multi-feed extensions and ranks sort feeds', () {
    const hstreamAddon = Addon(
      manifestUrl: 'https://example.com/hstream/repo.json',
      id: 'plugins.hstream',
      name: 'HStream Extension',
      streams: true,
      plugins: true,
      meta: true,
    );
    const hmAddon = Addon(
      manifestUrl: 'https://example.com/hm/repo.json',
      id: 'plugins.hm',
      name: 'HentaiMama Extension',
      streams: true,
      plugins: true,
      meta: true,
    );
    const mixedAddon = Addon(
      manifestUrl: 'https://example.com/mixed/repo.json',
      id: 'plugins.mixed',
      name: 'CineRepo',
      streams: true,
      plugins: true,
      meta: true,
    );

    final refs = [
      const CatalogRef(
        hstreamAddon,
        AddonCatalog(type: 'series', id: 'hstream/recent', name: 'HStream · Recently Uploaded', genres: ['4K', 'Comedy']),
      ),
      const CatalogRef(
        hstreamAddon,
        AddonCatalog(type: 'series', id: 'hstream/popular', name: 'HStream · Popular', genres: ['3D', '4K', 'Comedy']),
      ),
      const CatalogRef(
        hmAddon,
        AddonCatalog(type: 'series', id: 'hm/uncensored', name: 'HentaiMama · Uncensored'),
      ),
      const CatalogRef(
        hmAddon,
        AddonCatalog(type: 'series', id: 'hm/latest', name: 'HentaiMama · Latest'),
      ),
      const CatalogRef(
        mixedAddon,
        AddonCatalog(type: 'movie', id: 'kiss/pop_m', name: 'KissAsian · Popular'),
      ),
      const CatalogRef(
        mixedAddon,
        AddonCatalog(type: 'series', id: 'kiss/pop_s', name: 'KissAsian · Popular'),
      ),
    ];

    final groups = DiscoverCatalogGroup.group(refs);
    expect(groups.map((g) => g.label), equals(['HStream', 'HentaiMama', 'KissAsian']));

    expect(groups[0].feeds.map((f) => f.label), equals(['Popular', 'Recently Uploaded']));
    expect(groups[0].defaultCatalog.catalog.id, equals('hstream/popular'));
    expect(groups[0].note, isNull);

    expect(groups[1].feeds.map((f) => f.label), equals(['Latest', 'Uncensored']));

    expect(groups[2].feeds.map((f) => f.label), equals(['Popular · Movies', 'Popular · Series']));
    expect(groups[2].note, equals('CineRepo'));
  });

  testWidgets('Discover shows one pill per extension, feeds in sort bar, and genres inside Filters', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final prevAddons = Addons.list.value;
    addTearDown(() {
      Addons.list.value = prevAddons;
    });

    const extAddon = Addon(
      manifestUrl: 'https://example.com/ext/repo.json',
      id: 'plugins.ext',
      name: 'Demo Extension',
      streams: true,
      plugins: true,
      meta: true,
      catalogs: [
        AddonCatalog(type: 'series', id: 'demo/popular', name: 'Demo · Popular', genres: ['Action', 'Comedy']),
        AddonCatalog(type: 'series', id: 'demo/recent', name: 'Demo · Recently Uploaded', genres: ['Action', 'Drama']),
      ],
    );

    Addons.list.value = [
      Addon.tmdb.copyWith(enabled: false),
      extAddon,
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverPage(
            catalog: CatalogRef(extAddon, extAddon.catalogs.first),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Popular'), findsOneWidget);
    expect(find.text('Recently Uploaded'), findsOneWidget);
    expect(find.text('Filters'), findsOneWidget);
    expect(find.text('Comedy'), findsNothing);

    await tester.tap(find.text('Filters'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Feed'), findsOneWidget);
    expect(find.text('Genres'), findsOneWidget);
    expect(find.text('Action'), findsOneWidget);
    expect(find.text('Comedy'), findsOneWidget);

    await tester.tap(find.text('Comedy'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('1'), findsOneWidget);
    expect(find.text('Comedy'), findsWidgets);
  });

  testWidgets('Discover, Movies, TV Shows, Shorts, and Top Rated each render an independent tab search field', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const shortsAddon = Addon(
      manifestUrl: 'https://example.com/shorts/repo.json',
      id: 'plugins.shorts',
      name: 'Shorts Extension',
      streams: true,
      plugins: true,
      meta: true,
      catalogs: [
        AddonCatalog(type: 'shorts', id: 'shorts/trending', name: 'Trending Shorts', search: true),
      ],
    );
    Addons.list.value = [
      Addon.tmdb.copyWith(enabled: true),
      shortsAddon,
    ];

    for (final tab in [
      (title: 'Discover', query: const DiscoverQuery(), catalog: null as CatalogRef?),
      (title: 'Movies', query: const DiscoverQuery(type: MediaType.movie), catalog: null as CatalogRef?),
      (title: 'TV Shows', query: const DiscoverQuery(type: MediaType.tv), catalog: null as CatalogRef?),
      (title: 'Shorts', query: const DiscoverQuery(type: MediaType.shorts), catalog: CatalogRef(shortsAddon, shortsAddon.catalogs.first)),
      (title: 'Top Rated', query: const DiscoverQuery(sort: SortBy.topRated), catalog: null as CatalogRef?),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiscoverPage(
              key: ValueKey(tab.title),
              title: tab.title,
              initial: tab.query,
              catalog: tab.catalog,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(VesperSearchField), findsOneWidget, reason: '${tab.title} must expose its own search box');

      await tester.enterText(find.byType(TextField), 'heavens');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(find.text('heavens'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
    }
  });
}
