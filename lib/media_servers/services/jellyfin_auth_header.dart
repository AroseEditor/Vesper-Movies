import '../utils/device_identity.dart';

String buildJellyfinAuthHeader({
  required String clientName,
  required String clientVersion,
  required String deviceName,
  required String deviceId,
  String? accessToken,
}) {
  String field(String name, String value) => '$name="${Uri.encodeComponent(value)}"';

  final client = _meaningful(clientName);
  final effectiveClient = client.isEmpty ? 'Vesper Movies' : client;
  final device = _meaningful(deviceName);
  final version = _meaningful(clientVersion);
  final id = _meaningful(deviceId);
  final token = _meaningful(accessToken ?? '');

  final parts = <String>[
    field('Client', effectiveClient),
    field('Device', device.isEmpty ? effectiveClient : device),
    if (id.isNotEmpty) field('DeviceId', id),
    field('Version', version.isEmpty ? '1.0' : version),
    if (token.isNotEmpty) field('Token', token),
  ];
  return 'MediaBrowser ${parts.join(', ')}';
}

String jellyfinClientName(DeviceIdentity identity) {
  final platform = _meaningful(identity.platform);
  if (platform.isEmpty) return 'Vesper Movies';
  if (identity.isTv && platform.toLowerCase() == 'android') return 'Vesper Movies Android TV';
  return 'Vesper Movies $platform';
}

String jellyfinDeviceName(DeviceIdentity identity) {
  for (final candidate in [identity.deviceName, identity.deviceModel, identity.platform].nonNulls) {
    final name = _meaningful(candidate);
    if (name.isNotEmpty) return name;
  }
  return 'Vesper Movies';
}

final RegExp _controlCharacters = RegExp(r'[\x00-\x1f\x7f-\x9f]');

String _meaningful(String value) => value.replaceAll(_controlCharacters, '').trim();

String requireJellyfinDeviceId(String deviceId) {
  final sanitized = sanitizeHeaderValue(deviceId);
  if (sanitized == null || sanitized != deviceId || sanitized.contains('"')) {
    throw ArgumentError.value(deviceId, 'deviceId', 'must be a non-empty HTTP-safe value');
  }
  return sanitized;
}
