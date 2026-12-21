import 'ids.dart';

class LibraryChangeEvent {
  final ServerId serverId;

  final Set<String> libraryIds;

  final Set<String> removedItemIds;

  final bool itemsAdded;
  final bool itemsRemoved;
  final bool itemsUpdated;

  const LibraryChangeEvent({
    required this.serverId,
    this.libraryIds = const {},
    this.removedItemIds = const {},
    this.itemsAdded = false,
    this.itemsRemoved = false,
    this.itemsUpdated = false,
  });

  bool get hasChanges => itemsAdded || itemsRemoved || itemsUpdated;

  bool get targetsWholeServer => libraryIds.isEmpty;

  @override
  String toString() =>
      'LibraryChangeEvent($serverId, libraries: $libraryIds, '
      'added: $itemsAdded, removed: $itemsRemoved (${removedItemIds.length} ids), updated: $itemsUpdated)';
}

abstract class LibraryEventChannel {
  Stream<LibraryChangeEvent> get events;

  void start();

  void stop();

  void dispose();
}
