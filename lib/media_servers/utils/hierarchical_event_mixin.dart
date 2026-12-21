import 'global_key_utils.dart';
import '../media/ids.dart';

mixin HierarchicalEventMixin {
  String get itemId;

  String get globalKey;

  ServerId get serverId;

  List<String> get parentChain;

  bool affectsItem(String itemId) => this.itemId == itemId || parentChain.contains(itemId);

  bool affectsAnyOf(Iterable<String> itemIds) {
    if (itemIds.contains(itemId)) return true;
    return parentChain.any(itemIds.contains);
  }

  bool affectsAnyGlobalKey(Iterable<String> globalKeys) {
    if (globalKeys.contains(globalKey)) return true;
    for (final parentId in parentChain) {
      if (globalKeys.contains(buildGlobalKey(serverId, parentId))) return true;
    }
    return false;
  }
}
