import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/private_account_rows.dart';

void main() {
  test('private projection preserves declared text and pinimg preview but excludes secrets and unsafe URLs', () {
    final row = privateAccountRow({
      'id': '123',
      'title': 'Private fixture',
      'description': 'Full private description',
      'access_token': 'do-not-copy',
      'owner': {'username': 'owner', 'refresh_token': 'never-copy'},
      'media': {
        'images': {
          '150x150': {'url': 'https://i.pinimg.com/150x150/fixture.jpg'},
        },
      },
    });
    expect(row['preview_url'], 'https://i.pinimg.com/150x150/fixture.jpg');
    expect(row['owner_username'], 'owner');
    expect(jsonEncode(row), isNot(contains('do-not-copy')));
    expect(jsonEncode(row), isNot(contains('never-copy')));
    expect(permittedLibraryMedia({...row, 'provider': 'pinterest'}), isFalse);
    for (final url in [
      'https://i.pinimg.com.evil.example/a',
      'http://i.pinimg.com/a',
      'https://127.0.0.1/a',
      'https://user@i.pinimg.com/a',
    ]) {
      expect(privateImageUrl(url), isNull);
    }
  });
  test('private account paging keeps a bounded moving window without mutating rejected state', () {
    final rows = privateAccountWindow(
      [],
      List<Json>.generate(600, (i) => {'id': '$i', 'title': 'Private $i'}),
    );
    expect(rows.length, 300);
    expect(rows.first['id'], '300');
    final before = jsonEncode(rows);
    expect(
      () => privateAccountWindow(rows, [
        {
          'id': 'bad',
          'description': {'access_token': 'secret'},
        },
      ]),
      throwsFormatException,
    );
    expect(jsonEncode(rows), before);
    final large = privateAccountWindow(
      [],
      List<Json>.generate(100, (i) => {'id': '$i', 'description': 'x' * 65536}),
    );
    expect(
      utf8.encode(jsonEncode(large)).length,
      lessThanOrEqualTo(2 * 1024 * 1024),
    );
  });
}
