library;

const String credentialVaultKeyPref = 'credential_vault_key_v1';

const String legacyPlexTokenPref = 'plex_token';

const List<String> trackerSessionBaseKeys = <String>[
  'mal_session',
  'anilist_session',
  'simkl_session',
  'trakt_session',
  'mdblist_session',
];

const String seerrSessionBaseKey = 'seerr_session';

const List<String> profileScopedCredentialBaseKeys = <String>[...trackerSessionBaseKeys, seerrSessionBaseKey];

final RegExp _profileScopedCredentialPattern = RegExp(
  '^(?:user_.+_)?(?:${profileScopedCredentialBaseKeys.join('|')})\$',
);

String? profileScopedCredentialBaseKey(String key) {
  if (!_profileScopedCredentialPattern.hasMatch(key)) return null;
  for (final base in profileScopedCredentialBaseKeys) {
    if (key == base || key.endsWith('_$base')) return base;
  }
  return null;
}

bool isSeerrSessionPrefKey(String key) => profileScopedCredentialBaseKey(key) == seerrSessionBaseKey;

bool isSensitivePrefKey(String key) =>
    key == credentialVaultKeyPref || key == legacyPlexTokenPref || profileScopedCredentialBaseKey(key) != null;
