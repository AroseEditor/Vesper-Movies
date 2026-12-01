import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/colors.dart';
import '../../design/icons.dart';
import '../../design/typography.dart';
import '../../design/widgets/focusable_item.dart';
import '../../design/widgets/imdb_badge.dart';
import '../../design/widgets/poster_card.dart';
import '../../models/media.dart';
import '../../shell/input_mode.dart';
import '../../storage/library_controller.dart';
import '../details/details_controller.dart';
import '../details/details_page.dart';

enum _LibraryTab { watchlists, myLists, homeserver, calendar }

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  _LibraryTab _tab = _LibraryTab.watchlists;

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(inputModeProvider);
    final favourites = ref.watch(favouritesProvider);

    return Scaffold(
      backgroundColor: VesperColors.canvas,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(mode.gutter, 20, mode.gutter, 0),
              child: Text('Library', style: VesperType.heroTitle.copyWith(fontSize: 32)),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(mode.gutter, 16, mode.gutter, 0),
              child: Row(
                children: [
                  for (final tab in _LibraryTab.values) ...[
                    _TabPill(
                      label: switch (tab) {
                        _LibraryTab.watchlists => 'Watchlists',
                        _LibraryTab.myLists => 'My lists',
                        _LibraryTab.homeserver => 'Homeserver',
                        _LibraryTab.calendar => 'Calendar',
                      },
                      selected: tab == _tab,
                      onTap: () => setState(() => _tab = tab),
                    ),
                    const SizedBox(width: 10),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),
            Expanded(
              child: switch (_tab) {
                _LibraryTab.watchlists => _WatchlistsTab(mode: mode, favourites: favourites),
                _ => const _ComingSoon(),
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FocusableItem(
      onActivate: onTap,
      borderRadius: 999,
      scaleOnFocus: false,
      semanticLabel: label,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? VesperColors.textPrimary : VesperColors.surfaceRaised,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: VesperType.button.copyWith(
            color: selected ? VesperColors.canvas : VesperColors.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _ComingSoon extends StatelessWidget {
  const _ComingSoon();

  @override
  Widget build(BuildContext context) {
    return const Center(child: Text('Coming soon', style: VesperType.body));
  }
}

class _WatchlistsTab extends StatelessWidget {
  const _WatchlistsTab({required this.mode, required this.favourites});

  final InputMode mode;
  final List<CatalogItem> favourites;

  @override
  Widget build(BuildContext context) {
    if (favourites.isEmpty) {
      return const Center(child: Text('Nothing in your watchlist yet', style: VesperType.body));
    }

    final top = favourites.first;
    final rest = favourites.skip(1).toList();

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!mode.isTouch)
                Padding(
                  padding: EdgeInsets.only(left: mode.gutter, right: 24),
                  child: const SizedBox(
                    width: 160,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('SAVED', style: VesperType.label),
                        SizedBox(height: 10),
                        _SavedListChip(label: 'My watchlist'),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: _SelectedHero(item: top, gutter: mode.gutter),
              ),
            ],
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(mode.gutter, 20, mode.gutter, 110),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 260,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              childAspectRatio: 16 / 12,
            ),
            delegate: SliverChildBuilderDelegate(childCount: rest.length, (context, index) {
              final item = rest[index];
              return _WatchlistTile(
                item: item,
                onOpen: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (context) => DetailsPage(item: item))),
              );
            }),
          ),
        ),
      ],
    );
  }
}

class _SavedListChip extends StatelessWidget {
  const _SavedListChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: VesperColors.surfaceRaised,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: VesperType.button.copyWith(color: VesperColors.textPrimary)),
          ),
          const Icon(VesperIcons.check, size: 16, color: VesperColors.accent),
        ],
      ),
    );
  }
}

class _SelectedHero extends ConsumerWidget {
  const _SelectedHero({required this.item, required this.gutter});

  final CatalogItem item;
  final double gutter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(titleDetailsProvider(item));
    final details = async.value?.details;

    return Padding(
      padding: EdgeInsets.only(right: gutter, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('My watchlist', style: VesperType.meta),
          const SizedBox(height: 6),
          Text(item.title, style: VesperType.sectionTitle.copyWith(fontSize: 26)),
          const SizedBox(height: 8),
          Row(
            children: [
              if (item.year != null) Text(item.year!, style: VesperType.meta),
              if (details?.duration != null) ...[
                const SizedBox(width: 10),
                Text(details!.duration!, style: VesperType.meta),
              ],
              if (item.rating != null) ...[
                const SizedBox(width: 10),
                ImdbBadge(rating: item.rating!.toStringAsFixed(1)),
              ],
            ],
          ),
          if (details?.description != null) ...[
            const SizedBox(height: 10),
            Text(
              details!.description!,
              style: VesperType.body.copyWith(color: VesperColors.textHover),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}

class _WatchlistTile extends StatelessWidget {
  const _WatchlistTile({required this.item, required this.onOpen});

  final CatalogItem item;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: FocusableItem(
            onActivate: onOpen,
            borderRadius: 8,
            semanticLabel: item.title,
            child: PosterArt(item: item, useBackdrop: true, compactFallback: true),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          item.title,
          style: VesperType.cardTitle.copyWith(fontSize: 13.5),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          item.isSeries ? 'TV Series' : 'Movie',
          style: VesperType.meta.copyWith(fontSize: 11.5),
        ),
      ],
    );
  }
}
