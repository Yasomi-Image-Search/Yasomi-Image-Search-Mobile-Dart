import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/engine.dart';

void main() {
  test(
    'browser links reject numeric host aliases before external navigation',
    () {
      for (final host in [
        '127.1',
        '0177.1',
        '0x7f.1',
        '127.0.01',
        '127.0.0x1',
        '2130706433',
        '0x7f000001',
        '017700000001',
        '127.0x',
        '127.1.',
        '%31%32%37.1',
        '１２７.１',
        '１２７。１',
        '１２７．１',
        '１２７｡１',
        '①②⑦.①',
        '𝟙𝟚𝟟.𝟙',
        '%EF%BC%91%EF%BC%92%EF%BC%97.1',
        'localhost',
        'host.local',
        'host.localhost',
        '[::1]',
        'example..org',
        '%65xample.org',
      ]) {
        expect(publicHttps('https://$host/image'), isNull, reason: host);
      }
    },
  );
  test('ASCII DNS hosts, explicit punycode and Unicode paths retain their original target', () {
    for (final value in [
      'https://commons.wikimedia.org/wiki/Moon',
      'https://www.artic.edu/artworks/123',
      'https://xn--bcher-kva.example/kunst',
      'https://example.org/艺术?q=月',
    ]) {
      expect(publicHttps(value)?.host, Uri.parse(value).host);
      expect(publicHttps(value)?.path, Uri.parse(value).path);
    }
  });
}
