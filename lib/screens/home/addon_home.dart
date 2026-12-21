import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../core/tv_theme.dart' show tvLook;
import '../../data/app_settings.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/catalog/unreleased.dart';
import '../../data/sources/addons.dart';
import '../../dpad/dpad_reveal.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/tv.dart' show TvCard;
import '../profile/profile_page.dart';
import 'home_look.dart' show CardShape;

bool afterBuild(VoidCallback then) {
  if (SchedulerBinding.instance.schedulerPhase != SchedulerPhase.persistentCallbacks) return false;
  WidgetsBinding.instance.addPostFrameCallback((_) => then());
  return true;
}

abstract final class AddonHome {
  static const rows = 5;

  static bool isAllowedOnHome(Addon addon, [AddonCatalog? catalog]) {
    if (AppSettings.showAdultHomeCatalogs.value) return true;
    if (addon.isAdult) return false;
    if (catalog != null && catalog.isAdult) return false;
    return true;
  }

  static (List<CatalogRef>, List<CatalogRef>) split(Addon a) {
    if (!isAllowedOnHome(a)) {
      return const ([], []);
    }
    final board = [for (final c in a.catalogs) if (c.board && a.catalogOn(c) && isAllowedOnHome(a, c)) CatalogRef(a, c)];
    final more = [for (final c in a.catalogs) if (!c.board && c.browsable && a.catalogOn(c) && isAllowedOnHome(a, c)) CatalogRef(a, c)];
    return (board.take(rows).toList(), [...board.skip(rows), ...more]);
  }

  static Future<List<Media>> hero() async {
    final refs = [for (final r in MetaAddons.catalogs) if (r.catalog.board && isAllowedOnHome(r.addon, r.catalog)) r].take(3);
    var art = <Media>[];
    Object? error;
    for (final r in refs) {
      try {
        art = [...art, ...Unreleased.browsing(await MetaAddons.page(r.addon, r.catalog)).where((m) => m.backdropPath != null && !art.any((x) => x.key == m.key))];
        if (art.length >= 8) break;
      } catch (e) {
        error = e;
      }
    }
    if (art.isEmpty && error != null) throw error;
    return art;
  }

  static CatalogRef? get genreSource => [
    for (final r in MetaAddons.catalogs)
      if (r.catalog.board && r.catalog.genres.isNotEmpty && isAllowedOnHome(r.addon, r.catalog)) r,
  ].firstOrNull;
}

class CatalogTitle extends StatelessWidget {
  const CatalogTitle({super.key, required this.ref});
  final CatalogRef ref;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Flexible(child: Text(ref.title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis)),
      const SizedBox(width: 10),
      Text(
        ref.addon.name,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, letterSpacing: 0, color: VesperColors.textFaint),
      ),
    ],
  );
}

class _SeeAll {
  const _SeeAll();
}

(double, double) cardSize(String shape, double posterWidth) => switch (shape) {
  'landscape' => (posterWidth * 1.85, posterWidth * 1.85 * 9 / 16),
  'square' => (posterWidth * 1.15, posterWidth * 1.15),
  _ => (posterWidth, posterWidth * 1.5),
};

class CatalogShelf extends StatefulWidget {
  const CatalogShelf({super.key, required this.ref, required this.posterWidth, this.look = const ShelfLook()});
  final CatalogRef ref;
  final double posterWidth;

  final ShelfLook look;

  @override
  State<CatalogShelf> createState() => _CatalogShelfState();
}

class ShelfLook {
  const ShelfLook({this.shape = CardShape.poster, this.landscapeWidth = 0, this.logos = true, this.names = false, this.standIns = false});
  final CardShape shape;
  final double landscapeWidth;
  final bool logos;
  final bool names;
  final bool standIns;
}

class _CatalogShelfState extends State<CatalogShelf> {
  late String _shape = MetaAddons.shapeOf(widget.ref);

  @override
  Widget build(BuildContext context) {
    final ref = widget.ref;
    final look = widget.look;
    final wide = look.shape == CardShape.backdrop && _shape == 'poster' && look.landscapeWidth > 0;
    var (w, h) = wide ? (look.landscapeWidth, look.landscapeWidth * 9 / 16) : cardSize(_shape, widget.posterWidth);
    final tv = tvLook;
    final named = look.names && !wide && !tv;
    if (named) h += CardName.height;
    final textH = tv ? TvCard.textHeight(context, subtitle: wide) : 0.0;
    h += textH;
    return Shelf<Object>(
      title: ref.title,
      titleWidget: CatalogTitle(ref: ref),
      hideOnError: true,
      load: () async {
        final l = Unreleased.browsing(await MetaAddons.page(ref.addon, ref.catalog));
        final shape = MetaAddons.shapeOf(ref);
        if (shape != _shape) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _shape = shape);
          });
        }
        return l.isEmpty ? const <Object>[] : <Object>[...l.take(19), const _SeeAll()];
      },
      itemWidth: w,
      itemHeight: h,
      itemBuilder: (_, item, _) => switch (item) {
        final Media m when wide => LandscapeCard(media: m, logo: look.logos, standIns: look.standIns),
        final Media m => PosterCard(media: m, heroTag: 'home/${ref.key}/${m.key}', named: named),
        _ when named || textH > 0 => Column(children: [
          Expanded(child: _SeeAllCard(onTap: () => openCatalog(context, ref))),
          SizedBox(height: named ? CardName.height : textH),
        ]),
        _ => _SeeAllCard(onTap: () => openCatalog(context, ref)),
      },
    );
  }
}

