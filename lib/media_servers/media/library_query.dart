// ignore_for_file: invalid_annotation_target
import 'package:freezed_annotation/freezed_annotation.dart';

import '../utils/media_server_http_client.dart' show AbortController;
import 'media_kind.dart';

part 'library_query.freezed.dart';

enum LibrarySortDirection { ascending, descending }

@freezed
sealed class LibrarySort with _$LibrarySort {
  const factory LibrarySort({
    required String field,
    @Default(LibrarySortDirection.descending) LibrarySortDirection direction,
  }) = _LibrarySort;
}

enum LibraryFilterOperator {
  is_('is', ''),

  isNot('isNot', '!'),

  atLeast('atLeast', '>>'),

  atMost('atMost', '<<'),

  matches('matches', '='),

  notMatches('notMatches', '!='),

  beginsWith('beginsWith', '<'),

  endsWith('endsWith', '>');

  const LibraryFilterOperator(this.id, this.wireSuffix);

  final String id;
  final String wireSuffix;

  bool get isNegated => this == isNot || this == notMatches;

  static LibraryFilterOperator? fromId(String? id) {
    if (id == null) return null;
    for (final op in values) {
      if (op.id == id) return op;
    }
    return null;
  }
}

@freezed
sealed class LibraryFilter with _$LibraryFilter {
  const factory LibraryFilter({
    required String field,
    @Default(LibraryFilterOperator.is_) LibraryFilterOperator op,
    required List<String> values,
  }) = _LibraryFilter;

  const LibraryFilter._();

  Map<String, Object?> toStorageJson() => {
    'field': field,
    if (op != LibraryFilterOperator.is_) 'op': op.id,
    'values': values,
  };

  static LibraryFilter? fromStorageJson(Object? raw) {
    if (raw is! Map) return null;
    final field = raw['field'];
    if (field is! String || field.isEmpty) return null;
    final values = (raw['values'] as List?)?.whereType<String>().where((v) => v.isNotEmpty).toList() ?? const [];
    if (values.isEmpty) return null;
    final rawOp = raw['op'];
    if (rawOp != null && rawOp is! String) return null;
    final op = rawOp == null ? LibraryFilterOperator.is_ : LibraryFilterOperator.fromId(rawOp as String);
    if (op == null) return null;
    return LibraryFilter(field: field, op: op, values: values);
  }
}

@freezed
sealed class LibraryQuery with _$LibraryQuery {
  const factory LibraryQuery({
    MediaKind? kind,

    @Default(<MediaKind>[]) List<MediaKind> includeKinds,

    @Default(0) int offset,
    @Default(50) int limit,

    LibrarySort? sort,

    @Default(<LibraryFilter>[]) List<LibraryFilter> filters,

    String? search,

    String? nameStartsWith,
  }) = _LibraryQuery;
}

@freezed
sealed class LibraryPage<T> with _$LibraryPage<T> {
  const factory LibraryPage({required List<T> items, required int totalCount, @Default(0) int offset}) =
      _LibraryPage<T>;
}

int fallbackPageTotal({required int offset, required int itemCount, int? requestedSize}) {
  final fullPage = requestedSize != null && requestedSize > 0 && itemCount >= requestedSize;
  return offset + itemCount + (fullPage ? 1 : 0);
}

Future<List<T>> drainPages<T>(
  Future<LibraryPage<T>> Function(int start, int size) fetchPage, {
  required int pageSize,
  AbortController? abort,
  bool stopOnShortPage = false,
  void Function(List<T> accumulated)? onPage,
}) async {
  final all = <T>[];
  var start = 0;
  while (true) {
    abort?.throwIfAborted();
    final page = await fetchPage(start, pageSize);
    abort?.throwIfAborted();
    if (page.items.isEmpty) break;
    all.addAll(page.items);
    start += page.items.length;
    if (start >= page.totalCount) break;
    if (stopOnShortPage && page.items.length < pageSize) break;
    onPage?.call(all);
  }
  return all;
}
