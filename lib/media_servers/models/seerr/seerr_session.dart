import 'dart:convert';

enum SeerrAuthMethod {
  plex,

  jellyfin,

  emby,

  local,

  quickConnect,
}

enum SeerrProduct {
  overseerr,
  jellyseerr,

  unknown,
}

class SeerrSession {
  final String baseUrl;
  final SeerrAuthMethod method;

  final String identifier;
  final String secret;

  final String cookie;
  final int userId;

  final int permissions;
  final String displayName;

  final String instanceLabel;

  final SeerrProduct product;
  final int createdAt;

  const SeerrSession({
    required this.baseUrl,
    required this.method,
    required this.identifier,
    required this.secret,
    required this.cookie,
    required this.userId,
    required this.permissions,
    required this.displayName,
    required this.instanceLabel,
    this.product = SeerrProduct.unknown,
    required this.createdAt,
  });

  SeerrSession copyWith({
    String? secret,
    String? cookie,
    int? permissions,
    String? displayName,
    String? instanceLabel,
    SeerrProduct? product,
  }) => SeerrSession(
    baseUrl: baseUrl,
    method: method,
    identifier: identifier,
    secret: secret ?? this.secret,
    cookie: cookie ?? this.cookie,
    userId: userId,
    permissions: permissions ?? this.permissions,
    displayName: displayName ?? this.displayName,
    instanceLabel: instanceLabel ?? this.instanceLabel,
    product: product ?? this.product,
    createdAt: createdAt,
  );

  Map<String, Object?> toJson() => {
    'base_url': baseUrl,
    'method': method.name,
    'identifier': identifier,
    'secret': secret,
    'cookie': cookie,
    'user_id': userId,
    'permissions': permissions,
    'display_name': displayName,
    'instance_label': instanceLabel,
    'product': product.name,
    'created_at': createdAt,
  };

  factory SeerrSession.fromJson(Map<String, Object?> json) => SeerrSession(
    baseUrl: json['base_url'] as String,
    method:
        SeerrAuthMethod.values.asNameMap()[json['method']] ??
        (throw ArgumentError('Unknown Seerr auth method: ${json['method']}')),
    identifier: json['identifier'] as String? ?? '',
    secret: json['secret'] as String? ?? '',
    cookie: json['cookie'] as String? ?? '',
    userId: (json['user_id'] as num).toInt(),
    permissions: (json['permissions'] as num?)?.toInt() ?? 0,
    displayName: json['display_name'] as String? ?? '',
    instanceLabel: json['instance_label'] as String? ?? '',
    product: SeerrProduct.values.asNameMap()[json['product']] ?? SeerrProduct.unknown,
    createdAt: (json['created_at'] as num?)?.toInt() ?? 0,
  );

  String encode() => jsonEncode(toJson());

  static SeerrSession decode(String raw) => SeerrSession.fromJson((jsonDecode(raw) as Map).cast<String, Object?>());
}