class _SeeAllCard extends StatelessWidget {
  const _SeeAllCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlineCard(
    label: 'See all',
    onTap: onTap,
    builder: (hovered) => ColoredBox(
      color: hovered ? VesperColors.surfaceHi : const Color(0xFF0D0D0F),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.arrow_forward_rounded, size: 26, color: hovered ? VesperColors.text : VesperColors.textDim),
          const SizedBox(height: 8),
          Text('See all', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: hovered ? VesperColors.text : VesperColors.textDim)),
        ],
      ),
    ),
  );
}

class AddonSection extends StatelessWidget {
  const AddonSection({super.key, required this.addon, required this.posterWidth, this.looks = const [], this.collections = true});
  final Addon addon;
  final double posterWidth;

  final List<ShelfLook> looks;

  final bool collections;

  List<Widget> pieces(BuildContext context) {
    final (rows, more) = AddonHome.split(addon);
    final cards = collections ? more.take(FanGrid.columns(context) * 2) : const <CatalogRef>[];
    return [
      for (var i = 0; i < rows.length; i++)
        CatalogShelf(
          key: ValueKey('catalog/${rows[i].key}'),
          ref: rows[i],
          posterWidth: posterWidth,
          look: i < looks.length ? looks[i] : const ShelfLook(),
        ),
      if (cards.isNotEmpty)
        FanGrid(
          key: ValueKey('collections/${addon.manifestUrl}'),
          title: 'More from ${addon.name}',
          tiles: [for (final r in cards) CollectionTile(key: ValueKey(r.key), ref: r)],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: pieces(context));
}

class CollectionTile extends StatelessWidget {
  const CollectionTile({super.key, required this.ref});
  final CatalogRef ref;

  String? get _genre => ref.catalog.genreRequired ? ref.catalog.genres.firstOrNull : null;

  @override
  Widget build(BuildContext context) => FanTile(
    label: _genre == null ? ref.title : '${ref.title} · $_genre',
    load: () => MetaAddons.page(ref.addon, ref.catalog, genre: _genre),
    onTap: () => openCatalog(context, ref, genre: _genre),
  );
}

class AddonGenreGrid extends StatelessWidget {
  const AddonGenreGrid({super.key});

  @override
  Widget build(BuildContext context) {
    final ref = AddonHome.genreSource;
    if (ref == null) return const SizedBox.shrink();
    final genres = ref.catalog.genres.take(FanGrid.columns(context) * 2);
    return FanGrid(
      key: ValueKey('genres/${ref.key}'),
      title: 'Explore genres',
      tiles: [
        for (final g in genres)
          FanTile(
            key: ValueKey('${ref.key}/$g'),
            label: g,
            load: () => MetaAddons.page(ref.addon, ref.catalog, genre: g),
            onTap: () => openCatalog(context, ref, genre: g),
          ),
      ],
    );
  }
}

class NoMetadata extends StatelessWidget {
  const NoMetadata({super.key, this.compact = false, this.message = 'TMDB is off and no metadata addon is on. Turn one on in Settings > Sources > Addons.'});
  final bool compact;
  final String message;

  @override
  Widget build(BuildContext context) => DpadRevealBlock(
    child: Padding(
      padding: EdgeInsets.fromLTRB(Layout.inset(context), compact ? 20 : 60, Layout.isPhone(context) ? 16 : 40, compact ? 20 : 60),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: .05)),
            child: Icon(Icons.extension_outlined, size: 28, color: VesperColors.textDim),
          ),
          const SizedBox(height: 16),
          const Text('Nothing to browse', textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: VesperColors.textDim, fontSize: 13),
          ),
          const SizedBox(height: 18),
          Pressable(
            onTap: () => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ProfilePage(addons: true)))),
            builder: (context, hovered, _) => AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                color: hovered ? Colors.white : const Color(0xFFF1F1F5),
              ),
              child: const Text('Open Addons', style: TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 13)),
            ),
          ),
        ],
      ),
    ),
  );
}
