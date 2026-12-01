import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/colors.dart';
import '../../design/icons.dart';
import '../../design/motion.dart';
import '../../design/typography.dart';
import '../../design/widgets/action_menu.dart';
import '../../design/widgets/focusable_item.dart';
import '../../design/widgets/hero_billboard.dart';
import '../../design/widgets/media_row.dart';
import '../../design/widgets/shimmer.dart';
import '../../design/widgets/top_ten_row.dart';
import '../../models/media.dart';
import '../../shell/input_mode.dart';
import '../../storage/library_controller.dart';
import '../../storage/library_store.dart';
import '../categories/categories_page.dart';
import '../details/details_controller.dart';
import '../details/details_page.dart';
import 'home_controller.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(inputModeProvider);
    final feed = ref.watch(homeFeedProvider);

    return feed.when(
      loading: () => _HomeSkeleton(mode: mode),
      error: (error, stack) =>
          _HomeError(mode: mode, onRetry: () => ref.read(homeFeedProvider.notifier).refresh()),
      data: (data) => _HomeContent(mode: mode, feed: data),
    );
  }
}

class _HomeContent extends ConsumerWidget {
  const _HomeContent({required this.mode, required this.feed});

  final InputMode mode;
  final HomeFeed feed;

  void _open(BuildContext context, CatalogItem item) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (context) => DetailsPage(item: item)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bottomPad = mode.isTouch ? 108.0 : 40.0;

    final resume = ref.watch(continueWatchingProvider);
    final favourites = ref.watch(favouritesProvider);
    final topTen =
        (feed.shelves.where((s) => s.title == 'Trending Now').firstOrNull?.items ??
                const <CatalogItem>[])
            .take(10)
            .toList();

    return CustomScrollView(
      slivers: [
        if (feed.spotlights.isNotEmpty)
          SliverToBoxAdapter(
            child: _HeroCarousel(feed: feed, mode: mode, onOpen: (item) => _open(context, item)),
          ),
        SliverPadding(
          padding: EdgeInsets.only(top: mode.rowGap, bottom: bottomPad),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (resume.isNotEmpty)
                MediaRow(
                  title: 'Continue Watching',
                  items: [for (final entry in resume) entry.toCatalogItem()],
                  mode: mode,
                  onSelect: (item) => _open(context, item),
                  progressOf: (item) => _progressFor(resume, item),
                  menuOf: (item) => [
                    for (final entry in resume)
                      if (entry.id == item.id.value) ...[
                        MenuAction(
                          icon: VesperIcons.close,
                          label: 'Remove from Continue Watching',
                          onSelected: () => ref.read(libraryProvider.notifier).forget(entry),
                        ),
                        MenuAction(
                          icon: VesperIcons.watched,
                          label: 'Mark as watched',
                          onSelected: () => ref
                              .read(libraryProvider.notifier)
                              .setWatched(
                                item,
                                watched: true,
                                season: entry.season,
                                episode: entry.episode,
                              ),
                        ),
                      ],
                  ],
                ),
              if (resume.isNotEmpty || favourites.isNotEmpty)
                _SuggestedRow(
                  seed: resume.isNotEmpty ? resume.first.toCatalogItem() : favourites.first,
                  mode: mode,
                  onSelect: (item) => _open(context, item),
                  exclude: {
                    for (final entry in resume) entry.id,
                    for (final item in favourites) item.id.value,
                  },
                ),
              if (favourites.isNotEmpty)
                MediaRow(
                  title: 'My List',
                  items: favourites,
                  mode: mode,
                  onSelect: (item) => _open(context, item),
                ),
              TopTenRow(
                title: 'Top 10 Today',
                items: topTen,
                mode: mode,
                onSelect: (item) => _open(context, item),
              ),
              if (ref.read(metadataServiceProvider).hasTmdb)
                _RecentlyAdded(mode: mode, onSelect: (item) => _open(context, item)),
              if (ref.read(metadataServiceProvider).hasTmdb)
                for (var i = 0; i < indianRows().length; i++)
                  _IndianRow(index: i, mode: mode, onSelect: (item) => _open(context, item)),
              for (final shelf in feed.shelves)
                MediaRow(
                  title: shelf.title,
                  items: shelf.items,
                  mode: mode,
                  onSelect: (item) => _open(context, item),
                ),
              for (final row in homeGenreRows)
                _GenreRow(
                  title: row.$1,
                  query: BrowseQuery(type: row.$2, genre: row.$3),
                  mode: mode,
                  onSelect: (item) => _open(context, item),
                ),
            ]),
          ),
        ),
      ],
    );
  }
}

class _HeroCarousel extends StatefulWidget {
  const _HeroCarousel({required this.feed, required this.mode, required this.onOpen});

  final HomeFeed feed;
  final InputMode mode;
  final ValueChanged<CatalogItem> onOpen;

  @override
  State<_HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<_HeroCarousel> {
  static const _interval = Duration(seconds: 7);

  int _index = 0;
  bool _paused = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _restartTimer();
  }

