import '../media/ids.dart';

String buildGlobalKey(ServerId serverId, String ratingKey) => '$serverId:$ratingKey';

const String profileScopedGlobalKeySeparator = '|';

String buildProfileScopedGlobalKey(String profileId, ServerId serverId, String ratingKey) {
  return '$profileId$profileScopedGlobalKeySeparator${buildGlobalKey(serverId, ratingKey)}';
}

({ServerId serverId, String ratingKey})? parseGlobalKey(String globalKey) {
  final idx = globalKey.indexOf(':');
  if (idx <= 0) return null;
  return (serverId: ServerId(globalKey.substring(0, idx)), ratingKey: globalKey.substring(idx + 1));
}
