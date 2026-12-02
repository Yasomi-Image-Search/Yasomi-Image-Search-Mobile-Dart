import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Android secrets are encrypted using Keystore-backed key material. No fallback.
class CredentialStore {
  const CredentialStore();
  static const _vault = FlutterSecureStorage(
    aOptions: AndroidOptions(
      resetOnError: false,
      storageNamespace: 'yasomi_pinterest',
    ),
  );
  Future<String?> read({required String key}) => _vault.read(key: key);
  Future<void> write({required String key, required String value}) =>
      _vault.write(key: key, value: value);
  Future<void> delete({required String key}) => _vault.delete(key: key);
}
