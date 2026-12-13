import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/accounts.dart';

import 'accounts_test.dart' show MemoryCredentials;

class ImageTransport implements AccountImageTransport {
  final active = <String>{};
  final cancelled = <String>{};
  final started = Completer<void>();
  final response = Completer<Uint8List>();
  int fetches = 0;
  @override
  void register(String job) {
    active.add(job);
  }

  @override
  void cancel(String job) {
    cancelled.add(job);
  }

  @override
  void discard(String job) {
    active.remove(job);
  }

  @override
  Future<Uint8List> bytes(String url, String job) {
    if (cancelled.contains(job)) return Future.error(StateError('Cancelled'));
    fetches++;
    started.complete();
    return response.future;
  }
}

class DelayedReadCredentials extends MemoryCredentials {
  DelayedReadCredentials(super.values);
  final pendingRead = Completer<String?>();
  @override
  Future<String?> read({required String key}) => pendingRead.future;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('disconnect during secure-read preflight cancels and discards without private image networking', () async {
    final id = 'e' * 64;
    final vault = DelayedReadCredentials({'pinterest:$id': 'session-secret'});
    final transport = ImageTransport();
    final backend = NativeAccountBackend(
      vault: vault,
      imageTransport: transport,
    );
    final image = backend.image(
      id,
      'https://i.pinimg.com/avatar.jpg',
      'private-before-read',
    );
    expect(transport.active, {'private-before-read'});
    final rejected = expectLater(image, throwsStateError);
    await backend.disconnect(id);
    vault.pendingRead.complete('old-session-secret');
    await rejected;
    expect(transport.fetches, 0);
    expect(transport.active, isEmpty);
    expect(vault.values, isEmpty);
    expect(vault.writes, 0);
  });
  test(
    'disconnect suppresses late private bytes from an already-started image',
    () async {
      final id = 'f' * 64;
      final vault = MemoryCredentials({'pinterest:$id': 'session-secret'});
      final transport = ImageTransport();
      final backend = NativeAccountBackend(
        vault: vault,
        imageTransport: transport,
      );
      final image = backend.image(
        id,
        'https://i.pinimg.com/avatar.jpg',
        'private-after-start',
      );
      final rejected = expectLater(image, throwsStateError);
      await transport.started.future;
      await backend.disconnect(id);
      transport.response.complete(Uint8List.fromList([1, 2, 3]));
      await rejected;
      expect(transport.cancelled, contains('private-after-start'));
      expect(transport.active, isEmpty);
      expect(vault.values, isEmpty);
    },
  );
}
