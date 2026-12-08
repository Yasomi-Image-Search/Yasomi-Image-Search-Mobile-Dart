import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/filters.dart';

void main() {
  test('creator filter uses the native UTF-8 byte limit', () {
    final han = List.filled(85, '漢').join();
    expect(localFilterInput({'author_contains': han})['author_contains'], han);
    expect(
      localFilterInput({'author_contains': '${han}a'})['author_contains'],
      '${han}a',
    );
    expect(
      () => localFilterInput({'author_contains': '${han}漢'}),
      throwsFormatException,
    );
    expect(
      () => localFilterInput({'author_contains': '${han}ab'}),
      throwsFormatException,
    );
  });
  test('local filters normalize typed values without inventing metadata', () {
    final filter = localFilterInput(
      {
        'min_width': '1024',
        'min_aspect': '1.5',
        'author_contains': ' Ada ',
        'published_from': '2024-02-29',
      },
      orientation: 'landscape',
      format: 'jpg',
      reusableOnly: true,
    );
    expect(filter, {
      'min_width': 1024,
      'min_aspect': 1.5,
      'author_contains': 'Ada',
      'published_from': '2024-02-29',
      'orientation': 'landscape',
      'formats': ['jpg'],
      'reusable_only': true,
    });
  });
  test('local filters reject nonfinite ratios and invalid calendar bounds', () {
    expect(
      () => localFilterInput({'min_aspect': 'NaN'}),
      throwsFormatException,
    );
    expect(() => localFilterInput({'min_width': '0'}), throwsFormatException);
    expect(
      () => localFilterInput({'published_from': '2023-02-29'}),
      throwsFormatException,
    );
    expect(
      () => localFilterInput({
        'published_from': '2026-02-01',
        'published_until': '2026-01-01',
      }),
      throwsFormatException,
    );
  });
}
