import 'dart:convert';

import 'engine.dart';
import 'download_names.dart';

const defaultPreferences = <String, dynamic>{
  'performance': false,
  'safeOnly': true,
  'reducedMotion': false,
  'animatePreviews': false,
  'rememberProvider': false,
  'lightTheme': false,
  'privateSearch': true,
  'accent': 0xFFA78BFA,
  'cacheMiB': 32,
  'cacheTTL': 300,
  'cardWidth': 260,
  'downloadConcurrency': 2,
  'searchConcurrency': 3,
  'searchTimeoutSeconds': 30,
  'surfaceTint': 0,
  'filenameTemplate': defaultFilenameTemplate,
  'hybridPresets': <String, List<String>>{},
  'hidden': <String>[],
  'pinned': <String>[],
  'favoriteProviders': <String>[],
  'providerOrder': <String>[],
  'blockedTags': <String>[],
};

/// Backups cannot restore secrets, paths, history, or arbitrary plugin settings.
Json validatedPreferences(Json input) {
  final result = Map<String, dynamic>.of(defaultPreferences);
  for (final name in [
    'performance',
    'safeOnly',
    'reducedMotion',
    'animatePreviews',
    'rememberProvider',
    'lightTheme',
    'privateSearch',
  ]) {
    if (input[name] is bool) result[name] = input[name];
  }
  for (final (name, minimum, maximum) in [
    ('cacheMiB', 0, 512),
    ('cacheTTL', 0, 86400),
    ('cardWidth', 160, 480),
    ('downloadConcurrency', 1, 4),
    ('searchConcurrency', 1, 4),
    ('searchTimeoutSeconds', 5, 120),
    ('surfaceTint', 0, 100),
  ]) {
    if (input[name] is int) {
      result[name] = (input[name] as int).clamp(minimum, maximum);
    }
  }
  if (input['accent'] is int) {
    result['accent'] = 0xFF000000 | ((input['accent'] as int) & 0xFFFFFF);
  }
  for (final name in [
    'hidden',
    'pinned',
    'favoriteProviders',
    'providerOrder',
  ]) {
    final list = input[name];
    if (list is List) {
      result[name] = list
          .whereType<String>()
          .where((s) => RegExp(r'^[a-z0-9_-]{1,64}$').hasMatch(s))
          .take(64)
          .toSet()
          .toList();
    }
  }
  final tags = input['blockedTags'];
  if (tags is List) {
    result['blockedTags'] = tags
        .whereType<String>()
        // The Engine rejects every search above 100 tags or 128 bytes per tag.
        .where((s) => s.isNotEmpty && utf8.encode(s).length <= 128)
        .toSet()
        .take(100)
        .toList();
  }
  final pattern = input['filenameTemplate'];
  if (pattern is String) {
    try {
      result['filenameTemplate'] = validatedFilenameTemplate(pattern);
    } on FormatException {
      /* Keep the safe default. */
    }
  }
  final presets = input['hybridPresets'];
  if (presets is Map) {
    final accepted = <String, List<String>>{};
    for (final entry in presets.entries.take(24)) {
      if (entry.key is! String ||
          (entry.key as String).trim().isEmpty ||
          (entry.key as String).length > 80 ||
          entry.value is! List) {
        continue;
      }
      final ids = (entry.value as List)
          .whereType<String>()
          .where((s) => RegExp(r'^[a-z0-9_-]{1,64}$').hasMatch(s))
          .take(64)
          .toSet()
          .toList();
      if (ids.isNotEmpty) {
        accepted[entry.key as String] = ids;
      }
    }
    result['hybridPresets'] = accepted;
  }
  return result;
}

String? rememberedProvider(bool enabled, bool privateSearch, Object? id) =>
    enabled &&
        !privateSearch &&
        id is String &&
        RegExp(r'^[a-z0-9_-]{1,64}$').hasMatch(id)
    ? id
    : null;
