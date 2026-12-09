import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yasomi_mobile/src/app.dart';
import 'package:yasomi_mobile/src/engine.dart';
import 'package:yasomi_mobile/src/media.dart';
import 'package:yasomi_mobile/src/post_images.dart';

class GalleryMediaEngine extends Engine {
  final requests = <String, String>{};
  final cancelled = <String>[];
  @override
  Future<List<Json>> providers() async => [];
  @override
  Future<Json> search(
    String query,
    String provider,
    int page, {
    bool safeOnly = true,
    List<String> excludedTags = const [],
    String? requestId,
  }) async => {};
  @override
  Future<Uint8List> mediaBytes(
    String url, {
    String provider = 'openverse',
    String? requestId,
  }) {
    requests[requestId ?? url] = url;
    return Completer<Uint8List>().future;
  }

  @override
  Future<void> cancelMedia(String requestId) async {
    cancelled.add(requestId);
  }
}

Json album() => {
  'provider': 'met',
  'id': 'album',
  'title': 'Museum album',
  'author': 'Reported artist',
  'license': 'CC0',
  'attribution': 'Museum attribution',
  'source_url': 'https://www.metmuseum.org/art/collection/search/100',
  'original_url': 'https://images.example.org/first.jpg',
  'preview_url': 'https://images.example.org/preview.jpg',
  'width': 1920,
  'height': 1080,
  'file_size': 100,
  'format': 'jpg',
  'download_allowed': true,
  'metadata': {
    'additional_images': [
      'https://images.example.org/second.jpg',
      'https://images.example.org/third.jpg',
    ],
  },
  '_sources': [
    {
      'provider': 'met',
      'id': 'album',
      'author': 'Reported artist',
      'license': 'CC0',
      'attribution': 'Museum attribution',
      'source_url': 'https://www.metmuseum.org/art/collection/search/100',
    },
    {
      'provider': 'openverse',
      'id': 'alias',
      'author': 'Other source credit',
      'license': 'CC BY 4.0',
      'attribution': 'Other attribution',
      'source_url': 'https://example.org/other-source',
    },
  ],
};

