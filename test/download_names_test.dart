import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/download_names.dart';

void main() {
  test('templates affect safe names while preserving format and unique job identity', () {
    final name = downloadFilename(
      {
        'provider': 'openverse',
        'id': '../1',
        'title': 'Moon: a/b',
        'format': 'image/jpeg',
      },
      '{date}-{title}-{id}.{ext}',
      DateTime.utc(2026, 12, 5),
      'job7',
    );
    expect(name, '2026-12-05-Moon_-a_b-.._1-job7.jpg');
    expect(
      () => validatedFilenameTemplate('../{title}'),
      throwsFormatException,
    );
    expect(() => validatedFilenameTemplate('{unknown}'), throwsFormatException);
  });
  test('long Unicode titles stay under the native180-byte filename budget', () {
    final name = downloadFilename(
      {'provider': 'nasa', 'id': '1', 'title': '🌕' * 100, 'format': 'png'},
      '{title}-{title}',
      DateTime.utc(2026),
      'job8',
    );
    expect(utf8.encode(name).length, lessThanOrEqualTo(180));
    expect(name.endsWith('-job8.png'), isTrue);
    expect(name.contains('/'), isFalse);
  });
}
