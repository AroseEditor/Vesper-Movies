import '../media/download_resolution.dart';
import '../media/media_item.dart';

typedef ArtworkUrlResolver = String? Function(String path);

String artworkStorageKey(String pathOrUrl) {
  final uri = Uri.tryParse(pathOrUrl);
  if (uri == null || !uri.hasQuery) return pathOrUrl;
  final params = Map<String, String>.from(uri.queryParameters)..remove('api_key');
  return uri.replace(queryParameters: params.isEmpty ? null : params).toString();
}

List<DownloadArtworkSpec> buildArtworkSpecs(MediaItem item, ArtworkUrlResolver resolveUrl) {
  final specs = <DownloadArtworkSpec>[];
  void addIfPresent(String? path) {
    if (path == null || path.isEmpty) return;
    final url = resolveUrl(path);
    if (url == null || url.isEmpty) return;
    specs.add(DownloadArtworkSpec(localKey: artworkStorageKey(path), url: url));
  }

  addIfPresent(item.thumbPath);
  addIfPresent(item.clearLogoPath);
  addIfPresent(item.artPath);
  addIfPresent(item.backgroundSquarePath);
  return specs;
}
