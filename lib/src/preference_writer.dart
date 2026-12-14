import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One active write and one coalesced latest snapshot; independent of native effects.
class PreferenceWriter {
  PreferenceWriter(this.store);
  final SharedPreferences store;
  Map<String, Object?>? _pending;
  Completer<bool>? _pendingResult;
  bool _running = false;
  bool _cacheTrusted = true;

  Future<bool> write(Map<String, Object?> values) {
    _pending = Map.of(values);
    final result = _pendingResult ??= Completer<bool>();
    if (!_running) {
      _running = true;
      scheduleMicrotask(_drain);
    }
    return result.future;
  }

  Future<void> _drain() async {
    while (_pending != null) {
      final values = _pending!;
      final result = _pendingResult!;
      _pending = null;
      _pendingResult = null;
      result.complete(await _persist(values));
    }
    _running = false;
  }

  Object? _copy(Object? value) =>
      value is List ? List<String>.from(value) : value;
  bool _same(Object? a, Object? b) =>
      a is List && b is List ? listEquals(a, b) : a == b;
  Future<bool> _set(String key, Object? value) => switch (value) {
    null => store.remove(key),
    bool value => store.setBool(key, value),
    int value => store.setInt(key, value),
    String value => store.setString(key, value),
    List<String> value => store.setStringList(key, value),
    _ => throw ArgumentError('Unsupported local preference value'),
  };

  Future<bool> _persist(Map<String, Object?> values) async {
    final before = <String, Object?>{};
    final touched = <String>[];
    try {
      if (!_cacheTrusted) {
        await store.reload();
        _cacheTrusted = true;
      }
      for (final key in values.keys) {
        before[key] = _copy(store.get(key));
      }
      for (final entry in values.entries) {
        if (_same(before[entry.key], entry.value)) {
          continue;
        }
        touched.add(entry.key);
        if (!await _set(entry.key, entry.value)) {
          throw StateError('Local preference write failed');
        }
      }
      return true;
    } catch (_) {
      _cacheTrusted = false;
      // Legacy SharedPreferences has no multi-key transaction; restore what we can.
      for (final key in touched.reversed) {
        try {
          await _set(key, before[key]);
        } catch (_) {
          /* Reload actual storage below. */
        }
      }
      try {
        await store.reload();
        _cacheTrusted = true;
      } catch (_) {
        /* Refuse another write until a later reload succeeds. */
      }
      return false;
    }
  }
}
