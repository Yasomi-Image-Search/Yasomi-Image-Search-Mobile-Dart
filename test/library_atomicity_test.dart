import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';

import 'library_snapshot_test.dart' show media;
import 'widget_test.dart' show FakeEngine;

void main() {
  testWidgets(
    'rejected merges and additions preserve storage; valid export restores on a fresh client',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('yasomi-library-safety-'),
      ))!;
      addTearDown(() async {
        expect(root.parent.absolute.path, Directory.systemTemp.absolute.path);
        await tester.runAsync(() => root.delete(recursive: true));
      });
      final left = List<Json>.generate(
        280,
        (i) => media('$i', description: 'x' * 16000),
      );
      final right = List<Json>.generate(
        280,
        (i) => media('${i + 280}', description: 'x' * 16000),
      );
      SharedPreferences.setMockInitialValues({
        'favorites': left.map(jsonEncode).toList(),
        'collections': jsonEncode({
          'Gallery': ['artic:0'],
        }),
        'collectionCovers': jsonEncode({'Gallery': 'artic:0'}),
      });
      final engine = FakeEngine();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(engine)],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      dynamic state = tester.state(find.byType(YasomiApp));
      final before = jsonEncode(state.librarySnapshot());
      final prefs = await SharedPreferences.getInstance();
      final diskBefore = prefs.getStringList('favorites');
      final incoming = File('${root.path}/incoming.json');
      await tester.runAsync(
        () => incoming.writeAsString(
          jsonEncode({
            'version': 1,
            'favorites': right,
            'collections': {
              'New': ['artic:280'],
            },
            'collectionCovers': {'New': 'artic:280'},
          }),
        ),
      );
      await tester.runAsync(
        () => expectLater(
          state.importLibrary(incoming.path, engine: engine) as Future<void>,
          throwsFormatException,
        ),
      );
      expect(jsonEncode(state.librarySnapshot()), before);
      expect(prefs.getStringList('favorites'), diskBefore);
      expect(
        prefs.getString('collectionCovers'),
        jsonEncode({'Gallery': 'artic:0'}),
      );
      final malformed = {
        ...media('bad'),
        'file_size': {'refresh_token': 'must-not-copy'},
      };
      state.favorite(malformed);
      await tester.pumpAndSettle();
      expect(jsonEncode(state.librarySnapshot()), before);
      expect(state.storageError, contains('invalid'));
      await tester.runAsync(
        () => incoming.writeAsString(
          jsonEncode({
            'version': 1,
            'favorites': [malformed],
            'collections': {
              'New': ['artic:bad'],
            },
            'collectionCovers': {'New': 'artic:bad'},
          }),
        ),
      );
      await tester.runAsync(
        () => expectLater(
          state.importLibrary(incoming.path, engine: engine) as Future<void>,
          throwsFormatException,
        ),
      );
      expect(jsonEncode(state.librarySnapshot()), before);
      await tester.runAsync(
        () => incoming.writeAsString(
          '{"refresh_token":"private-token-fragment",broken',
        ),
      );
      await tester.runAsync(
        () => expectLater(
          state.importLibrary(incoming.path, engine: engine) as Future<void>,
          throwsA(
            isA<FormatException>().having(
              (error) => error.toString(),
              'safe message',
              allOf(
                contains('not valid UTF-8 JSON'),
                isNot(contains('private-token-fragment')),
              ),
            ),
          ),
        ),
      );
      expect(jsonEncode(state.librarySnapshot()), before);
      final exported = (await tester.runAsync(
        () async => await state.exportLibrary(destination: root) as String,
      ))!;
      await tester.pumpWidget(const SizedBox.shrink());
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(engine)],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      state = tester.state(find.byType(YasomiApp));
      await tester.runAsync(() async {
        await state.importLibrary(exported, engine: engine);
      });
      await tester.pumpAndSettle();
      expect(jsonEncode(state.librarySnapshot()), before);
      state.favorite(media('0'));
      await tester.pumpAndSettle();
      expect(state.isFavorite(media('0')), isFalse);
      expect((state.favorites as Map).containsKey('artic:0'), isTrue);
      expect((state.collections as Map)['Gallery'], {'artic:0'});
      expect(state.collectionCovers, {'Gallery': 'artic:0'});
      final withoutFavorite = await state.save() as bool;
      expect(withoutFavorite, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(engine)],
          child: const YasomiApp(),
        ),
      );
      await tester.pumpAndSettle();
      state = tester.state(find.byType(YasomiApp));
      expect(state.isFavorite(media('0')), isFalse);
      expect((state.collections as Map)['Gallery'], {'artic:0'});
      expect(state.collectionCovers, {'Gallery': 'artic:0'});
    },
  );
}
