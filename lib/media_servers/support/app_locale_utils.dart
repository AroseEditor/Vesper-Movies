import 'strings.dart';

extension AppLocaleExternalFormats on AppLocale {
  String get intlLocaleName => languageCode;
  String get durationLocaleName => languageCode;
  String get plexLanguageCode => languageCode;
}
