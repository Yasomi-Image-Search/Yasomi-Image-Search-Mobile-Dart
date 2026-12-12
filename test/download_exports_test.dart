import 'package:flutter_test/flutter_test.dart';
import 'package:yasomi_mobile/src/download_exports.dart';

void main() {
  final public = <String, dynamic>{
    'provider': 'artic',
    'id': '1',
    'title': 'Work',
    'author': 'Creator',
    'license': 'CC0',
    'attribution': 'Required credit',
    'source_url': 'https://www.artic.edu/artworks/1',
    'download_allowed': true,
  };
  final job = <String, dynamic>{
    'status': 'Complete',
    'path': '/app/Yasomi/work.jpg',
    'sha256': 'a' * 64,
    'media': public,
  };
  test(
    'export preserves source attribution and separates URI from file path',
    () {
      final args = downloadExportArguments(job);
      expect(args['provider'], 'artic');
      expect(args['caption'], contains('Required credit'));
      expect(args['caption'], contains('https://www.artic.edu/artworks/1'));
      expect(args['caption'], contains('Creator · CC0'));
      expect(
        () => downloadExportArguments({...job, 'path': 'content://media/1'}),
        throwsFormatException,
      );
      for (final provider in ['../artic', 'nasa', 'con']) {
        expect(
          () => downloadExportArguments({
            ...job,
            'media': {...public, 'provider': provider},
          }),
          throwsFormatException,
        );
      }
      expect(
        () => downloadExportArguments({...job, 'status': 'Downloading'}),
        throwsFormatException,
      );
      expect(
        () => downloadExportArguments({...job, 'sha256': 'invalid'}),
        throwsFormatException,
      );
      expect(
        () => downloadExportArguments({
          ...job,
          'media': {...public, 'provider': 'pinterest'},
        }),
        throwsFormatException,
      );
      expect(
        () => downloadExportArguments({
          ...job,
          'media': {...public, 'download_allowed': false},
        }),
        throwsFormatException,
      );
    },
  );
}
