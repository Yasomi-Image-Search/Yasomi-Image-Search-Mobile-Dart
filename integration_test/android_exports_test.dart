import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:yasomi_mobile/src/download_exports.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android scoped gallery and FileProvider export preserve verified bytes',
    (tester) async {
      if (!Platform.isAndroid) {
        throw StateError('This native test requires Android');
      }
      final root = Directory(
        '${(await getApplicationDocumentsDirectory()).path}/Yasomi',
      );
      final directory = Directory.fromUri(root.uri.resolve('artic/'));
      await directory.create(recursive: true);
      // Generated two-frame fixture, explicitly not live provider content.
      final source = File(
        '${directory.path}/yasomi-ci-${DateTime.now().microsecondsSinceEpoch}.gif',
      );
      await source.writeAsBytes(
        base64Decode(
          'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAAh+QQBAAAAACwAAAAAAQABAAACAUQAOw==',
        ),
      );
      final legacy = File('${root.path}/legacy-${source.uri.pathSegments.last}');
      final outside = File('${root.parent.path}/outside-${source.uri.pathSegments.last}');
      await legacy.writeAsBytes(await source.readAsBytes());
      await outside.writeAsBytes(await source.readAsBytes());
      final job = <String, dynamic>{
        'id': 'ci-export',
        'status': 'Complete',
        'path': source.path,
        'sha256':
            'c2e0b8151788241a8469e37f7626eb4ca90a89ac6a2336d281e2ca3246768336',
        'media': <String, dynamic>{
          'provider': 'artic',
          'id': 'generated-fixture',
          'title': 'Generated CI fixture',
          'author': 'Yasomi fixture authors',
          'license': 'CC0',
          'attribution': 'Generated test bytes; not provider content',
          'download_allowed': true,
          'source_url': 'https://example.org/generated-test-fixture',
        },
      };
      final channel = AndroidDownloadExports.channel;
      String? gallery;
      try {
        final saved = await AndroidDownloadExports().export(job, share: false);
        expect(saved['status'], 'saved');
        gallery = saved['uri'] as String;
        expect(Uri.parse(gallery).scheme, 'content');
        final actual = await channel.invokeMapMethod<String, dynamic>(
          'inspectTestExport',
          {'uri': gallery},
        );
        expect(actual?['sha256'], job['sha256']);
        expect(actual?['bytes'], await source.length());
        expect(actual?['relative_path'], 'Pictures/Yasomi/artic/');
        final prepared = await channel.invokeMapMethod<String, dynamic>(
          'prepareShare',
          downloadExportArguments(job),
        );
        expect(
          Uri.parse(prepared!['uri'] as String).authority,
          'org.yasomi.yasomi_mobile.downloads',
        );
        expect(prepared['read_grant'], false);
        final sharedBytes = await channel.invokeMapMethod<String, dynamic>(
          'inspectTestExport',
          {'uri': prepared['uri']},
        );
        expect(sharedBytes?['sha256'], job['sha256']);
        final legacyShare = await channel.invokeMapMethod<String, dynamic>(
          'prepareShare',
          downloadExportArguments({...job, 'path': legacy.path}),
        );
        final legacyBytes = await channel.invokeMapMethod<String, dynamic>(
          'inspectTestExport',
          {'uri': legacyShare!['uri']},
        );
        expect(legacyBytes?['sha256'], job['sha256']);
        for (final invalid in [
          {...downloadExportArguments(job), 'provider': '../artic'},
          {...downloadExportArguments(job), 'provider': 'met'},
          {...downloadExportArguments(job), 'sha256': '0' * 64},
          {...downloadExportArguments(job), 'path': gallery},
          {
            ...downloadExportArguments(job),
            'path': outside.path,
          },
        ]) {
          await expectLater(
            channel.invokeMethod<Object?>('saveGallery', invalid),
            throwsA(isA<Exception>()),
          );
        }
        // Actual OS chooser launch; no recipient selection or delivery is claimed.
        final launched = await AndroidDownloadExports().export(
          job,
          share: true,
        );
        expect(launched['status'], 'chooser_launched');
        expect(launched['read_grant'], true);
      } finally {
        if (gallery != null) {
          final removed = await channel.invokeMapMethod<String, dynamic>(
            'deleteTestExport',
            {'uri': gallery},
          );
          expect(removed?['deleted'], true);
        }
        await source.delete();
        await legacy.delete();
        await outside.delete();
      }
    },
  );
}
