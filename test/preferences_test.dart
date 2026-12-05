import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/preferences.dart';

void main() {
  test('preference backups accept only bounded nonsensitive settings', () {
    final restored = validatedPreferences({
      'privateSearch': false,
      'safeOnly': 'false',
      'cardWidth': 999999,
      'cacheMiB': -1,
      'cacheTTL': 999999,
      'providerOrder': ['nasa', 'nasa', '../private', 5],
      'queryHistory': ['private-query'],
      'access_token': 'secret',
      'downloadDirectory': 'untrusted-path',
    });
    expect(restored['privateSearch'], isFalse);
    expect(restored['safeOnly'], isTrue);
    expect(restored['cardWidth'], 480);
    expect(restored['cacheMiB'], 0);
    expect(restored['cacheTTL'], 86400);
    expect(restored['providerOrder'], ['nasa']);
    expect(restored.keys, isNot(contains('access_token')));
    expect(restored.keys, isNot(contains('queryHistory')));
    expect(restored.keys, isNot(contains('downloadDirectory')));
  });
}
