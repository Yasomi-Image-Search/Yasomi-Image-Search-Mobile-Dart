import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/library_snapshot.dart';

Json media(String id, {String description = ''}) => {
  'provider': 'artic',
  'id': id,
  'title': 'Work $id',
  'source_url': 'https://www.artic.edu/artworks/$id',
  'description': description,
  'author': 'Reported creator',
  'license': 'CC0',
  'attribution': 'Keep the full credit $id',
};

Json snapshot(List<Json> rows) => {'version': 1, 'favorites': rows};

void main() {
  test('download DTO keeps selected provenance without sending a large presentation group', () {
    final selected = {...media('selected'), 'download_allowed': true};
    final grouped = {
      ...selected,
      '_matching_source_keys': ['artic:selected'],
      '_sources': List<Json>.generate(
        600,
        (i) => media('$i', description: 'x' * 1000),
      ),
      '_visually_similar': false,
    };
    expect(
      utf8.encode(jsonEncode(grouped)).length,
      greaterThan(maxNativeDownloadMediaBytes),
    );
    final packet = selectedDownloadMedia(grouped);
    expect(
      utf8.encode(jsonEncode(packet)).length,
      lessThan(maxNativeDownloadMediaBytes),
    );
    expect(packet['source_url'], selected['source_url']);
    expect(packet['author'], selected['author']);
    expect(packet['license'], selected['license']);
    expect(packet['attribution'], selected['attribution']);
    expect(packet.keys, isNot(contains('_sources')));
    expect(packet.keys, isNot(contains('_matching_source_keys')));
    expect((grouped['_sources'] as List).length, 600);
  });
  test('overlapping restores retain all distinct sources without duplicating plain records', () {
    final first = media('1');
    expect(mergeLibraryRecord(first, first), checkedLibraryRecord(first));
    final a = {...media('2'), 'provider': 'wikimedia'};
    final b = {...media('3'), 'provider': 'openverse'};
    final merged = mergeLibraryRecord(
      {
        ...first,
        '_sources': [first, a],
      },
      {
        ...first,
        '_sources': [first, b],
      },
    );
    expect(
      (merged['_sources'] as List).map((s) => (s as Json)['attribution']),
      [
        'Keep the full credit 1',
        'Keep the full credit 2',
        'Keep the full credit 3',
      ],
    );
    expect(mergeLibraryRecord(merged, merged), merged);
  });
  test('exported snapshot restores every source credit and valid cover', () {
    final first = media('1');
    final alternate = {...media('2'), 'provider': 'wikimedia'};
    final result = publicLibrarySnapshot({
      ...snapshot([
        {
          ...first,
          '_sources': [first, alternate],
        },
      ]),
      'collections': {
        'Gallery': ['artic:1'],
      },
      'collectionCovers': {'Gallery': 'artic:1'},
      'preferences': {
        'downloadConcurrency': 3,
        'queryHistory': ['private-query-marker'],
        'access_token': 'secret',
      },
    });
    final encoded = jsonEncode(result);
    expect(
      utf8.encode(encoded).length,
      lessThanOrEqualTo(maxLibrarySnapshotBytes),
    );
    expect(publicLibrarySnapshot(jsonDecode(encoded) as Json), result);
    final credits =
        ((result['favorites'] as List).single as Json)['_sources'] as List;
    expect(credits.length, 2);
    expect(credits.map((s) => (s as Json)['attribution']), [
      'Keep the full credit 1',
      'Keep the full credit 2',
    ]);
    expect(encoded, isNot(contains('private-query-marker')));
    expect(encoded, isNot(contains('secret')));
    expect(result['collectionCovers'], {'Gallery': 'artic:1'});
  });

  test(
    'individually valid snapshots cannot merge past the aggregate byte budget',
    () {
      final rows = List<Json>.generate(
        560,
        (i) => media('$i', description: 'x' * 16000),
      );
      final left = publicLibrarySnapshot(snapshot(rows.take(280).toList()));
      final right = publicLibrarySnapshot(snapshot(rows.skip(280).toList()));
      final original = jsonEncode(left);
      expect(
        () => publicLibrarySnapshot(
          snapshot([
            ...(left['favorites'] as List).cast<Json>(),
            ...(right['favorites'] as List).cast<Json>(),
          ]),
        ),
        throwsFormatException,
      );
      expect(jsonEncode(left), original);
      expect(publicLibrarySnapshot(jsonDecode(original) as Json), left);
    },
  );

  test('known scalar fields cannot smuggle nested secret objects', () {
    for (final field in [
      'file_size',
      'format',
      'media_type',
      'rating',
      'download_allowed',
    ]) {
      final malformed = {
        ...media('1'),
        field: {'refresh_token': 'must-not-copy'},
      };
      expect(permittedLibraryMedia(malformed), isFalse);
      expect(publicLibraryRecord(malformed), isNull);
      expect(
        () => publicLibrarySnapshot(snapshot([malformed])),
        throwsFormatException,
      );
    }
    expect(
      () => publicLibrarySnapshot(
        snapshot([media('1', description: 'x' * 65537)]),
      ),
      throwsFormatException,
    );
  });

  test(
    'rejected items cannot become cover members or silently lose source credit',
    () {
      final original = snapshot([media('1')]);
      final before = jsonEncode(original);
      expect(
        () => publicLibrarySnapshot({
          ...original,
          'collections': {
            'Gallery': ['artic:1'],
          },
          'collectionCovers': {'Gallery': 'artic:missing'},
        }),
        throwsFormatException,
      );
      expect(
        () => publicLibrarySnapshot({
          ...original,
          'collections': {'Gallery': []},
          'collectionCovers': {'Gallery': 'artic:1'},
        }),
        throwsFormatException,
      );
      expect(
        () => publicLibrarySnapshot(
          snapshot([
            {
              ...media('1'),
              '_sources': [
                media('1'),
                {...media('2'), 'provider': 'pinterest'},
              ],
            },
          ]),
        ),
        throwsFormatException,
      );
      expect(jsonEncode(original), before);
    },
  );
}
