import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/preferences.dart';

void main() {
  test('animated preview preference defaults to still and roundtrips only booleans', () {
    expect(validatedPreferences({})['animatePreviews'], false);
    expect(
      validatedPreferences({'animatePreviews': true})['animatePreviews'],
      true,
    );
    expect(
      validatedPreferences({'animatePreviews': 'true'})['animatePreviews'],
      false,
    );
  });
  test('download and provider preset preferences remain bounded and roundtrip safely', () {
    final saved = validatedPreferences({
      'downloadConcurrency': 999,
      'filenameTemplate': '{date}-{title}',
      'hybridPresets': {
        'Sky': ['nasa', 'nasa', '../private', 5],
        '': ['nasa'],
        'Broken': 'nasa',
      },
    });
    expect(saved['downloadConcurrency'], 4);
    expect(saved['filenameTemplate'], '{date}-{title}');
    expect(saved['hybridPresets'], {
      'Sky': ['nasa'],
    });
    expect(validatedPreferences(saved), saved);
    expect(
      validatedPreferences({'downloadConcurrency': -1})['downloadConcurrency'],
      1,
    );
    expect(
      validatedPreferences({
        'filenameTemplate': '../private',
      })['filenameTemplate'],
      '{provider}-{id}',
    );
  });
  test('blocked tags stay within the Engine request limits', () {
    List<Object?> tags(List<String> input) =>
        validatedPreferences({'blockedTags': input})['blockedTags'] as List;
    expect(tags(['ok', '浮' * 43]), ['ok']);
    expect(tags(List.generate(150, (n) => 'tag$n')), hasLength(100));
  });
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
