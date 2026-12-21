import 'dart:convert';

import '../../core/logs/app_logger.dart';
import 'plex_auth_service.dart';
import 'storage_service.dart';

class ServerRegistry {
  final StorageService _storage;

  ServerRegistry(this._storage);

  Future<List<PlexServer>> getServers() async {
    try {
      final serversJson = _storage.getServersListJson();
      if (serversJson == null || serversJson.isEmpty) {
        return [];
      }

      final List<dynamic> serversList = jsonDecode(serversJson);
      return serversList.map((json) => PlexServer.fromJson(json as Map<String, dynamic>)).toList();
    } catch (e, stackTrace) {
      appLogger.e('Failed to load servers from storage', error: e, stackTrace: stackTrace);
      return [];
    }
  }
}
