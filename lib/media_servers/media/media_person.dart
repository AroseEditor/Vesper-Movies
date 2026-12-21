import '../utils/global_key_utils.dart';
import 'ids.dart';
import 'media_backend.dart';

enum PersonCredit { actor, director }

class MediaPerson {
  final String id;
  final String name;

  final String? thumbPath;

  final PersonCredit? credit;
  final MediaBackend backend;
  final ServerId serverId;
  final String? serverName;

  const MediaPerson({
    required this.id,
    required this.name,
    this.thumbPath,
    this.credit,
    required this.backend,
    required this.serverId,
    this.serverName,
  });

  String get globalKey => buildGlobalKey(serverId, 'person:$id');
}

class MediaPersonDetails {
  final String? biography;

  final DateTime? birthDate;
  final DateTime? deathDate;
  final String? birthPlace;

  const MediaPersonDetails({this.biography, this.birthDate, this.deathDate, this.birthPlace});

  static const empty = MediaPersonDetails();

  bool get isEmpty => biography == null && birthDate == null && deathDate == null && birthPlace == null;

  int? ageOn(DateTime today) {
    final birth = birthDate;
    if (birth == null) return null;
    final end = deathDate ?? DateTime.utc(today.year, today.month, today.day);
    var years = end.year - birth.year;
    if (end.month < birth.month || (end.month == birth.month && end.day < birth.day)) years--;
    return years >= 0 ? years : null;
  }

  static DateTime? parseDate(Object? value) {
    if (value is! String || value.length < 10) return null;
    final date = DateTime.tryParse(value.substring(0, 10));
    return date == null ? null : DateTime.utc(date.year, date.month, date.day);
  }
}