void main() {
  test('post URLs are declared, bounded, public and unique', () {
    final media = album();
    media['metadata'] = {
      'additional_images': [
        media['original_url'],
        'file:///private',
        'http://127.0.0.1/private',
        'https://user:password@example.org/private',
        {'access_token': 'not-an-image'},
        'https://images.example.org/second.jpg',
        'https://images.example.org/second.jpg',
      ],
    };
    expect(postImageUrls(media), [
      'https://images.example.org/first.jpg',
      'https://images.example.org/second.jpg',
    ]);
    media['metadata'] = {
      'additional_images': List.generate(
        80,
        (i) => 'https://images.example.org/$i.jpg',
      ),
    };
    expect(postImageUrls(media).length, 17);
    media['metadata'] = {
      'additional_images': [
        'https://images.example.org/${List.filled(4096, 'a').join()}',
      ],
    };
    expect(postImageUrls(media), ['https://images.example.org/first.jpg']);
  });

  test(
    'selected post image keeps credits and cannot grant download rights',
    () {
      final media = album();
      final selected = postImageDownloadMedia(
        media,
        'https://images.example.org/second.jpg',
      );
      expect(selected['original_url'], 'https://images.example.org/second.jpg');
      for (final field in [
        'provider',
        'id',
        'author',
        'license',
        'attribution',
        'source_url',
        '_sources',
      ]) {
        expect(selected[field], media[field]);
      }
      for (final field in ['width', 'height', 'file_size', 'format']) {
        expect(selected[field], isNull);
      }
      expect(media['original_url'], 'https://images.example.org/first.jpg');
      expect(
        postImageDownloadMedia({
          ...media,
          'download_allowed': false,
        }, 'https://images.example.org/second.jpg')['download_allowed'],
        false,
      );
      expect(
        () => postImageDownloadMedia(
          media,
          'https://example.org/not-in-post.jpg',
        ),
        throwsArgumentError,
      );
      final previewOnly = {
        ...media,
        'original_url': null,
        'metadata': <String, dynamic>{},
      };
      final preview = postImageUrls(previewOnly).single;
      expect(preview, media['preview_url']);
      expect(
        postImageDownloadMedia(previewOnly, preview)['download_allowed'],
        false,
      );
    },
  );

  testWidgets(
    'viewer post navigation preserves source credits and selected actions',
    (tester) async {
      tester.view.physicalSize = const Size(800, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? copied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final engine = GalleryMediaEngine();
      final first = album();
      final second = <String, dynamic>{
        ...album(),
        'id': 'next',
        'title': 'Next result',
        'original_url': 'https://images.example.org/next-result.jpg',
        'metadata': <String, dynamic>{},
      };
      Json? downloaded;
      Json? favorited;
      Json? collected;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(engine)],
          child: MaterialApp(
            home: MediaViewer(
              item: first,
              gallery: [first, second],
              download: (value) => downloaded = value,
              favorite: (value) => favorited = value,
              collection: (value) => collected = value,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Post image 1 of 3'), findsOneWidget);
      expect(find.text('1920 × 1080'), findsOneWidget);
      final oldJob = engine.requests.entries
          .firstWhere(
            (entry) => entry.value == 'https://images.example.org/first.jpg',
          )
          .key;
      await tester.tap(find.byKey(const ValueKey('next-post-image')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Post image 2 of 3'), findsOneWidget);
      expect(
        tester.widget<NativeMediaImage>(find.byType(NativeMediaImage)).url,
        'https://images.example.org/second.jpg',
      );
      expect(engine.cancelled, contains(oldJob));
      expect(find.text('1920 × 1080'), findsNothing);
      expect(find.text('Museum attribution'), findsOneWidget);
      await tester.ensureVisible(find.text('Copy image URL'));
      await tester.tap(find.text('Copy image URL'));
      await tester.pump();
      expect(copied, 'https://images.example.org/second.jpg');
      await tester.ensureVisible(find.text('Download'));
      await tester.tap(find.text('Download'));
      await tester.pump();
      expect(
        downloaded!['original_url'],
        'https://images.example.org/second.jpg',
      );
      expect(downloaded!['attribution'], 'Museum attribution');
      expect(downloaded!['_sources'], first['_sources']);
      await tester.ensureVisible(find.text('Toggle favorite'));
      await tester.tap(find.text('Toggle favorite'));
      await tester.pump();
      expect(favorited!['original_url'], first['original_url']);
      expect(favorited!['_sources'], first['_sources']);
      await tester.ensureVisible(find.text('Collection'));
      await tester.tap(find.text('Collection'));
      await tester.pump();
      expect(
        collected!['original_url'],
        'https://images.example.org/first.jpg',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pump();
      expect(find.text('Post image 3 of 3'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('next-post-image')))
            .onPressed,
        isNull,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('Next result'), findsOneWidget);
      expect(find.byKey(const ValueKey('post-image-position')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(find.text('Post image 1 of 3'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'replacing a viewed item resets post selection without stale URL',
    (tester) async {
      final engine = GalleryMediaEngine();
      Future<void> show(Json item) => tester.pumpWidget(
        ProviderScope(
          overrides: [engineProvider.overrideWithValue(engine)],
          child: MaterialApp(home: MediaViewer(item: item)),
        ),
      );
      await show(album());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('next-post-image')));
      await tester.pump();
      final replacement = <String, dynamic>{
        ...album(),
        'id': 'replacement',
        'original_url': 'https://images.example.org/replacement.jpg',
        'metadata': <String, dynamic>{},
      };
      await show(replacement);
      await tester.pump();
      expect(find.byKey(const ValueKey('post-image-position')), findsNothing);
      expect(
        tester.widget<NativeMediaImage>(find.byType(NativeMediaImage)).url,
        'https://images.example.org/replacement.jpg',
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
