import 'package:flutter/foundation.dart';

@immutable
class Novel {
  const Novel({
    required this.id,
    required this.title,
    required this.path,
    required this.sourceRepo,
    required this.sourcePluginId,
    required this.sourceName,
    this.cover = '',
    this.author = '',
    this.artist = '',
    this.status = '',
    this.summary = '',
    this.genres = const [],
  });

  final String id;
  final String title;
  final String path;
  final String sourceRepo;
  final String sourcePluginId;
  final String sourceName;
  final String cover;
  final String author;
  final String artist;
  final String status;
  final String summary;
  final List<String> genres;

  Novel copyWith({
    String? title,
    String? cover,
    String? author,
    String? artist,
    String? status,
    String? summary,
    List<String>? genres,
  }) => Novel(
    id: id,
    title: title ?? this.title,
    path: path,
    sourceRepo: sourceRepo,
    sourcePluginId: sourcePluginId,
    sourceName: sourceName,
    cover: cover ?? this.cover,
    author: author ?? this.author,
    artist: artist ?? this.artist,
    status: status ?? this.status,
    summary: summary ?? this.summary,
    genres: genres ?? this.genres,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'path': path,
    'sourceRepo': sourceRepo,
    'sourcePluginId': sourcePluginId,
    'sourceName': sourceName,
    if (cover.isNotEmpty) 'cover': cover,
    if (author.isNotEmpty) 'author': author,
    if (artist.isNotEmpty) 'artist': artist,
    if (status.isNotEmpty) 'status': status,
    if (summary.isNotEmpty) 'summary': summary,
    if (genres.isNotEmpty) 'genres': genres,
  };

  static Novel? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = '${j['id'] ?? ''}'.trim();
    final path = '${j['path'] ?? ''}'.trim();
    final repo = '${j['sourceRepo'] ?? ''}'.trim();
    final pluginId = '${j['sourcePluginId'] ?? ''}'.trim();
    if (id.isEmpty || path.isEmpty || repo.isEmpty || pluginId.isEmpty) return null;
    return Novel(
      id: id,
      title: '${j['title'] ?? 'Untitled'}'.trim(),
      path: path,
      sourceRepo: repo,
      sourcePluginId: pluginId,
      sourceName: '${j['sourceName'] ?? pluginId}'.trim(),
      cover: '${j['cover'] ?? ''}'.trim(),
      author: '${j['author'] ?? ''}'.trim(),
      artist: '${j['artist'] ?? ''}'.trim(),
      status: '${j['status'] ?? ''}'.trim(),
      summary: '${j['summary'] ?? ''}'.trim(),
      genres: [for (final g in j['genres'] is List ? j['genres'] as List : const []) '$g'],
    );
  }

  @override
  bool operator ==(Object other) => other is Novel && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

@immutable
class NovelChapter {
  const NovelChapter({
    required this.name,
    required this.path,
    this.releaseTime = '',
    this.chapterNumber,
    this.page,
  });

  final String name;
  final String path;
  final String releaseTime;
  final double? chapterNumber;
  final String? page;

  Map<String, Object?> toJson() => {
    'name': name,
    'path': path,
    if (releaseTime.isNotEmpty) 'releaseTime': releaseTime,
    if (chapterNumber != null) 'chapterNumber': chapterNumber,
    if (page != null) 'page': page,
  };

  static NovelChapter? fromJson(Object? j) {
    if (j is! Map) return null;
    final path = '${j['path'] ?? ''}'.trim();
    if (path.isEmpty) return null;
    final numRaw = j['chapterNumber'];
    return NovelChapter(
      name: '${j['name'] ?? 'Chapter'}'.trim(),
      path: path,
      releaseTime: '${j['releaseTime'] ?? ''}'.trim(),
      chapterNumber: numRaw is num ? numRaw.toDouble() : null,
      page: j['page'] == null ? null : '${j['page']}',
    );
  }
}

@immutable
class NovelDetails {
  const NovelDetails({
    required this.novel,
    required this.chapters,
    this.totalPages,
  });

  final Novel novel;
  final List<NovelChapter> chapters;
  final int? totalPages;
}