  @override
  void didUpdateWidget(_HeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_index >= widget.feed.spotlights.length) _index = 0;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _restartTimer() {
    _timer?.cancel();
    if (_paused || widget.feed.spotlights.length <= 1) return;
    _timer = Timer(_interval, () {
      if (!mounted) return;
      setState(() => _index = (_index + 1) % widget.feed.spotlights.length);
      _restartTimer();
    });
  }

  void _goTo(int index) {
    setState(() => _index = index);
    _restartTimer();
  }

  void _step(int delta) {
    final count = widget.feed.spotlights.length;
    _goTo((_index + delta + count) % count);
  }

  void _togglePaused() {
    setState(() => _paused = !_paused);
    _restartTimer();
  }

  @override
  Widget build(BuildContext context) {
    final spotlights = widget.feed.spotlights;
    final index = _index < spotlights.length ? _index : 0;
    final item = spotlights[index];
    final key = item.id.toString();

    final hero = AnimatedSwitcher(
      duration: VesperMotion.imageCrossfade,
      child: HeroBillboard(
        key: ValueKey(key),
        item: item,
        mode: widget.mode,
        description: widget.feed.spotlightOverviews[key],
        autofocusPlay: widget.mode.isTv,
        onPlay: () => widget.onOpen(item),
        onInfo: () => widget.onOpen(item),
        onToggleList: () => widget.onOpen(item),
      ),
    );

    return Stack(
      children: [
        widget.mode.isTv
            ? Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: ClipRRect(borderRadius: BorderRadius.circular(18), child: hero),
              )
            : hero,
        if (spotlights.length > 1 && widget.mode.usesPointer) ...[
          Positioned(
            left: 10,
            top: 0,
            bottom: 0,
            child: Center(
              child: _EdgeArrow(icon: VesperIcons.chevronLeft, onTap: () => _step(-1)),
            ),
          ),
          Positioned(
            right: 10,
            top: 0,
            bottom: 0,
            child: Center(
              child: _EdgeArrow(icon: VesperIcons.chevronRight, onTap: () => _step(1)),
            ),
          ),
        ],
        if (spotlights.length > 1)
          Positioned(
            right: widget.mode.gutter,
            bottom: widget.mode.isTouch ? 14 : 20,
            child: _HeroDots(
              count: spotlights.length,
              index: index,
              paused: _paused,
              onTogglePaused: _togglePaused,
              onSelect: _goTo,
            ),
          ),
      ],
    );
  }
}

class _EdgeArrow extends StatelessWidget {
  const _EdgeArrow({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FocusableItem(
      onActivate: onTap,
      borderRadius: 20,
      scaleOnFocus: false,
      semanticLabel: 'Browse',
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: VesperColors.scrim,
          shape: BoxShape.circle,
          border: Border.all(color: VesperColors.divider),
        ),
        child: Icon(icon, size: 22, color: VesperColors.textPrimary),
      ),
    );
  }
}

class _HeroDots extends StatelessWidget {
  const _HeroDots({
    required this.count,
    required this.index,
    required this.paused,
    required this.onTogglePaused,
    required this.onSelect,
  });

  final int count;
  final int index;
  final bool paused;
  final VoidCallback onTogglePaused;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FocusableItem(
          onActivate: onTogglePaused,
          borderRadius: 14,
          scaleOnFocus: false,
          semanticLabel: paused ? 'Resume autoplay' : 'Pause autoplay',
          child: Container(
            width: 28,
            height: 28,
            decoration: const BoxDecoration(color: VesperColors.scrim, shape: BoxShape.circle),
            child: Icon(
              paused ? VesperIcons.play : VesperIcons.pauseCircle,
              size: 16,
              color: VesperColors.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          FocusableItem(
            onActivate: () => onSelect(i),
            borderRadius: 4,
            scaleOnFocus: false,
            semanticLabel: 'Slide ${i + 1}',
            child: AnimatedContainer(
              duration: VesperMotion.fast,
              width: i == index ? 22 : 7,
              height: 4,
              decoration: BoxDecoration(
                color: i == index ? VesperColors.textPrimary : VesperColors.textTertiary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton({required this.mode});

  final InputMode mode;

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: height * (mode.isTouch ? 0.62 : 0.68),
            child: const Stack(
              fit: StackFit.expand,
              children: [
                Shimmer(width: double.infinity, height: double.infinity, borderRadius: 0),
                Center(child: LoadingNote(label: 'Loading your feed')),
              ],
            ),
          ),
          SizedBox(height: mode.rowGap),
          for (var i = 0; i < 2; i++)
            MediaRow(title: ' ', items: const [], mode: mode, loading: true),
        ],
      ),
    );
  }
}

class _HomeError extends StatelessWidget {
  const _HomeError({required this.mode, required this.onRetry});

