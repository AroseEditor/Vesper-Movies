class TrackerConstants {
  TrackerConstants._();

  static const double watchedThresholdPercent = 80.0;

  static const int historyBatchSize = 100;

  static const Duration requestTimeout = Duration(seconds: 20);
  static const Duration authRequestTimeout = Duration(seconds: 15);
  static const Duration refreshTimeout = Duration(seconds: 15);
  static const Duration revokeTimeout = Duration(seconds: 10);
  static const Duration oauthProxyPollTimeout = Duration(seconds: 65);
  static const Duration oauthProxyRetryDelay = Duration(seconds: 2);

  static const Duration oauthProxySessionTimeout = Duration(minutes: 10);
}

enum TrackerService { mal, anilist, simkl, trakt, mdblist }

enum TrackerLibraryFilterMode { blacklist, whitelist }
