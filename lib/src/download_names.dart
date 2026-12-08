import 'dart:convert';

import 'engine.dart';

const defaultFilenameTemplate = '{provider}-{id}';
final _unsafeFilename = RegExp(r'[<>:"/\\|?*\x00-\x1F\x7F-\x9F]');

String validatedFilenameTemplate(String pattern) {
  if (pattern.trim().isEmpty ||
      pattern.length > 120 ||
      _unsafeFilename.hasMatch(pattern)) {
    throw const FormatException(
      'Use a filename template up to 120 characters without path separators or control characters.',
    );
  }
  final remainder = pattern.replaceAll(
    RegExp(r'\{(provider|id|title|date|ext)\}'),
    'sample',
  );
  if (remainder.contains('{') || remainder.contains('}')) {
    throw const FormatException(
      'Supported placeholders: {provider}, {id}, {title}, {date}, {ext}.',
    );
  }
  return pattern.trim();
}

String downloadFilename(
  Json media,
  String template,
  DateTime now,
  String unique,
) {
  validatedFilenameTemplate(template);
  String fragment(Object? value) => (value ?? '')
      .toString()
      .replaceAll(_unsafeFilename, '_')
      .replaceAll(RegExp(r'\s+'), '-');
  final reported = (media['format'] as String? ?? '')
      .toLowerCase()
      .replaceFirst('image/', '');
  final urlExtension = Uri.tryParse(media['original_url'] as String? ?? '')
      ?.path
      .split('.')
      .last
      .toLowerCase();
  final candidate = reported.isNotEmpty ? reported : urlExtension;
  final extension = candidate == 'jpeg'
      ? 'jpg'
      : ['jpg', 'png', 'gif', 'webp'].contains(candidate)
      ? candidate!
      : 'jpg';
  final values = <String, String>{
    'provider': fragment(media['provider']),
    'id': fragment(media['id']),
    'title': String.fromCharCodes(fragment(media['title']).runes.take(64)),
    'date':
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}',
    'ext': extension,
  };
  var base = template.replaceAllMapped(
    RegExp(r'\{([^{}]+)\}'),
    (match) => values[match[1]]!,
  );
  if (base.toLowerCase().endsWith('.$extension')) {
    base = base.substring(0, base.length - extension.length - 1);
  }
  base = fragment(base).replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  if (base.isEmpty) base = 'image';
  var runes = base.runes.toList();
  while (utf8.encode(String.fromCharCodes(runes)).length > 130) {
    runes.removeLast();
  }
  final suffix = fragment(unique).replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  return '${String.fromCharCodes(runes)}-${suffix.substring(0, suffix.length.clamp(0, 24))}.$extension';
}
