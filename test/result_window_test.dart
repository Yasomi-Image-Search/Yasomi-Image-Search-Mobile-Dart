import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/result_window.dart';
import 'package:yasomi_mobile/src/engine.dart';

void main() {
  Json row(String provider, int id) => {
    'provider': provider,
    'id': '$id',
    'title': 'Work $id',
  };
  test(
    'a late source retains its fair share and further pages remain usable',
    () {
      final old = List<Json>.generate(6, (i) => row('nasa', i));
      final late = resultWindow(
        old,
        [row('artic', 1)],
        {'nasa', 'artic'},
        maxRecords: 6,
      );
      expect(late.where((item) => item['provider'] == 'artic'), hasLength(1));
      expect(
        late
            .where((item) => item['provider'] == 'nasa')
            .map((item) => item['id']),
        ['3', '4', '5'],
      );
      final more = resultWindow(
        late,
        [row('nasa', 6), row('nasa', 7)],
        {'nasa', 'artic'},
        maxRecords: 6,
      );
      expect(
        more
            .where((item) => item['provider'] == 'nasa')
            .map((item) => item['id']),
        ['5', '6', '7'],
      );
      expect(more.any((item) => item['provider'] == 'artic'), isTrue);
    },
  );
  test('metadata bytes are bounded independently of result count', () {
    final kept = resultWindow(
      [],
      [
        {...row('nasa', 1), 'description': 'x' * 1000},
        row('nasa', 2),
      ],
      {'nasa'},
      maxMetadataBytes: 120,
    );
    expect(kept.map((item) => item['id']), ['2']);
  });
}
