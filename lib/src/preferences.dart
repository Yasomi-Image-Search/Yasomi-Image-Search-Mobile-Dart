import 'engine.dart';

const defaultPreferences = <String, dynamic>{
  'performance': false,
  'safeOnly': true,
  'reducedMotion': false,
  'lightTheme': false,
  'privateSearch': true,
  'accent': 0xFFA78BFA,
  'cacheMiB': 32,
  'cacheTTL': 300,
  'cardWidth': 260,
  'hidden': <String>[],
  'pinned': <String>[],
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
    'lightTheme',
    'privateSearch',
  ]) {
    if (input[name] is bool) result[name] = input[name];
  }
  for (final (name, minimum, maximum) in [
    ('cacheMiB', 0, 512),
    ('cacheTTL', 0, 86400),
    ('cardWidth', 160, 480),
  ]) {
    if (input[name] is int) {
      result[name] = (input[name] as int).clamp(minimum, maximum);
    }
  }
  if (input['accent'] is int) {
    result['accent'] = 0xFF000000 | ((input['accent'] as int) & 0xFFFFFF);
  }
  for (final name in ['hidden', 'pinned', 'providerOrder']) {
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
        .where((s) => s.isNotEmpty && s.length <= 128)
        .take(256)
        .toSet()
        .toList();
  }
  return result;
}
