import 'dart:async';

class DecodeBusy implements Exception {}

class DecodeCancelled implements Exception {}

/// No waiting work is retained: mounted visible cards retry on capacity changes.
class PreviewPlaybackBudget {
  final _owners = <Object>{};
  final _listeners = <void Function()>{};
  bool _scheduled = false;
  int get active => _owners.length;
  bool acquire(Object owner) =>
      _owners.contains(owner) || (_owners.length < 2 && _owners.add(owner));
  void addListener(void Function() listener) {
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void release(Object owner) {
    if (!_owners.remove(owner) || _scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      for (final listener in List.of(_listeners)) {
        if (_listeners.contains(listener)) listener();
      }
    });
  }
}

class DecodeRequest {
  final _ready = Completer<bool>();
  DecodeBudget? _owner;
  bool _cancelled = false;
  void cancel() {
    _cancelled = true;
    final owner = _owner;
    if (owner != null && owner._waiting.remove(this)) {
      _ready.complete(false);
      owner._notifyCapacity();
    }
  }
}

/// Codec work is limited to two active calls and eight cancelable waiting calls.
class DecodeBudget {
  int _active = 0;
  final _waiting = <DecodeRequest>[];
  final _listeners = <void Function()>{};
  bool _notificationScheduled = false;
  int get active => _active;
  int get waiting => _waiting.length;
  void addCapacityListener(void Function() listener) {
    _listeners.add(listener);
  }

  void removeCapacityListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void cancelQueued() {
    for (final request in List.of(_waiting)) {
      request.cancel();
    }
  }

  void _notifyCapacity() {
    if (_notificationScheduled) return;
    _notificationScheduled = true;
    scheduleMicrotask(() {
      _notificationScheduled = false;
      for (final listener in List.of(_listeners)) {
        if (_listeners.contains(listener)) {
          listener();
        }
      }
    });
  }

  Future<T> run<T>(Future<T> Function() work, {DecodeRequest? request}) async {
    final ticket = request ?? DecodeRequest();
    if (ticket._owner != null) {
      throw StateError('A decode request cannot be reused');
    }
    ticket._owner = this;
    if (ticket._cancelled) throw DecodeCancelled();
    if (_active < 2) {
      _active++;
    } else {
      if (_waiting.length >= 8) throw DecodeBusy();
      _waiting.add(ticket);
      if (!await ticket._ready.future) throw DecodeCancelled();
    }
    try {
      if (ticket._cancelled) throw DecodeCancelled();
      return await work();
    } finally {
      if (_waiting.isEmpty) {
        _active--;
      } else {
        _waiting.removeAt(0)._ready.complete(true);
      }
      _notifyCapacity();
    }
  }
}
