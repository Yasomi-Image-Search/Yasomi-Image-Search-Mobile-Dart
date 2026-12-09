import 'engine.dart';

/// Uses only normalized, declared public image URLs; no gallery API is inferred.
List<String> postImageUrls(Json media) {
  final urls = <String>[];
  final seen = <String>{};
  void add(Object? value) {
    if (value is String &&
        value.length <= 4096 &&
        publicHttps(value) != null &&
        seen.add(value)) {
      urls.add(value);
    }
  }

  add(media['original_url']);
  if (urls.isEmpty) add(media['preview_url']);
  final metadata = media['metadata'];
  if (metadata is Map) {
    final additional = metadata['additional_images'];
    if (additional is List) {
      for (final value in additional.take(16)) {
        add(value);
      }
    }
  }
  return List<String>.unmodifiable(urls);
}

/// Preserve post credits while changing only the explicitly selected image.
Json postImageDownloadMedia(Json media, String url) {
  if (!postImageUrls(media).contains(url)) {
    throw ArgumentError('Image is not part of this post');
  }
  if (media['original_url'] == url) return Map<String, dynamic>.of(media);
  final metadata = media['metadata'];
  final additional = metadata is Map ? metadata['additional_images'] : null;
  if (additional is! List || !additional.take(16).contains(url)) {
    return {...media, 'download_allowed': false};
  }
  return {
    ...media,
    'original_url': url,
    'width': null,
    'height': null,
    'file_size': null,
    'format': null,
  };
}
