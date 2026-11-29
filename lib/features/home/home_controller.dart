import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../metadata/metadata_service.dart';
import '../../metadata/metadata_source.dart';
import '../../models/media.dart';

final metadataServiceProvider = Provider<MetadataService>((ref) => MetadataService());

const _shelfTimeout = Duration(seconds: 25);
const _spotlightTimeout = Duration(seconds: 15);

class HomeShelf {
  const HomeShelf({required this.title, required this.items});

  final String title;
  final List<CatalogItem> items;
}

class HomeFeed {
  const HomeFeed({
    this.spotlights = const [],
    this.shelves = const [],
    this.spotlightOverviews = const {},
    this.spotlightPending = const {},
  });

  final List<CatalogItem> spotlights;
  final Map<String, String> spotlightOverviews;
  final Map<String, bool> spotlightPending;
  final List<HomeShelf> shelves;

  bool get isEmpty => shelves.isEmpty;

  HomeFeed copyWith({
    List<CatalogItem>? spotlights,
    Map<String, String>? spotlightOverviews,
    Map<String, bool>? spotlightPending,
  }) {
    return HomeFeed(
      spotlights: spotlights ?? this.spotlights,
      spotlightOverviews: spotlightOverviews ?? this.spotlightOverviews,
      shelves: shelves,
      spotlightPending: spotlightPending ?? this.spotlightPending,
    );
  }

  static const empty = HomeFeed();
}

class HomeFeedNotifier extends AsyncNotifier<HomeFeed> {
  CancelToken? _cancel;

  @override
  Future<HomeFeed> build() {
    ref.keepAlive();
    ref.onDispose(() => _cancel?.cancel());
    return _load();
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(_load);
  }

  Future<HomeFeed> _load() async {
    _cancel?.cancel();
    final cancel = CancelToken();
    _cancel = cancel;

    final metadata = ref.read(metadataServiceProvider);

    final results = await Future.wait([
      for (final shelf in CatalogShelf.values)
        metadata
            .shelf(shelf, cancel: cancel)
            .timeout(_shelfTimeout, onTimeout: () => const <CatalogItem>[])
            .catchError((_) => const <CatalogItem>[]),
    ]);

    final shelves = <HomeShelf>[];
    for (var i = 0; i < CatalogShelf.values.length; i++) {
      if (results[i].isEmpty) continue;
      shelves.add(HomeShelf(title: CatalogShelf.values[i].title, items: results[i]));
    }

    if (shelves.isEmpty) return HomeFeed.empty;

    final spotlights = _pickSpotlights(shelves);
    final feed = HomeFeed(
      spotlights: spotlights,
      shelves: shelves,
      spotlightPending: {for (final item in spotlights) item.id.toString(): true},
    );

    if (spotlights.isNotEmpty) {
      unawaited(_fillSpotlights(metadata, spotlights, cancel));
    }
    return feed;
  }

  Future<void> _fillSpotlights(
    MetadataService metadata,
    List<CatalogItem> spotlights,
    CancelToken cancel,
  ) async {
    await Future.wait([for (final item in spotlights) _fillSpotlight(metadata, item, cancel)]);
  }

  Future<void> _fillSpotlight(
    MetadataService metadata,
    CatalogItem spotlight,
    CancelToken cancel,
  ) async {
    final key = spotlight.id.toString();
    try {
      final enriched = await metadata
          .enrich(spotlight, cancel: cancel)
          .timeout(_spotlightTimeout, onTimeout: () => spotlight);

      final described = await metadata
          .describe(
            MediaDetails(
              id: enriched.id,
              title: enriched.title,
              mediaType: enriched.mediaType,
              year: enriched.year,
              posterUrl: enriched.posterUrl,
              backdropUrl: enriched.backdropUrl,
              logoUrl: enriched.logoUrl,
            ),
            cancel: cancel,
          )
          .timeout(_spotlightTimeout, onTimeout: () => MediaDetails.of(enriched));

      final current = state.value;
      if (current == null || cancel.isCancelled) return;

      final filled = enriched.copyWith(
        backdropUrl: described.backdropUrl,
        logoUrl: described.logoUrl,
      );
      state = AsyncValue.data(
        current.copyWith(
          spotlights: [
            for (final item in current.spotlights)
              if (item.id.toString() == key) filled else item,
          ],
          spotlightOverviews: {...current.spotlightOverviews, key: described.description ?? ''},
          spotlightPending: {...current.spotlightPending, key: false},
        ),
      );
    } on Object {
      final current = state.value;
      if (current != null) {
        state = AsyncValue.data(
          current.copyWith(spotlightPending: {...current.spotlightPending, key: false}),
        );
      }
    }
  }

  List<CatalogItem> _pickSpotlights(List<HomeShelf> shelves) {
    final seen = <String>{};
    final picks = <CatalogItem>[];
    for (final shelf in shelves) {
      for (final item in shelf.items) {
        if (item.posterUrl == null) continue;
        if (!seen.add(item.id.toString())) continue;
        picks.add(item);
        if (picks.length >= 5) return picks;
      }
    }
    if (picks.isEmpty && shelves.first.items.isNotEmpty) picks.add(shelves.first.items.first);
    return picks;
  }
}

final homeFeedProvider = AsyncNotifierProvider<HomeFeedNotifier, HomeFeed>(HomeFeedNotifier.new);

class IndianRow {
  const IndianRow(this.title, this.type, this.params);

  final String title;
  final String type;
  final Map<String, dynamic> params;
}

String _today() => DateTime.now().toIso8601String().substring(0, 10);

List<IndianRow> indianRows() {
  final today = _today();
  Map<String, dynamic> movies(String language) => {
    'with_original_language': language,
    'sort_by': 'primary_release_date.desc',
    'primary_release_date.lte': today,
    'vote_count.gte': '2',
    'include_adult': 'false',
  };
  return [
    IndianRow('Latest Bollywood', 'movie', movies('hi')),
    IndianRow('Latest Indian Shows', 'tv', {
      'with_origin_country': 'IN',
      'sort_by': 'first_air_date.desc',
      'first_air_date.lte': today,
      'vote_count.gte': '1',
    }),
    IndianRow('Latest Tamil', 'movie', movies('ta')),
    IndianRow('Latest Telugu', 'movie', movies('te')),
    IndianRow('Latest Malayalam', 'movie', movies('ml')),
    const IndianRow('Popular Indian Shows', 'tv', {
      'with_origin_country': 'IN',
      'sort_by': 'popularity.desc',
    }),
  ];
}

final indianRowProvider = FutureProvider.family<List<CatalogItem>, int>((ref, index) async {
  final rows = indianRows();
  if (index < 0 || index >= rows.length) return const [];
  final row = rows[index];
  return ref.read(metadataServiceProvider).discover(row.type, row.params);
});

final recentlyAddedProvider = FutureProvider.autoDispose<List<CatalogItem>>((ref) async {
  final metadata = ref.read(metadataServiceProvider);
  if (!metadata.hasTmdb) return const [];

  final today = _today();
  final results = await Future.wait([
    metadata.discover('movie', {
      'sort_by': 'primary_release_date.desc',
      'primary_release_date.lte': today,
      'vote_count.gte': '10',
    }),
    metadata.discover('tv', {
      'sort_by': 'first_air_date.desc',
      'first_air_date.lte': today,
      'vote_count.gte': '5',
    }),
  ]);
  return [for (final list in results) ...list.take(15)];
});
