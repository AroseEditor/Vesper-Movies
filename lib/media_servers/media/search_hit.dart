import 'media_item.dart';
import 'media_person.dart';

sealed class SearchHit {
  const SearchHit();

  String get globalKey;
}

final class MediaSearchHit extends SearchHit {
  final MediaItem item;

  const MediaSearchHit(this.item);

  @override
  String get globalKey => item.globalKey;
}

final class PersonSearchHit extends SearchHit {
  final MediaPerson person;

  const PersonSearchHit(this.person);

  @override
  String get globalKey => person.globalKey;
}