  final InputMode mode;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: mode.gutter),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(VesperIcons.warning, size: 42, color: VesperColors.textTertiary),
            const SizedBox(height: 14),
            const Text('Nothing loaded', style: VesperType.sectionTitle),
            const SizedBox(height: 6),
            const Text(
              'Check your connection and try again.',
              style: VesperType.body,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            HeroButton(label: 'Retry', icon: VesperIcons.refresh, onTap: onRetry, filled: true),
          ],
        ),
      ),
    );
  }
}

double? _progressFor(List<WatchEntry> entries, CatalogItem item) {
  for (final entry in entries) {
    if (entry.id == item.id.value) return entry.progress;
  }
  return null;
}

const homeGenreRows = <(String, String, String)>[
  ('Action Movies', 'movie', 'Action'),
  ('Comedy Movies', 'movie', 'Comedy'),
  ('Crime Series', 'series', 'Crime'),
  ('Thrillers', 'movie', 'Thriller'),
  ('Sci-Fi and Fantasy', 'movie', 'Sci-Fi'),
  ('Drama Series', 'series', 'Drama'),
  ('Horror', 'movie', 'Horror'),
  ('Romance', 'movie', 'Romance'),
  ('Animation', 'movie', 'Animation'),
  ('Documentaries', 'movie', 'Documentary'),
];

class _SuggestedRow extends ConsumerWidget {
  const _SuggestedRow({
    required this.seed,
    required this.mode,
    required this.onSelect,
    required this.exclude,
  });

  final CatalogItem seed;
  final InputMode mode;
  final void Function(CatalogItem item) onSelect;
  final Set<String> exclude;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final details = ref.watch(titleDetailsProvider(seed));
    return details.when(
      loading: () => const SizedBox.shrink(),
      error: (error, stack) => const SizedBox.shrink(),
      data: (data) {
        final info = data.details;
        final type = info.isSeries ? 'series' : 'movie';
        final genres = [
          for (final genre in info.genres)
            if (browseGenres.contains(genre)) genre,
        ].take(2).toList();
        if (genres.isEmpty) return const SizedBox.shrink();

        final lists = [
          for (final genre in genres)
            ref.watch(browseProvider(BrowseQuery(type: type, genre: genre))),
        ];
        if (lists.every((list) => list.isLoading)) {
          return MediaRow(title: 'Suggested for you', items: const [], mode: mode, loading: true);
        }

        final counts = <String, int>{};
        final byId = <String, CatalogItem>{};
        final order = <String>[];
        for (final list in lists) {
          for (final candidate in list.value ?? const <CatalogItem>[]) {
            final id = candidate.id.value;
            if (id == seed.id.value || exclude.contains(id)) continue;
            if (!byId.containsKey(id)) order.add(id);
            byId[id] = candidate;
            counts[id] = (counts[id] ?? 0) + 1;
          }
        }
        if (order.isEmpty) return const SizedBox.shrink();

        final ranked = [...order]
          ..sort((a, b) {
            final byOverlap = counts[b]!.compareTo(counts[a]!);
            return byOverlap != 0 ? byOverlap : order.indexOf(a).compareTo(order.indexOf(b));
          });

        return MediaRow(
          title: 'Suggested for you',
          items: [for (final id in ranked.take(24)) byId[id]!],
          mode: mode,
          onSelect: onSelect,
        );
      },
    );
  }
}

class _RecentlyAdded extends ConsumerWidget {
  const _RecentlyAdded({required this.mode, required this.onSelect});

  final InputMode mode;
  final void Function(CatalogItem item) onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(recentlyAddedProvider);
    return items.when(
      loading: () => MediaRow(title: 'Recently Added', items: const [], mode: mode, loading: true),
      error: (error, stack) => const SizedBox.shrink(),
      data: (list) => list.isEmpty
          ? const SizedBox.shrink()
          : MediaRow(title: 'Recently Added', items: list, mode: mode, onSelect: onSelect),
    );
  }
}

class _GenreRow extends ConsumerWidget {
  const _GenreRow({
    required this.title,
    required this.query,
    required this.mode,
    required this.onSelect,
  });

  final String title;
  final BrowseQuery query;
  final InputMode mode;
  final void Function(CatalogItem item) onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(browseProvider(query));
    return items.when(
      loading: () => MediaRow(title: title, items: const [], mode: mode, loading: true),
      error: (error, stack) => const SizedBox.shrink(),
      data: (list) => list.isEmpty
          ? const SizedBox.shrink()
          : MediaRow(title: title, items: list, mode: mode, onSelect: onSelect),
    );
  }
}

class _IndianRow extends ConsumerWidget {
  const _IndianRow({required this.index, required this.mode, required this.onSelect});

  final int index;
  final InputMode mode;
  final void Function(CatalogItem item) onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = indianRows()[index].title;
    return ref
        .watch(indianRowProvider(index))
        .when(
          loading: () => MediaRow(title: title, items: const [], mode: mode, loading: true),
          error: (error, stack) => const SizedBox.shrink(),
          data: (items) => items.isEmpty
              ? const SizedBox.shrink()
              : MediaRow(title: title, items: items, mode: mode, onSelect: onSelect),
        );
  }
}
