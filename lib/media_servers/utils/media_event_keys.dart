import '../media/ids.dart';
import '../media/media_item.dart';
import '../../core/logs/app_logger.dart';
import 'global_key_utils.dart';

Set<String> hierarchicalEventIds(Iterable<MediaItem> items) {
  final keys = <String>{};
  for (final item in items) {
    keys.add(item.id);
    if (item.parentId != null) keys.add(item.parentId!);
    if (item.grandparentId != null) keys.add(item.grandparentId!);
  }
  return keys;
}

Set<String>? hierarchicalEventGlobalKeys(Iterable<MediaItem> items, {String? fallbackServerId}) {
  final keys = <String>{};
  for (final item in items) {
    final rawServerId = item.serverId ?? fallbackServerId;
    if (rawServerId == null) return null;

    final serverId = ServerId(rawServerId);
    keys.add(buildGlobalKey(serverId, item.id));
    if (item.parentId != null) keys.add(buildGlobalKey(serverId, item.parentId!));
    if (item.grandparentId != null) keys.add(buildGlobalKey(serverId, item.grandparentId!));
  }
  return keys;
}

ServerId? serverIdForEvent(MediaItem item, {required String notifier, required String event}) {
  final serverId = serverIdOrNull(item.serverId);
  if (serverId == null) {
    appLogger.w('$notifier: missing serverId for ${item.id}, skipping $event event');
  }
  return serverId;
}
