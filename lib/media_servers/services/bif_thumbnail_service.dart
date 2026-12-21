import 'dart:typed_data';

import 'scrub_preview_source.dart';
import '../../core/logs/app_logger.dart';
import '../../core/platform/platform_detector.dart';

typedef BifEntry = ({int timestampMs, Uint8List imageBytes});

List<BifEntry> _parseBifBytes(Uint8List bytes) {
  if (bytes.length < 64) return [];

  final data = ByteData.sublistView(bytes);

  const magic = [0x89, 0x42, 0x49, 0x46, 0x0D, 0x0A, 0x1A, 0x0A];
  for (var i = 0; i < magic.length; i++) {
    if (bytes[i] != magic[i]) return [];
  }

  final imageCount = data.getUint32(12, Endian.little);
  var timestampMultiplier = data.getUint32(16, Endian.little);
  if (timestampMultiplier == 0) timestampMultiplier = 1000;

  final indexTableSize = (imageCount + 1) * 8;
  if (bytes.length < 64 + indexTableSize) return [];

  final entries = <BifEntry>[];
  for (var i = 0; i < imageCount; i++) {
    final entryOffset = 64 + i * 8;
    final timestamp = data.getUint32(entryOffset, Endian.little);
    final imgOffset = data.getUint32(entryOffset + 4, Endian.little);

    final nextEntryOffset = 64 + (i + 1) * 8;
    final nextImgOffset = data.getUint32(nextEntryOffset + 4, Endian.little);

    if (nextImgOffset <= imgOffset || nextImgOffset > bytes.length) continue;

    entries.add((
      timestampMs: timestamp * timestampMultiplier,
      imageBytes: Uint8List.sublistView(bytes, imgOffset, nextImgOffset),
    ));
  }

  return entries;
}

class BifThumbnailService implements ScrubPreviewSource {
  List<BifEntry>? _entries;

  double? _aspectRatio;

  static int get _maxFileBytes => PlatformDetector.isDesktopOS() ? 200 * 1024 * 1024 : 50 * 1024 * 1024;

  Future<void> load(Future<Uint8List?> Function(int maxBytes) fetchBytes, {double? aspectRatio}) async {
    _aspectRatio = aspectRatio;
    _entries = null;
    try {
      final bytes = await fetchBytes(_maxFileBytes);
      if (bytes == null || bytes.isEmpty) return;
      _entries = _parseBifBytes(bytes);
    } catch (e) {
      appLogger.w('BIF download/parse failed', error: e);
    }
  }

  @override
  bool get isAvailable => _entries != null && _entries!.isNotEmpty;

  @override
  ScrubFrame? getFrame(Duration time) {
    final bytes = getThumbnail(time);
    if (bytes == null) return null;
    return BytesScrubFrame(bytes, aspectRatio: _aspectRatio ?? 16 / 9);
  }

  Uint8List? getThumbnail(Duration time) {
    final entries = _entries;
    if (entries == null || entries.isEmpty) return null;

    final ms = time.inMilliseconds;

    var lo = 0;
    var hi = entries.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (entries[mid].timestampMs <= ms) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }

    return entries[lo].imageBytes;
  }

  @override
  void dispose() {
    _entries = null;
  }
}
