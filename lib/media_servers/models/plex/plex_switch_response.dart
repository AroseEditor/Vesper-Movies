String parsePlexSwitchAuthToken(Map<String, dynamic> json) {
  final authToken = json['authToken'];
  if (authToken is! String || authToken.isEmpty) {
    throw const FormatException('Plex /switch response has no usable authToken');
  }
  return authToken;
}
