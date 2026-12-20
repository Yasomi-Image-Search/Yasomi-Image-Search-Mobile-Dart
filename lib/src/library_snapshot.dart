import 'dart:convert';

import 'engine.dart';
import 'preferences.dart';

const maxLibrarySnapshotBytes = 8 * 1024 * 1024;
const maxLibraryItems = 5000;
const maxLibraryCollections = 500;

Json checkedLibraryRecord(Json row) {
  if (!permittedLibraryMedia(row)) {
    throw const FormatException(
      'Library contains invalid or restricted media metadata',
    );
  }
  final sources = row['_sources'];
  if (sources != null &&
      (sources is! List ||
          sources.any(
            (source) =>
                source is! Json ||
                !permittedLibraryMedia(source) ||
                source['_sources'] != null,
          ))) {
    throw const FormatException(
      'Library contains invalid original source metadata',
    );
  }
  return publicLibraryRecord(row)!;
}

Json mergeLibraryRecord(Json? previous, Json incoming) {
  final current = checkedLibraryRecord(incoming);
  if (previous == null) {
    return current;
  }
  final sources = <String, Json>{};
  void retain(Json record) {
    final plain = {...record}..remove('_sources');
    sources['${plain['provider']}:${plain['id']}'] = plain;
    for (final source
        in (record['_sources'] as List?)?.cast<Json>() ?? <Json>[]) {
      sources['${source['provider']}:${source['id']}'] = source;
    }
  }

  retain(checkedLibraryRecord(previous));
  retain(current);
  final plain = {...current}..remove('_sources');
  if (sources.length == 1 &&
      jsonEncode(sources.values.single) == jsonEncode(plain)) {
    return plain;
  }
  return {...current, '_sources': sources.values.toList()};
}

/// Every public save/restore path uses the same complete, self-restorable budget.
/// Reject excess metadata atomically; source credits are never truncated to fit.
Json publicLibrarySnapshot(Json input) {
  if (input['version'] != 1) {
    throw const FormatException('Unsupported backup version');
  }
  final rows = input['favorites'] ?? <Json>[];
  if (rows is! List || rows.length > maxLibraryItems) {
    throw const FormatException('Library exceeds 5000 saved items');
  }
  final favorites = <Json>[];
  final identities = <String>{};
  for (final row in rows) {
    if (row is! Json) {
      throw const FormatException(
        'Library contains invalid or restricted media metadata',
      );
    }
    if (!identities.add('${row['provider']}:${row['id']}')) {
      throw const FormatException(
        'Library contains duplicate saved identities',
      );
    }
    favorites.add(checkedLibraryRecord(row));
  }
  final rawFavoriteKeys = input['favoriteKeys'];
  if (rawFavoriteKeys != null &&
      (rawFavoriteKeys is! List ||
          rawFavoriteKeys.length > maxLibraryItems ||
          rawFavoriteKeys.any(
            (id) => id is! String || !identities.contains(id),
          ))) {
    throw const FormatException('Library contains invalid favorites');
  }
  final favoriteKeys = (rawFavoriteKeys as List?)?.cast<String>().toSet();
  final rawGroups = input['collections'] ?? <String, dynamic>{};
  if (rawGroups is! Map || rawGroups.length > maxLibraryCollections) {
    throw const FormatException('Library exceeds 500 collections');
  }
  final groups = <String, List<String>>{};
  for (final entry in rawGroups.entries) {
    if (entry.key is! String ||
        (entry.key as String).isEmpty ||
        (entry.key as String).length > 120 ||
        entry.value is! List) {
      throw const FormatException('Library contains an invalid collection');
    }
    final members = entry.value as List;
    if (members.any(
      (member) => member is! String || !identities.contains(member),
    )) {
      throw const FormatException(
        'Collection references an unavailable saved item',
      );
    }
    groups[entry.key as String] = members.cast<String>().toSet().toList();
  }
  final rawCovers = input['collectionCovers'] ?? <String, dynamic>{};
  if (rawCovers is! Map || rawCovers.length > maxLibraryCollections) {
    throw const FormatException('Library contains invalid collection covers');
  }
  final covers = <String, String>{};
  for (final entry in rawCovers.entries) {
    if (entry.key is! String ||
        entry.value is! String ||
        groups[entry.key]?.contains(entry.value) != true) {
      throw const FormatException(
        'Collection cover must reference a saved member',
      );
    }
    covers[entry.key as String] = entry.value as String;
  }
  final preferences = input['preferences'] ?? <String, dynamic>{};
  if (preferences is! Json) {
    throw const FormatException('Invalid backup preferences');
  }
  final snapshot = <String, dynamic>{
    'version': 1,
    'favorites': favorites,
    if (favoriteKeys != null && favoriteKeys.length != identities.length)
      'favoriteKeys': favoriteKeys.toList(),
    'collections': groups,
    'collectionCovers': covers,
    'preferences': validatedPreferences(preferences),
  };
  // Keep the byte budget of legacy snapshots unchanged when this new set is empty.
  if ((snapshot['preferences']['favoriteProviders'] as List).isEmpty) {
    (snapshot['preferences'] as Json).remove('favoriteProviders');
  }
  for (final name in [
    'searchConcurrency',
    'searchTimeoutSeconds',
    'surfaceTint',
    'animatePreviews',
    'rememberProvider',
  ]) {
    if (snapshot['preferences'][name] == defaultPreferences[name]) {
      (snapshot['preferences'] as Json).remove(name);
    }
  }
  if (utf8.encode(jsonEncode(snapshot)).length > maxLibrarySnapshotBytes) {
    throw const FormatException(
      'Complete library backup exceeds 8 MiB; existing data is unchanged',
    );
  }
  return snapshot;
}
