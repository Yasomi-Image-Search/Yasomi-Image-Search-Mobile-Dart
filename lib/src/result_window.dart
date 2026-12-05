import 'dart:convert';

import 'engine.dart';

final _encodedSize = Expando<int>('public result metadata bytes');

/// A fair moving metadata window. Continuing pagination replaces older records
/// instead of stopping other providers when one source fills the global budget.
List<Json> resultWindow(
  List<Json> current,
  List<Json> incoming,
  Set<String> providers, {
  int maxRecords = 600,
  int maxMetadataBytes = 4 * 1024 * 1024,
}) {
  if (providers.isEmpty) return [];
  if (maxRecords < providers.length || maxMetadataBytes < providers.length) {
    throw ArgumentError('Insufficient provider budget');
  }
  final records = maxRecords ~/ providers.length;
  final bytes = maxMetadataBytes ~/ providers.length;
  final buckets = <String, Map<String, Json>>{};
  for (final item in [...current, ...incoming]) {
    final provider = item['provider'] as String;
    if (!providers.contains(provider)) continue;
    final bucket = buckets.putIfAbsent(provider, () => {});
    final id = item['id'] as String;
    bucket.remove(id);
    bucket[id] = item;
  }
  for (final bucket in buckets.values) {
    int size(Json item) =>
        _encodedSize[item] ??= utf8.encode(jsonEncode(item)).length;
    var total = bucket.values.fold<int>(0, (sum, item) => sum + size(item));
    while (bucket.isNotEmpty && (bucket.length > records || total > bytes)) {
      total -= size(bucket.remove(bucket.keys.first)!);
    }
  }
  return buckets.values.expand((bucket) => bucket.values).toList();
}
