import 'package:flutter/foundation.dart';

class SyncSource {
  const SyncSource({
    required this.kind,
    required this.snapshot,
    required this.apply,
    required this.changes,
    this.timeOf,
    this.remoteWinsFirst = false,
    this.merge,
  });

  final String kind;
  final Future<Map<String, Map<String, dynamic>>> Function() snapshot;
  final Future<void> Function(String key, Map<String, dynamic>? data) apply;
  final Listenable changes;
  final int? Function(Map<String, dynamic> data)? timeOf;
  final bool remoteWinsFirst;
  final Map<String, dynamic> Function(Map<String, dynamic> mine, Map<String, dynamic> theirs)? merge;
}
