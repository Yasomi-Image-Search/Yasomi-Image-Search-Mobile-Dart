part of 'app.dart';

/// Explicit opt-in instrumentation, using the same native engine, widgets and
/// persistence/download controllers as the application. Normal launches skip it.
extension _NativeWorkflowBenchmark on _YasomiAppState {
  Future<void> _benchmarkFrame(
    Directory root,
    String name, {
    GlobalKey? mediaKey,
  }) async {
    if (mediaKey != null) {
      bool ready() {
        var decoded = false;
        void visit(Element element) {
          final widget = element.widget;
          if (widget is RawImage && widget.image != null) decoded = true;
          element.visitChildren(visit);
        }

        final context = mediaKey.currentContext;
        if (context is Element) visit(context);
        return decoded;
      }

      final wait = Stopwatch()..start();
      while (!ready() && wait.elapsed < const Duration(seconds: 20)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!ready()) {
        throw StateError(
          'No decoded $name image was available for graphical evidence',
        );
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await WidgetsBinding.instance.endOfFrame;
    final boundary =
        _capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory = Directory('${root.path}/screenshots');
      await directory.create(recursive: true);
      await File('${directory.path}/${Platform.operatingSystem}-$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  }

  Future<void> _runBenchmark() async {
    final output = File(widget.benchmarkOutput!).absolute;
    final metrics = <String, dynamic>{
      'workload': 'Openverse moon, safeOnly=true, 20 results, thumbnail, viewer, favorite, collection, permitted download, backup/restore, local history',
      'schema_version': 2,
      'workload_id': 'yasomi-openverse-moon-full-v1',
      'controller_workflow': true,
      'metric_definitions': {
        'search_first_response_ms': 'Elapsed from search request start until the client receives normalized results, before UI publication.',
        'search_first_thumbnail_bytes_ms': 'Elapsed from search request start until encoded thumbnail bytes reach the client, before image decoding or painting.',
        'search_first_thumbnail_ms': 'Legacy alias for search_first_thumbnail_bytes_ms; it does not measure decode or first paint.',
        'capture_settle_ms_per_frame': 'Fixed delay after decoded-widget readiness (or home readiness), before screenshot capture; included in total process workload.',
      },
      'engine_initialize_ms': widget.engineInitializeMs,
      'gpu_memory': 'unavailable',
      'memory_caveat': 'Process RSS includes runtime/native libraries. Codec caches are not a hard memory cap.',
      'capture_settle_ms_per_frame': 350,
    };
    Directory? temporary;
    var status = 0;
    try {
      await output.parent.create(recursive: true);
      final ready = Stopwatch()..start();
      while (prefs == null &&
          storageError == null &&
          ready.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      if (prefs == null) {
        throw StateError('Isolated real preferences unavailable');
      }
      final engine = NativeEngine();
      await engine.providers();
      await _benchmarkFrame(output.parent, 'home');
      final query = Stopwatch()..start();
      final response = await engine.search('moon', 'openverse', 1);
      final responseReceivedMs = query.elapsedMilliseconds;
      metrics['search_provider_errors'] = response['errors'];
      metrics['search_attempts'] = 1;
      metrics['search_first_response_ms'] = responseReceivedMs;
      if ((response['errors'] as List).isNotEmpty) {
        throw StateError('Live Openverse query failed');
      }
      final results = (response['results'] as List)
          .cast<Json>()
          .take(20)
          .toList();
      if (results.length != 20) throw StateError('Expected 20 actual results');
      final groups = await engine.present(results, 'moon', 'balanced', [
        'openverse',
      ]);
      final rows = groups
          .map(
            (group) => <String, dynamic>{
              ...(group['representative'] as Json),
              '_sources': group['sources'],
            },
          )
          .toList();
      final first = results.firstWhere(
        (item) => publicHttps(item['preview_url'] as String?) != null,
      );
      final thumbnail = await engine.mediaBytes(
        first['preview_url'] as String,
        provider: first['provider'] as String,
      );
      final thumbnailBytesReceivedMs = query.elapsedMilliseconds;
      metrics.addAll({
        'results': results.length,
        'search_first_thumbnail_bytes_ms': thumbnailBytesReceivedMs,
        'search_first_thumbnail_ms': thumbnailBytesReceivedMs,
        'thumbnail_bytes': thumbnail.length,
      });
      final searchMedia = GlobalKey();
      unawaited(
        _navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (context) => Scaffold(
              appBar: AppBar(
                title: const Text('Openverse · moon · live workflow'),
              ),
              body: MediaGrid(
                key: searchMedia,
                items: rows,
                favorite: favorite,
                isSaved: isFavorite,
                favoriteError: () => storageError,
                downloadError: () => storageError,
                collection: (item) => addToCollection(context, item),
                enqueue: (item) => queueDownload(item, engine),
                saved: favoriteKeys.toSet(),
                cardWidth: cardWidth,
              ),
            ),
          ),
        ),
      );
      await _benchmarkFrame(output.parent, 'search', mediaKey: searchMedia);
      final viewerMedia = GlobalKey();
      unawaited(
        _navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (context) => MediaViewer(
              key: viewerMedia,
              item: first,
              gallery: results,
              favorite: favorite,
              isSaved: isFavorite,
              favoriteError: () => storageError,
              downloadError: () => storageError,
              collection: (item) => addToCollection(context, item),
              enqueue: (item) => queueDownload(item, engine),
            ),
          ),
        ),
      );
      await _benchmarkFrame(output.parent, 'viewer', mediaKey: viewerMedia);
      _navigator.currentState!.pop();
      favorite(first);
      final identity = '${first['provider']}:${first['id']}';
      _updateBenchmarkState(() {
        collections['Live benchmark'] = {identity};
        collectionCovers['Live benchmark'] = identity;
        privateSearch = false;
      });
      recordQuery('moon');
      await save();
      await prefs!.reload();
      if (prefs!.getStringList('favorites')?.isEmpty != false ||
          prefs!.getStringList('queryHistory')?.contains('moon') != true) {
        throw StateError('Real preference persistence failed');
      }
      temporary = await output.parent.createTemp('yasomi-benchmark-data-');
      downloadDirectory = temporary.path;
      final downloadable = results.firstWhere(
        (item) => item['download_allowed'] == true,
      );
      final downloadWatch = Stopwatch()..start();
      if (!await queueDownload(downloadable, engine)) {
        throw StateError(
          storageError ?? 'The permitted download was not queued',
        );
      }
      while (downloads.first['status'] == 'Queued' ||
          downloads.first['status'] == 'Downloading') {
        if (downloadWatch.elapsed > const Duration(seconds: 35)) {
          await cancelJob(downloads.first, engine);
          throw StateError('Permitted download exceeded workflow timeout');
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (downloads.first['status'] != 'Complete') {
        metrics['download_error'] = downloads.first['error'];
        metrics['download_status'] = downloads.first['status'];
        metrics['download_provider'] = downloadable['provider'];
        metrics['download_media_id'] = downloadable['id'];
        throw StateError('Permitted download failed');
      }
      final downloaded = File(downloads.first['path'] as String);
      if (!await downloaded.exists() || await downloaded.length() == 0) {
        throw StateError('Downloaded file missing');
      }
      if (!await FileSystemEntity.identical(
        downloaded.parent.path,
        providerDownloadDirectory(
          await downloadRoot(),
          downloadable['provider'],
        ),
      )) {
        throw StateError(
          'The completed download did not use its provider folder',
        );
      }
      metrics['download_provider_directory'] = true;
      if (Platform.isAndroid) {
        final before = await downloaded.readAsBytes();
        var duplicateRejected = false;
        try {
          await engine.download(
            downloadable,
            downloaded.parent.path,
            downloaded.uri.pathSegments.last,
            'duplicate-${DateTime.now().microsecondsSinceEpoch}',
          );
        } catch (error) {
          final message = error.toString();
          if (!message.contains('publish completed file') ||
              !message.contains('os error 17')) {
            rethrow;
          }
          duplicateRejected = true;
          metrics['duplicate_error'] = message;
        }
        if (!duplicateRejected) {
          throw StateError('Existing download was overwritten');
        }
        final after = await downloaded.readAsBytes();
        var unchanged = before.length == after.length;
        if (unchanged) {
          for (var index = 0; index < before.length; index++) {
            if (before[index] != after[index]) {
              unchanged = false;
              break;
            }
          }
        }
        if (!unchanged) {
          throw StateError('Existing download bytes changed');
        }
        metrics['duplicate_preserved'] = true;
      }
      metrics.addAll({
        'download_ms': downloadWatch.elapsedMilliseconds,
        'download_bytes': await downloaded.length(),
      });
      final backup = await exportLibrary(destination: temporary);
      _updateBenchmarkState(() {
        favorites.clear();
        favoriteKeys.clear();
        collections.clear();
        collectionCovers.clear();
      });
      await importLibrary(backup, engine: engine);
      if (!isFavorite(first) ||
          collections['Live benchmark']?.contains(identity) != true ||
          collectionCovers['Live benchmark'] != identity) {
        throw StateError('Real backup restoration failed');
      }
      metrics.addAll({
        'favorite_persisted': true,
        'collection_restored': true,
        'cover_restored': true,
        'history_persisted': true,
        'private_history_excluded_from_backup': !(jsonDecode(
          await File(backup).readAsString(),
        ) as Json).containsKey('queryHistory'),
        'current_rss_bytes': ProcessInfo.currentRss,
        'max_rss_bytes': ProcessInfo.maxRss,
        'success': true,
      });
    } catch (error) {
      status = 1;
      metrics.addAll({'success': false, 'error': error.toString()});
    } finally {
      if (widget.exitAfterBenchmark && prefs != null) {
        for (final key in prefs!.getKeys().toList()) {
          await prefs!.remove(key);
        }
      }
      if (temporary != null &&
          temporary.absolute.path.startsWith(
            '${output.parent.absolute.path}${Platform.pathSeparator}',
          )) {
        await temporary.delete(recursive: true);
      }
      await output.writeAsString(
        const JsonEncoder.withIndent('  ').convert(metrics),
        flush: true,
      );
      widget.onBenchmarkComplete?.call(metrics);
      if (widget.exitAfterBenchmark) exit(status);
    }
  }
}
