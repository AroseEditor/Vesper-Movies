import 'media_item.dart';

enum DiscographyGroupKind { albums, singlesAndEps, live, compilations }

class ArtistDiscographyGroup {
  final DiscographyGroupKind kind;
  final List<MediaItem> items;

  const ArtistDiscographyGroup({required this.kind, required this.items});
}

List<ArtistDiscographyGroup> buildArtistDiscographyGroups(
  List<MediaItem> albums,
  DiscographyGroupKind Function(MediaItem album) kindOf,
) {
  final buckets = {for (final kind in DiscographyGroupKind.values) kind: <MediaItem>[]};
  for (final album in albums) {
    buckets[kindOf(album)]!.add(album);
  }
  return [
    for (final kind in DiscographyGroupKind.values)
      if (buckets[kind]!.isNotEmpty) ArtistDiscographyGroup(kind: kind, items: buckets[kind]!),
  ];
}
