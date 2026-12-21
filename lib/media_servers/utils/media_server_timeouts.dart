class MediaServerTimeouts {
  static const connect = Duration(seconds: 10);

  static const response = Duration(seconds: 30);

  static const receive = Duration(seconds: 120);

  static const homeHubDeadline = Duration(seconds: 15);

  static const libraryHubDeadline = Duration(seconds: 20);

  static const libraryLookup = Duration(seconds: 20);

  static const searchServerDeadline = Duration(seconds: 20);

  static const libraryListServerDeadline = Duration(seconds: 15);

  static const preferredEndpointProbe = Duration(milliseconds: 1500);

  static const preferredEndpointHeadStart = Duration(milliseconds: 300);

  static const connectionRace = Duration(seconds: 2);

  static const perServerConnect = Duration(milliseconds: 6500);

  static const noNetworkStartupBind = Duration(seconds: 2);

  static const tune = Duration(seconds: 30);

  static const tuneTransport = Duration(minutes: 3);

  static const plexTvConnect = Duration(seconds: 15);

  static const plexTvReceive = Duration(seconds: 10);

  static const plexProbe = Duration(seconds: 8);

  static const jellyfinProbe = Duration(seconds: 8);

  static const jellyfinDeletePermission = Duration(seconds: 3);

  static const deleteImpactProbe = Duration(seconds: 10);
}
