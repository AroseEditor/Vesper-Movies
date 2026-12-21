import '../media/media_item.dart';
import '../media/ids.dart';
import '../media/watch_progress.dart';
import '../../core/logs/app_logger.dart';
import 'base_notifier.dart';
import 'global_key_utils.dart';
import 'hierarchical_event_mixin.dart';
import 'media_event_keys.dart';

class WatchPatchId {
  final String value;

  const WatchPatchId._(this.value);

  factory WatchPatchId.session(int sequence) => WatchPatchId._('s:$sequence');

  factory WatchPatchId.offlineAction({required String? profileId, required int rowId, required int revision}) =>
      WatchPatchId._('o:${profileId ?? ''}:$rowId:$revision');

  @override
  bool operator ==(Object other) => other is WatchPatchId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'WatchPatchId($value)';
}

enum WatchStateChangeType { watched, unwatched, progressUpdate, removedFromContinueWatching }

class WatchStateEvent with HierarchicalEventMixin {
  @override
  final String itemId;

  @override
  final String globalKey;

  @override
  final ServerId serverId;

  final String? cacheServerId;

  final WatchStateChangeType changeType;

  @override
  final List<String> parentChain;

  final int? viewOffset;

  final bool? isNowWatched;

  final String? librarySectionID;

  final bool serverAcknowledged;

  final WatchPatchId? patchId;

  WatchStateEvent({
    required this.itemId,
    required this.serverId,
    required this.changeType,
    required this.parentChain,
    this.cacheServerId,
    this.viewOffset,
    this.isNowWatched,
    this.librarySectionID,
    this.serverAcknowledged = false,
    this.patchId,
  }) : globalKey = buildGlobalKey(ServerId(serverId), itemId);

  String? get librarySectionGlobalKey =>
      librarySectionID != null ? buildGlobalKey(ServerId(serverId), librarySectionID!) : null;

  @override
  String toString() => 'WatchStateEvent($changeType, $globalKey, parents: $parentChain)';
}

class WatchStateNotifier extends BaseNotifier<WatchStateEvent> {
  static final WatchStateNotifier _instance = WatchStateNotifier._internal();

  factory WatchStateNotifier() => _instance;

  WatchStateNotifier._internal();

  @override
  void notify(WatchStateEvent event) {
    appLogger.d('WatchStateNotifier: $event');
    super.notify(event);
  }

  WatchPatchId? notifyWatched({
    required MediaItem item,
    bool isNowWatched = true,
    String? cacheServerId,
    bool serverAcknowledged = false,
    WatchPatchId? patchId,
  }) {
    final serverId = serverIdForEvent(item, notifier: 'WatchStateNotifier', event: 'watched');
    if (serverId == null) return null;
    final id = patchId ?? WatchPatchId.session(++_sequence);
    notify(
      WatchStateEvent(
        itemId: item.id,
        serverId: serverId,
        cacheServerId: cacheServerId,
        changeType: isNowWatched ? WatchStateChangeType.watched : WatchStateChangeType.unwatched,
        parentChain: item.parentChain,
        isNowWatched: isNowWatched,
        librarySectionID: item.libraryId,
        serverAcknowledged: serverAcknowledged,
        patchId: id,
      ),
    );
    return id;
  }

  var _sequence = 0;

  WatchPatchId? notifyProgress({
    required MediaItem item,
    required int viewOffset,
    required int duration,
    String? cacheServerId,
    double watchedThreshold = 0.9,
    bool serverAcknowledged = false,
    WatchPatchId? patchId,
  }) {
    final serverId = serverIdForEvent(item, notifier: 'WatchStateNotifier', event: 'progress');
    if (serverId == null) return null;
    final isNowWatched = isWatchedProgress(positionMs: viewOffset, durationMs: duration, threshold: watchedThreshold);
    final id = patchId ?? WatchPatchId.session(++_sequence);

    notify(
      WatchStateEvent(
        itemId: item.id,
        serverId: serverId,
        cacheServerId: cacheServerId,
        changeType: WatchStateChangeType.progressUpdate,
        parentChain: item.parentChain,
        viewOffset: viewOffset,
        isNowWatched: isNowWatched,
        librarySectionID: item.libraryId,
        serverAcknowledged: serverAcknowledged,
        patchId: id,
      ),
    );
    return id;
  }

  void notifyRemovedFromContinueWatching({required MediaItem item}) {
    final serverId = serverIdForEvent(item, notifier: 'WatchStateNotifier', event: 'continue-watching removal');
    if (serverId == null) return;
    notify(
      WatchStateEvent(
        itemId: item.id,
        serverId: serverId,
        changeType: WatchStateChangeType.removedFromContinueWatching,
        parentChain: item.parentChain,
        librarySectionID: item.libraryId,
      ),
    );
  }
}

class WatchPatchPromotion {
  final WatchPatchId patchId;

  const WatchPatchPromotion(this.patchId);

  @override
  String toString() => 'WatchPatchPromotion($patchId)';
}

class WatchPatchPromotionNotifier extends BaseNotifier<WatchPatchPromotion> {
  static final WatchPatchPromotionNotifier _instance = WatchPatchPromotionNotifier._internal();

  factory WatchPatchPromotionNotifier() => _instance;

  WatchPatchPromotionNotifier._internal();

  void promote(WatchPatchId patchId) {
    appLogger.d('WatchPatchPromotionNotifier: promoting $patchId');
    notify(WatchPatchPromotion(patchId));
  }
}
