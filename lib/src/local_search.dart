/// Suggestions come only from bounded on-device normal-mode history.
List<String> localHistorySuggestions(
  Iterable<String> history,
  String input, {
  required bool privateSearch,
}) {
  final query = input.trim().toLowerCase();
  if (privateSearch || query.length < 2 || query.length > 256) {
    return const [];
  }
  final seen = <String>{};
  final suggestions = <String>[];
  for (final value in history.take(100)) {
    final normalized = value.trim().toLowerCase();
    if (value.length > 256 ||
        normalized == query ||
        !normalized.contains(query) ||
        !seen.add(normalized)) {
      continue;
    }
    suggestions.add(value);
    if (suggestions.length == 5) {
      break;
    }
  }
  return suggestions;
}
