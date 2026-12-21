import '../../media/media_item.dart';

class PlayQueueResponse {
  final int playQueueID;
  final int? playQueueSelectedItemID;
  final bool playQueueShuffled;
  final int? playQueueTotalCount;
  final int? size;
  final List<MediaItem>? items;

  PlayQueueResponse({
    required this.playQueueID,
    this.playQueueSelectedItemID,
    required this.playQueueShuffled,
    required this.playQueueTotalCount,
    this.size,
    this.items,
  });

  MediaItem? get selectedItem {
    if (items == null || playQueueSelectedItemID == null) return null;
    try {
      return items!.firstWhere((item) => item is PlexMediaItem && item.playQueueItemId == playQueueSelectedItemID);
    } catch (e) {
      return null;
    }
  }
}
