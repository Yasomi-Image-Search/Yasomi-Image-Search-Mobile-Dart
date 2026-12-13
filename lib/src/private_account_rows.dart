import 'dart:convert';

import 'engine.dart';

String? privateImageUrl(dynamic value) {
  if (value is! String || value.length > 4096) {
    return null;
  }
  final uri = publicHttps(value);
  if (uri == null ||
      (uri.host != 'pinimg.com' && !uri.host.endsWith('.pinimg.com'))) {
    return null;
  }
  return uri.toString();
}

Json privateAccountRow(Json raw) {
  final id = raw['id'];
  if (id is! String || id.isEmpty || id.length > 256) {
    throw const FormatException('Invalid account content identity');
  }
  final row = <String, dynamic>{'id': id};
  for (final (name, maximum) in [
    ('name', 4096),
    ('title', 4096),
    ('description', 65536),
    ('privacy', 128),
  ]) {
    final value = raw[name];
    if (value != null && (value is! String || value.length > maximum)) {
      throw const FormatException('Invalid account content text');
    }
    if (value != null) {
      row[name] = value;
    }
  }
  final media = raw['media'];
  final urls = <String>[];
  if (media is Map) {
    final cover = privateImageUrl(media['image_cover_url']);
    if (cover != null) {
      urls.add(cover);
    }
    final images = media['images'];
    if (images is Map) {
      for (final image in images.values.take(16)) {
        final url = image is Map ? privateImageUrl(image['url']) : null;
        if (url != null && !urls.contains(url)) {
          urls.add(url);
        }
      }
    }
  }
  if (urls.isNotEmpty) {
    row['preview_url'] = urls.first;
  }
  final owner = raw['owner'] ?? raw['board_owner'];
  if (owner is Map &&
      owner['username'] is String &&
      (owner['username'] as String).length <= 256) {
    row['owner_username'] = owner['username'];
  }
  return row;
}

/// Private browsing is a moving in-memory window, never a library/cache record.
List<Json> privateAccountWindow(List<Json> previous, List<Json> incoming) {
  final records = <String, Json>{
    for (final row in previous) row['id'] as String: row,
  };
  for (final raw in incoming) {
    final row = privateAccountRow(raw);
    records.remove(row['id']);
    records[row['id'] as String] = row;
  }
  final result = records.values.toList();
  var bytes = utf8.encode(jsonEncode(result)).length;
  while (result.length > 300 || bytes > 2 * 1024 * 1024) {
    bytes -=
        utf8.encode(jsonEncode(result.removeAt(0))).length +
        (result.isEmpty ? 0 : 1);
  }
  return result;
}
