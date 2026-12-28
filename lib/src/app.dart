import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import 'engine.dart';
import 'media.dart';
import 'post_images.dart';
import 'branding.dart';
import 'accounts.dart';
import 'preferences.dart';
import 'filters.dart';
import 'result_window.dart';
import 'download_names.dart';
import 'download_locations.dart';
import 'library_snapshot.dart';
import 'local_search.dart';
import 'preference_writer.dart';
import 'content_reporting.dart';
import 'ui_motion.dart';
import 'website_page.dart';
import 'download_exports.dart';

part 'benchmark.dart';

String? _favoriteOutcome(
  Json item,
  void Function(Json) change,
  bool Function(Json)? isSaved,
  String? Function()? error,
) {
  try {
    final before = isSaved?.call(item);
    change(item);
    final after = isSaved?.call(item);
    if (before == null || after == null) {
      return null;
    }
    if (before == after) {
      return error?.call() ??
          'Favorites unchanged. Check the library limits or storage status.';
    }
    return after ? 'Saved to favorites.' : 'Removed from favorites.';
  } catch (_) {
    return 'The favorite could not be changed.';
  }
}

Future<String> _downloadOutcome(
  Json media,
  Future<bool> Function(Json)? enqueue,
  void Function(Json)? download,
  String? Function()? error,
) async {
  try {
    if (enqueue != null) {
      final accepted = await enqueue(media);
      return accepted
          ? 'Added to download queue.'
          : error?.call() ?? 'Download was not added to the queue.';
    }
    if (download != null) {
      download(media);
      return 'Download requested. Check Downloads for its status.';
    }
    return 'Downloads are unavailable in this view.';
  } catch (_) {
    return 'The download could not be queued.';
  }
}

void _showMediaOutcome(BuildContext context, String? feedback) {
  if (!context.mounted || feedback == null) {
    return;
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.clearSnackBars();
  messenger?.showSnackBar(SnackBar(content: Text(feedback)));
}

final preferencesProvider = FutureProvider<SharedPreferences>(
  (ref) => SharedPreferences.getInstance(),
);

class YasomiApp extends ConsumerStatefulWidget {
  const YasomiApp({
    super.key,
    this.benchmarkOutput,
    this.engineInitializeMs = 0,
    this.exitAfterBenchmark = true,
    this.onBenchmarkComplete,
  });
  final String? benchmarkOutput;
  final int engineInitializeMs;
  final bool exitAfterBenchmark;
  final void Function(Json)? onBenchmarkComplete;
  @override
  ConsumerState<YasomiApp> createState() => _YasomiAppState();
}

class _YasomiAppState extends ConsumerState<YasomiApp> {
  final _navigator = GlobalKey<NavigatorState>();
  final _capture = GlobalKey();
  void _updateBenchmarkState(VoidCallback change) => setState(change);
  bool performance = false;
  bool safeOnly = true;
  bool reducedMotion = false;
  bool animatePreviews = false;
  bool rememberProvider = false;
  String? lastProvider;
  bool lightTheme = false;
  Color accent = const Color(0xFFA78BFA);
  int cacheMiB = 32;
  int cacheTTL = 300;
  bool privateSearch = true;
  int cardWidth = 260;
  final List<String> queryHistory = [];
  final Map<String, String> collectionCovers = {};
  final Map<String, Set<String>> hybridPresets = {};
  int downloadConcurrency = 2;
  String filenameTemplate = defaultFilenameTemplate;
  int downloadSequence = 0;
  final Set<String> hidden = {};
  final Map<String, Set<String>> collections = {};
  final List<String> providerOrder = [];
  final List<String> blockedTags = [];
  final List<Json> downloads = [];
  String? downloadDirectory;
  bool downloading = false;
  int activeDownloadWorkers = 0;
  int? activeDownloadLimit;
  final Map<String, Json> favorites = {};
  final Set<String> favoriteKeys = {};
  final Set<String> pinned = {};
  final Set<String> favoriteProviders = {};
  int searchConcurrency = 3;
  int searchTimeoutSeconds = 30;
  int surfaceTint = 0;
  int _preferenceGeneration = 0;
  Future<void> _preferenceTail = Future<void>.value();
  SharedPreferences? prefs;
  PreferenceWriter? _storageWriter;
  int _saveRevision = 0;
  String? persistenceError;
  late Future<void> preferenceReady;
  String? storageError;
  @override
  void initState() {
    super.initState();
    preferenceReady = load();
    if (widget.benchmarkOutput != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_runBenchmark()),
      );
    }
  }

  Future<void> load() async {
    try {
      final loaded = await ref.read(preferencesProvider.future);
      final saved = (loaded.getStringList('favorites') ?? [])
          .map((s) => jsonDecode(s) as Json)
          .toList();
      if (saved.length > 5000 || saved.any((m) => !permittedLibraryMedia(m))) {
        throw const FormatException('Invalid saved media metadata');
      }
      final groups =
          jsonDecode(loaded.getString('collections') ?? '{}') as Json;
      if (groups.length > 500 ||
          groups.entries.any(
            (e) =>
                e.key.isEmpty ||
                e.key.length > 120 ||
                e.value is! List ||
                (e.value as List).any(
                  (key) => key is! String || key.length > 321,
                ),
          )) {
        throw const FormatException('Invalid collections');
      }
      final savedJobs = (jsonDecode(
        loaded.getString('downloads') ?? '[]',
      ) as List).cast<Json>();
      if (savedJobs.length > 200 ||
          savedJobs.any(
            (job) =>
                job['id'] is! String ||
                job['filename'] is! String ||
                job['media'] is! Json ||
                !permittedLibraryMedia(job['media'] as Json) ||
                job['bytes'] is! num,
          )) {
        throw const FormatException('Invalid download history');
      }
      final savedCovers =
          jsonDecode(loaded.getString('collectionCovers') ?? '{}') as Json;
      if (savedCovers.length > 500 ||
          savedCovers.entries.any(
            (e) =>
                e.key.isEmpty ||
                e.key.length > 120 ||
                e.value is! String ||
                (e.value as String).length > 321,
          )) {
        throw const FormatException('Invalid collection covers');
      }
      final settings = validatedPreferences({
        for (final key in defaultPreferences.keys) key: loaded.get(key),
        'hybridPresets': jsonDecode(loaded.getString('hybridPresets') ?? '{}'),
      });
      final history = (loaded.getStringList('queryHistory') ?? [])
          .where((q) => q.isNotEmpty && q.length <= 256)
          .take(100)
          .toList();
      final savedIds = saved
          .map((item) => '${item['provider']}:${item['id']}')
          .toSet();
      final cleanGroups = groups.map(
        (name, ids) => MapEntry(
          name,
          (ids as List).cast<String>().where(savedIds.contains).toList(),
        ),
      );
      final cleanCovers = Map<String, dynamic>.fromEntries(
        savedCovers.entries.where(
          (entry) =>
              (cleanGroups[entry.key] as List?)?.contains(entry.value) == true,
        ),
      );
      final snapshot = publicLibrarySnapshot({
        'version': 1,
        'favorites': saved,
        'favoriteKeys': loaded
            .getStringList('favoriteKeys')
            ?.where(savedIds.contains)
            .toList(),
        'collections': cleanGroups,
        'collectionCovers': cleanCovers,
        'preferences': settings,
      });
      final customDirectory = loaded.getString('downloadDirectory');
      await ref
          .read(engineProvider)
          .configureCache(
            (settings['cacheMiB'] as int) * 1024 * 1024,
            settings['cacheTTL'] as int,
          );
      if (!mounted) return;
      setState(() {
        restorePreferences(settings);
        lastProvider = rememberedProvider(
          rememberProvider,
          privateSearch,
          loaded.get('lastProvider'),
        );
        prefs = loaded;
        _storageWriter = PreferenceWriter(loaded);
        storageError = null;
        queryHistory
          ..clear()
          ..addAll(history);
        collectionCovers
          ..clear()
          ..addAll(savedCovers.cast<String, String>());
        downloadDirectory =
            Platform.isAndroid || customDirectory?.trim().isEmpty == true
            ? null
            : customDirectory;
        collections
          ..clear()
          ..addAll(
            groups.map(
              (name, ids) =>
                  MapEntry(name, (ids as List).cast<String>().toSet()),
            ),
          );
        downloads
          ..clear()
          ..addAll(savedJobs);
        for (final job in downloads) {
          job['media'] = publicLibraryRecord(job['media'] as Json)!;
          if (['Downloading', 'Queued', 'Cancelling'].contains(job['status'])) {
            job['status'] = 'Interrupted';
          }
        }
        favorites.clear();
        for (final item in saved) {
          favorites['${item['provider']}:${item['id']}'] = publicLibraryRecord(
            item,
          )!;
        }
        adoptLibrarySnapshot(snapshot);
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => storageError = 'Local preferences could not be read. Existing data has not been overwritten.',
        );
      }
    }
  }

  Future<bool> save() async {
    final revision = ++_saveRevision;
    try {
      final writer = _storageWriter;
      if (writer == null) throw StateError('Local storage unavailable');
      final snapshot = librarySnapshot();
      final settings = validatedPreferences(snapshot['preferences'] as Json);
      final saved = await writer.write({
        for (final entry in settings.entries)
          entry.key: entry.key == 'hybridPresets'
              ? jsonEncode(entry.value)
              : entry.value as Object?,
        'queryHistory': List<String>.of(queryHistory),
        'lastProvider': rememberedProvider(
          rememberProvider,
          privateSearch,
          lastProvider,
        ),
        'collectionCovers': jsonEncode(snapshot['collectionCovers']),
        'collections': jsonEncode(snapshot['collections']),
        'downloads': jsonEncode(downloads),
        'downloadDirectory': downloadDirectory,
        'favorites': (snapshot['favorites'] as List).map(jsonEncode).toList(),
        'favoriteKeys': (snapshot['favoriteKeys'] as List?)
            ?.cast<String>()
            .toList(),
      });
      if (mounted && revision == _saveRevision) {
        setState(
          () => persistenceError = saved ? null : 'Local save failed. Changes in this session may not survive restart.',
        );
      }
      return saved;
    } catch (error) {
      if (mounted && revision == _saveRevision) {
        setState(
          () => persistenceError = error is FormatException ? error.message : 'Local save failed. Changes in this session may not survive restart.',
        );
      }
      return false;
    }
  }

  Json librarySnapshot({
    Map<String, Json>? saved,
    Set<String>? selectedFavorites,
    Map<String, Set<String>>? groups,
    Map<String, String>? covers,
    Json? settings,
  }) => publicLibrarySnapshot({
    'version': 1,
    'favorites': (saved ?? favorites).values.toList(),
    'favoriteKeys': (selectedFavorites ?? favoriteKeys).toList(),
    'collections': (groups ?? collections).map(
      (name, ids) => MapEntry(name, ids.toList()),
    ),
    'collectionCovers': covers ?? collectionCovers,
    'preferences': settings ?? publicPreferences,
  });

  void adoptLibrarySnapshot(Json snapshot) {
    favorites
      ..clear()
      ..addEntries(
        (snapshot['favorites'] as List).cast<Json>().map(
          (item) => MapEntry('${item['provider']}:${item['id']}', item),
        ),
      );
    favoriteKeys
      ..clear()
      ..addAll(
        (snapshot['favoriteKeys'] as List?)?.cast<String>() ?? favorites.keys,
      );
    collections
      ..clear()
      ..addAll(
        (snapshot['collections'] as Json).map(
          (name, ids) => MapEntry(name, (ids as List).cast<String>().toSet()),
        ),
      );
    collectionCovers
      ..clear()
      ..addAll((snapshot['collectionCovers'] as Map).cast<String, String>());
  }

  bool changeLibrary(
    void Function(
      Map<String, Json>,
      Map<String, Set<String>>,
      Map<String, String>,
      Set<String>,
    )
    change,
  ) {
    try {
      final saved = Map<String, Json>.of(favorites);
      final groups = collections.map(
        (name, ids) => MapEntry(name, Set<String>.of(ids)),
      );
      final covers = Map<String, String>.of(collectionCovers);
      final selectedFavorites = Set<String>.of(favoriteKeys);
      change(saved, groups, covers, selectedFavorites);
      final retained = {
        ...selectedFavorites,
        ...groups.values.expand((ids) => ids),
      };
      saved.removeWhere((key, _) => !retained.contains(key));
      final snapshot = librarySnapshot(
        saved: saved,
        selectedFavorites: selectedFavorites,
        groups: groups,
        covers: covers,
      );
      setState(() {
        adoptLibrarySnapshot(snapshot);
        storageError = null;
      });
      unawaited(save());
      return true;
    } on FormatException catch (error) {
      setState(() => storageError = error.message);
      return false;
    }
  }

  bool isFavorite(Json item) =>
      favoriteKeys.contains('${item['provider']}:${item['id']}');
  void favorite(Json item) {
    final key = '${item['provider']}:${item['id']}';
    changeLibrary((saved, groups, covers, selectedFavorites) {
      if (!selectedFavorites.remove(key)) {
        saved[key] = mergeLibraryRecord(saved[key], item);
        selectedFavorites.add(key);
      }
    });
  }

  Future<bool> queueDownload(Json media, Engine engine) async {
    await preferenceReady;
    if (!mounted) {
      return false;
    }
    bool reject(String message) {
      if (mounted) {
        setState(() => storageError = message);
      }
      return false;
    }

    if (prefs == null) {
      return reject(
        storageError ??
            'Local preferences are unavailable; download not queued.',
      );
    }
    if (!permittedLibraryMedia(media) || media['download_allowed'] != true) {
      return reject('This source does not permit image downloads.');
    }
    if (publicHttps(media['original_url'] as String?) == null) {
      return reject('No permitted original image URL is available.');
    }
    final id = '${DateTime.now().microsecondsSinceEpoch}-${downloadSequence++}';
    late final Json selected;
    late final String filename;
    late final String directory;
    try {
      selected = selectedDownloadMedia(media);
      filename = downloadFilename(
        selected,
        filenameTemplate,
        DateTime.now(),
        id,
      );
      directory = providerDownloadDirectory(
        await downloadRoot(),
        selected['provider'],
      );
    } on FormatException catch (error) {
      return reject(error.message);
    } catch (_) {
      return reject(
        'The download destination could not be prepared. Choose a valid directory in Settings.',
      );
    }
    if (!mounted) {
      return false;
    }
    Json? evict;
    if (downloads.length >= 200) {
      final terminal = downloads.lastWhere(
        (job) =>
            !['Queued', 'Downloading', 'Cancelling'].contains(job['status']),
        orElse: () => {},
      );
      if (terminal.isEmpty) {
        return reject(
          'Download queue is full. Finish or cancel pending jobs first.',
        );
      }
      evict = terminal;
    }
    final job = <String, dynamic>{
      'id': id,
      'media': selected,
      'status': 'Queued',
      'bytes': 0,
      'filename': filename,
      'directory': directory,
    };
    setState(() {
      if (evict != null) {
        downloads.remove(evict);
      }
      downloads.insert(0, job);
      storageError = null;
    });
    await save();
    if (mounted) {
      unawaited(runDownloads(engine));
    }
    return true;
  }

  Future<void> runDownloads(Engine engine) async {
    Future<void> worker() async {
      try {
        while (mounted) {
          final job = downloads
              .where((j) => j['status'] == 'Queued')
              .firstOrNull;
          if (job == null) break;
          setState(() => job['status'] = 'Downloading');
          Timer? poll;
          try {
            final directory =
                job['directory'] as String? ??
                providerDownloadDirectory(
                  await downloadRoot(),
                  (job['media'] as Json)['provider'],
                );
            if (job['status'] == 'Cancelling') {
              throw StateError('Download cancelled');
            }
            poll = Timer.periodic(const Duration(milliseconds: 500), (_) async {
              try {
                final progress = await engine.downloadProgress(
                  job['id'] as String,
                );
                if (mounted && job['status'] == 'Downloading') {
                  setState(() {
                    job['bytes'] = progress['bytes'] ?? job['bytes'];
                    job['total'] = progress['total'];
                  });
                }
              } catch (_) {
                /* Completion handles a stopped native worker. */
              }
            });
            final receipt = await engine.download(
              job['media'] as Json,
              directory,
              job['filename'] as String,
              job['id'] as String,
            );
            if (mounted) {
              setState(() {
                job.addAll(receipt);
                job['status'] = 'Complete';
              });
            }
          } catch (error) {
            if (mounted) {
              setState(() {
                job['status'] = job['status'] == 'Cancelling'
                    ? 'Cancelled'
                    : 'Failed';
                job['error'] = error.toString();
              });
            }
          } finally {
            poll?.cancel();
            await save();
          }
        }
      } finally {
        activeDownloadWorkers--;
        downloading = activeDownloadWorkers > 0;
        if (!downloading) activeDownloadLimit = null;
        if (mounted && downloads.any((job) => job['status'] == 'Queued')) {
          unawaited(runDownloads(engine));
        }
      }
    }

    activeDownloadLimit ??= downloadConcurrency;
    final tasks = <Future<void>>[];
    while (mounted &&
        activeDownloadWorkers < activeDownloadLimit! &&
        downloads.any((job) => job['status'] == 'Queued')) {
      activeDownloadWorkers++;
      downloading = true;
      tasks.add(worker());
    }
    if (!downloading) activeDownloadLimit = null;
    await Future.wait(tasks);
  }

  Future<void> cancelJob(Json job, Engine engine) async {
    if (job['status'] == 'Queued') {
      setState(() => job['status'] = 'Cancelled');
    } else {
      setState(() => job['status'] = 'Cancelling');
      await engine.cancelDownload(job['id'] as String);
    }
    await save();
  }

  Future<String> downloadRoot() async {
    if (Platform.isAndroid) {
      return '${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}Yasomi';
    }
    final custom = downloadDirectory;
    if (custom != null) {
      if (!Directory(custom).isAbsolute) {
        throw const FormatException('Choose an absolute download directory.');
      }
      return custom;
    }
    Directory? root;
    try {
      root = await getDownloadsDirectory();
    } on MissingPluginException {
      /* Documents is the explicit fallback. */
    }
    root ??= await getApplicationDocumentsDirectory();
    return '${root.path}${Platform.pathSeparator}Yasomi';
  }

  Future<String?> askText(
    BuildContext context,
    String title, {
    String initial = '',
    String? Function(String)? validate,
  }) async {
    final editor = TextEditingController(text: initial);
    String? problem;
    final result = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDialogState) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: editor,
            autofocus: true,
            maxLength: 512,
            decoration: InputDecoration(errorText: problem, errorMaxLines: 3),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final value = editor.text.trim();
                final invalid = validate?.call(value);
                if (invalid == null) {
                  Navigator.pop(c, value);
                } else {
                  setDialogState(() => problem = invalid);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    // Let the route finish its transition before releasing the text controller.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    editor.dispose();
    return result;
  }

  String? collectionNameProblem(String name) =>
      name.isEmpty || name.length > 120 ? 'Use 1 to 120 characters.' : null;

  String? newCollectionNameProblem(String name) => collections.containsKey(name)
      ? 'A collection with this name already exists.'
      : collectionNameProblem(name);

  static String? Function(String) wholeNumber(int minimum, int maximum) =>
      (value) {
        final number = int.tryParse(value);
        return number == null || number < minimum || number > maximum
            ? 'Enter a whole number from $minimum to $maximum.'
            : null;
      };

  Future<void> addToCollection(BuildContext context, Json item) async {
    final name = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Add to collection'),
        children: [
          ...collections.keys.map(
            (name) => SimpleDialogOption(
              onPressed: () => Navigator.pop(c, name),
              child: Text(name),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, ''),
            child: const Text('Create collection…'),
          ),
        ],
      ),
    );
    if (name == null || !context.mounted) return;
    final chosen = name.isEmpty
        ? await askText(
            context,
            'New collection',
            validate: collectionNameProblem,
          )
        : name;
    if (chosen == null || chosen.isEmpty || chosen.length > 120 || !mounted) {
      return;
    }
    final key = '${item['provider']}:${item['id']}';
    changeLibrary((saved, groups, covers, _) {
      saved[key] = mergeLibraryRecord(saved[key], item);
      groups.putIfAbsent(chosen, () => {}).add(key);
    });
  }

  Json get publicPreferences => {
    'performance': performance,
    'safeOnly': safeOnly,
    'reducedMotion': reducedMotion,
    'animatePreviews': animatePreviews,
    'rememberProvider': rememberProvider,
    'lightTheme': lightTheme,
    'privateSearch': privateSearch,
    'accent': accent.toARGB32(),
    'hidden': hidden.toList(),
    'pinned': pinned.toList(),
    'favoriteProviders': favoriteProviders.toList(),
    'providerOrder': providerOrder,
    'blockedTags': blockedTags,
    'cacheMiB': cacheMiB,
    'cacheTTL': cacheTTL,
    'cardWidth': cardWidth,
    'downloadConcurrency': downloadConcurrency,
    'searchConcurrency': searchConcurrency,
    'searchTimeoutSeconds': searchTimeoutSeconds,
    'surfaceTint': surfaceTint,
    'filenameTemplate': filenameTemplate,
    'hybridPresets': hybridPresets.map(
      (name, ids) => MapEntry(name, ids.toList()),
    ),
  };

  void restorePreferences(Json input) {
    final p = validatedPreferences(input);
    performance = p['performance'] as bool;
    safeOnly = p['safeOnly'] as bool;
    reducedMotion = p['reducedMotion'] as bool;
    animatePreviews = p['animatePreviews'] as bool;
    rememberProvider = p['rememberProvider'] as bool;
    privateSearch = p['privateSearch'] as bool;
    lastProvider = rememberedProvider(
      rememberProvider,
      privateSearch,
      lastProvider,
    );
    lightTheme = p['lightTheme'] as bool;
    accent = Color(p['accent'] as int);
    cacheMiB = p['cacheMiB'] as int;
    cacheTTL = p['cacheTTL'] as int;
    cardWidth = p['cardWidth'] as int;
    downloadConcurrency = p['downloadConcurrency'] as int;
    searchConcurrency = p['searchConcurrency'] as int;
    searchTimeoutSeconds = p['searchTimeoutSeconds'] as int;
    surfaceTint = p['surfaceTint'] as int;
    filenameTemplate = p['filenameTemplate'] as String;
    hybridPresets
      ..clear()
      ..addAll(
        (p['hybridPresets'] as Map).map(
          (name, ids) =>
              MapEntry(name as String, (ids as List).cast<String>().toSet()),
        ),
      );
    hidden
      ..clear()
      ..addAll((p['hidden'] as List).cast<String>());
    pinned
      ..clear()
      ..addAll((p['pinned'] as List).cast<String>());
    favoriteProviders
      ..clear()
      ..addAll((p['favoriteProviders'] as List).cast<String>());
    providerOrder
      ..clear()
      ..addAll((p['providerOrder'] as List).cast<String>());
    blockedTags
      ..clear()
      ..addAll((p['blockedTags'] as List).cast<String>());
  }

  bool updatePreferences(Json changes) {
    try {
      final proposed = validatedPreferences({...publicPreferences, ...changes});
      if (proposed['cacheMiB'] != cacheMiB ||
          proposed['cacheTTL'] != cacheTTL) {
        throw const FormatException(
          'Cache settings require native configuration',
        );
      }
      librarySnapshot(settings: proposed);
      setState(() {
        restorePreferences(proposed);
        _preferenceGeneration++;
        storageError = null;
      });
      unawaited(save());
      return true;
    } on FormatException catch (error) {
      setState(() => storageError = error.message);
      return false;
    }
  }

  bool toggleProviderPreference(String name, String id) {
    final proposed = Set<String>.of(
      (publicPreferences[name] as List).cast<String>(),
    );
    if (!proposed.add(id)) proposed.remove(id);
    return updatePreferences({name: proposed.toList()});
  }

  Future<T> serializePreferences<T>(Future<T> Function() operation) {
    final result = _preferenceTail.then((_) => operation());
    _preferenceTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<bool> configurePreferences(
    Json changes, {
    bool reset = false,
    Engine? engine,
  }) => serializePreferences(() async {
    final Engine native = engine ?? ref.read<Engine>(engineProvider);
    final generation = _preferenceGeneration;
    final proposed = validatedPreferences(
      reset ? changes : {...publicPreferences, ...changes},
    );
    try {
      librarySnapshot(settings: proposed);
      await native.configureCache(
        (proposed['cacheMiB'] as int) * 1024 * 1024,
        proposed['cacheTTL'] as int,
      );
      try {
        if (!mounted || (reset && generation != _preferenceGeneration)) {
          throw const FormatException(
            'Preferences changed while configuration was pending; try again',
          );
        }
        final current = reset
            ? proposed
            : validatedPreferences({...publicPreferences, ...changes});
        librarySnapshot(settings: current);
        setState(() {
          restorePreferences(current);
          _preferenceGeneration++;
          storageError = null;
        });
      } catch (_) {
        await native.configureCache(cacheMiB * 1024 * 1024, cacheTTL);
        rethrow;
      }
      return await save();
    } catch (error) {
      if (mounted) {
        setState(
          () => storageError = error is FormatException
              ? error.message
              : 'Could not change thumbnail cache settings.',
        );
      }
      return false;
    }
  });

  void recordQuery(String text) {
    if (privateSearch || text.isEmpty || text.length > 256) return;
    queryHistory.remove(text);
    queryHistory.insert(0, text);
    if (queryHistory.length > 100) {
      queryHistory.removeRange(100, queryHistory.length);
    }
    unawaited(save());
  }

  void recordProvider(Object? id) {
    final next = rememberedProvider(rememberProvider, privateSearch, id);
    if (next == null || next == lastProvider) return;
    setState(() => lastProvider = next);
    unawaited(save());
  }

  Future<String> exportPreferences() async {
    final root = await getApplicationDocumentsDirectory();
    await root.create(recursive: true);
    final file = File(
      '${root.path}${Platform.pathSeparator}yasomi-preferences-${DateTime.now().millisecondsSinceEpoch}.json',
    );
    await file.writeAsString(
      jsonEncode({'version': 1, 'preferences': publicPreferences}),
      flush: true,
    );
    if (mounted) {
      setState(() => storageError = 'Preferences saved: ${file.path}');
    }
    return file.path;
  }

  Future<String> exportLibrary({Directory? destination}) async {
    final backup = librarySnapshot();
    final root = destination ?? await getApplicationDocumentsDirectory();
    await root.create(recursive: true);
    final file = File(
      '${root.path}${Platform.pathSeparator}yasomi-backup-${DateTime.now().microsecondsSinceEpoch}.json',
    );
    await file.writeAsString(jsonEncode(backup), flush: true);
    if (mounted) {
      setState(() => storageError = 'Backup saved: ${file.path}');
    }
    return file.path;
  }

  Future<void> importLibrary(String path, {Engine? engine}) =>
      serializePreferences(
        () => _importLibrary(path, engine: engine ?? ref.read(engineProvider)),
      );

  Future<void> _importLibrary(String path, {required Engine engine}) async {
    final preferenceGeneration = _preferenceGeneration;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk
        in File(path)
            .openRead(0, maxLibrarySnapshotBytes + 1)
            .timeout(const Duration(seconds: 10))) {
      bytes.add(chunk);
    }
    final content = bytes.takeBytes();
    if (content.length > maxLibrarySnapshotBytes) {
      throw const FormatException('Backup exceeds 8 MiB');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(content));
    } on FormatException {
      // Parser exceptions may include fragments of the imported document.
      throw const FormatException('Backup is not valid UTF-8 JSON');
    }
    if (decoded is! Json || decoded['version'] != 1) {
      throw const FormatException('Unsupported backup version');
    }
    final backup = decoded;
    final rows = backup['favorites'] ?? <Json>[];
    if (rows is! List || rows.length > maxLibraryItems) {
      throw const FormatException('Too many saved items');
    }
    final incoming = <String, Json>{};
    for (final row in rows) {
      if (row is! Json) {
        throw const FormatException('Invalid saved metadata');
      }
      final record = checkedLibraryRecord(row);
      final key = '${record['provider']}:${record['id']}';
      if (incoming.containsKey(key)) {
        throw const FormatException('Duplicate saved identities in backup');
      }
      incoming[key] = record;
    }
    final rawGroups = backup['collections'] ?? <String, dynamic>{};
    final incomingFavoriteKeys = backup['favoriteKeys'];
    if (incomingFavoriteKeys != null &&
        (incomingFavoriteKeys is! List ||
            incomingFavoriteKeys.length > maxLibraryItems ||
            incomingFavoriteKeys.any(
              (key) => key is! String || !incoming.containsKey(key),
            ))) {
      throw const FormatException('Invalid favorites in backup');
    }
    final rawCovers = backup['collectionCovers'] ?? <String, dynamic>{};
    final rawSettings = backup['preferences'] ?? publicPreferences;
    if (rawGroups is! Json || rawCovers is! Json || rawSettings is! Json) {
      throw const FormatException('Invalid backup structure');
    }
    Json proposal() {
      final saved = Map<String, Json>.of(favorites);
      for (final entry in incoming.entries) {
        saved[entry.key] = mergeLibraryRecord(saved[entry.key], entry.value);
      }
      final groups = collections.map(
        (name, ids) => MapEntry(name, Set<String>.of(ids)),
      );
      for (final entry in rawGroups.entries) {
        if (entry.value is! List ||
            (entry.value as List).any((id) => id is! String)) {
          throw const FormatException('Invalid collection members');
        }
        groups
            .putIfAbsent(entry.key, () => {})
            .addAll((entry.value as List).cast<String>());
      }
      final covers = Map<String, String>.of(collectionCovers);
      for (final entry in rawCovers.entries) {
        if (entry.value is! String) {
          throw const FormatException('Invalid collection cover');
        }
        covers[entry.key] = entry.value as String;
      }
      return librarySnapshot(
        saved: saved,
        selectedFavorites: {
          ...favoriteKeys,
          ...((incomingFavoriteKeys as List?)?.cast<String>() ?? incoming.keys),
        },
        groups: groups,
        covers: covers,
        settings: rawSettings,
      );
    }

    var snapshot = proposal();
    if (backup.containsKey('preferences')) {
      final settings = snapshot['preferences'] as Json;
      await engine.configureCache(
        (settings['cacheMiB'] as int) * 1024 * 1024,
        settings['cacheTTL'] as int,
      );
      try {
        if (preferenceGeneration != _preferenceGeneration) {
          throw const FormatException(
            'Preferences changed while restore was pending; try again',
          );
        }
        snapshot = proposal();
      } catch (_) {
        await engine.configureCache(cacheMiB * 1024 * 1024, cacheTTL);
        rethrow;
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      adoptLibrarySnapshot(snapshot);
      if (backup.containsKey('preferences')) {
        restorePreferences(snapshot['preferences'] as Json);
        _preferenceGeneration++;
      }
      storageError = null;
    });
    if (!await save()) {
      throw StateError(
        'Restored data is active in this session but could not be saved',
      );
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigator,
    title: 'Yasomi Image Search',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: lightTheme ? Brightness.light : Brightness.dark,
      scaffoldBackgroundColor: lightTheme
          ? const Color(0xFFF5F2FA)
          : Colors.black,
      colorScheme: ColorScheme.fromSeed(
        seedColor: accent,
        brightness: lightTheme ? Brightness.light : Brightness.dark,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: lightTheme ? const Color(0xFFF5F2FA) : Colors.black,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(7),
        radius: const Radius.circular(8),
        thumbColor: WidgetStatePropertyAll(accent.withValues(alpha: 0.72)),
        trackColor: WidgetStatePropertyAll(accent.withValues(alpha: 0.08)),
      ),
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          ...(const PageTransitionsTheme()).builders,
          TargetPlatform.windows: const DiscoveryPageTransition(),
          TargetPlatform.linux: const DiscoveryPageTransition(),
        },
      ),
      cardTheme: CardThemeData(
        color: Color.alphaBlend(
          accent.withValues(alpha: performance ? 0 : surfaceTint / 1000),
          lightTheme ? Colors.white : const Color(0xFF101014),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0xFF27232E)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: lightTheme
            ? const Color(0xFFEDE7F5)
            : const Color(0xFF18141F),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)),
      ),
    ),
    builder: (context, child) => RepaintBoundary(
      key: _capture,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations:
              performance ||
              reducedMotion ||
              MediaQuery.of(context).disableAnimations,
        ),
        child: Column(
          children: [
            if (persistenceError != null)
              Material(
                color: Theme.of(context).colorScheme.errorContainer,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text(persistenceError!)),
                        TextButton(
                          onPressed: () => unawaited(save()),
                          child: const Text('Retry save'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(child: child!),
          ],
        ),
      ),
    ),
    home: prefs != null
        ? _Home(state: this)
        : Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (storageError == null) const CircularProgressIndicator(),
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(storageError ?? 'Loading local preferences…'),
                  ),
                  if (storageError != null)
                    FilledButton(
                      onPressed: () {
                        ref.invalidate(preferencesProvider);
                        setState(() => storageError = null);
                        preferenceReady = load();
                      },
                      child: const Text('Retry storage'),
                    ),
                ],
              ),
            ),
          ),
  );
}

class _Home extends ConsumerStatefulWidget {
  const _Home({required this.state});
  final _YasomiAppState state;
  @override
  ConsumerState<_Home> createState() => _HomeState();
}

class _HomeState extends ConsumerState<_Home> {
  int destination = 0;
  final homeQuery = TextEditingController();
  bool showExternalSources = false;
  bool updateBusy = false;
  bool prereleaseUpdates = false;
  static const updateKey = String.fromEnvironment('YASOMI_UPDATE_PUBLIC_KEY');
  bool get updatesConfigured =>
      RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(updateKey);
  Future<void> showDiagnostics() async {
    final native = ref.read(engineProvider);
    Json report;
    try {
      final catalog = await native.providers();
      report = {
        'schema_version': 1,
        'platform': Platform.operatingSystem,
        'release_mode': const bool.fromEnvironment('dart.vm.product'),
        'provider_count': catalog.length,
        'search_enabled_providers': catalog
            .where((p) => p['search'] == true)
            .length,
        'saved_items': widget.state.favorites.length,
        'collections': widget.state.collections.length,
        'download_history_records': widget.state.downloads.length,
        'cache_bytes': widget.state.cacheMiB * 1024 * 1024,
        'cache_ttl_seconds': widget.state.cacheTTL,
        'search_concurrency': widget.state.searchConcurrency,
        'search_deadline_seconds': widget.state.searchTimeoutSeconds,
        'encoded_preview_limit_bytes': 12 * 1024 * 1024,
        'decode_slots': 2,
      };
    } catch (_) {
      report = {'schema_version': 1, 'native_catalog': 'unavailable'};
    }
    if (!mounted) return;
    final text = const JsonEncoder.withIndent('  ').convert(report);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Local diagnostics'),
        content: SizedBox(
          width: 520,
          height: 360,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Public runtime counts and limits only. No queries, paths, URLs, credentials or account details. Nothing is sent automatically.',
                ),
                const SizedBox(height: 12),
                SelectableText(text),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Diagnostics copied.')),
                );
              }
            },
            child: const Text('Copy diagnostics'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    homeQuery.dispose();
    super.dispose();
  }

  void open(List<Json> providers, String title, {String initialQuery = ''}) {
    if (providers.length == 1) {
      widget.state.recordProvider(providers.single['id']);
    }
    unawaited(
      Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) => _SearchPage(
            providers: providers,
            title: title,
            state: widget.state,
            initialQuery: initialQuery,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Row(
        children: [
          YasomiMark(size: 32),
          SizedBox(width: 10),
          Text(
            'YASOMI',
            style: TextStyle(letterSpacing: 4, fontWeight: FontWeight.w700),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: 'Account manager',
          icon: Badge(
            isLabelVisible:
                ref.watch(connectedAccountsProvider).asData?.value.isNotEmpty ==
                true,
            label: Text(
              '${ref.watch(connectedAccountsProvider).asData?.value.length ?? 0}',
              semanticsLabel: 'Saved Pinterest account sessions',
            ),
            child: const Icon(Icons.account_circle_outlined),
          ),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const AccountManager()),
          ),
        ),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: destination,
      onDestinationSelected: (v) => setState(() => destination = v),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.explore_outlined),
          label: 'Discover',
        ),
        NavigationDestination(
          icon: Icon(Icons.favorite_border),
          label: 'Favorites',
        ),
        NavigationDestination(icon: Icon(Icons.tune), label: 'Settings'),
        NavigationDestination(
          icon: Icon(Icons.collections_bookmark_outlined),
          label: 'Collections',
        ),
        NavigationDestination(
          icon: Icon(Icons.download_outlined),
          label: 'Downloads',
        ),
      ],
    ),
    body: switch (destination) {
      1 => _LibraryItemsPage(
        state: widget.state,
        engine: ref.read(engineProvider),
      ),
      3 => _CollectionsPage(
        state: widget.state,
        engine: ref.read(engineProvider),
      ),
      4 => _DownloadsPage(
        state: widget.state,
        engine: ref.read(engineProvider),
      ),
      2 => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'Make space for discovery.',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 24),
          if (widget.state.storageError != null)
            Text(widget.state.storageError!),
          SwitchListTile(
            title: const Text('Performance mode'),
            subtitle: const Text('Reduce decorative animation and transitions'),
            value: widget.state.performance,
            onChanged: (v) {
              widget.state.updatePreferences({'performance': v});
            },
          ),
          SwitchListTile(
            title: const Text('Reduced motion'),
            value: widget.state.reducedMotion,
            onChanged: (v) {
              widget.state.updatePreferences({'reducedMotion': v});
            },
          ),
          SwitchListTile(
            title: const Text('Animate visible grid previews'),
            subtitle: const Text(
              'At most two visible previews; reduced motion and performance mode pause playback.',
            ),
            value: widget.state.animatePreviews,
            onChanged: (v) =>
                widget.state.updatePreferences({'animatePreviews': v}),
          ),
          SwitchListTile(
            title: const Text('Light theme'),
            subtitle: const Text('AMOLED black is the default'),
            value: widget.state.lightTheme,
            onChanged: (v) {
              widget.state.updatePreferences({'lightTheme': v});
            },
          ),
          SwitchListTile(
            title: const Text('Safe-only search'),
            subtitle: const Text(
              'Turning this off allows unrated and mature results across sources',
            ),
            value: widget.state.safeOnly,
            onChanged: (v) {
              widget.state.updatePreferences({'safeOnly': v});
            },
          ),
          ListTile(
            title: const Text('Accent color'),
            subtitle: Text(
              '#${widget.state.accent.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
            ),
            onTap: () async {
              final color = await widget.state.askText(
                context,
                'Accent color (#RRGGBB)',
                initial:
                    '#${widget.state.accent.toARGB32().toRadixString(16).substring(2)}',
                validate: (value) =>
                    RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(value)
                    ? null
                    : 'Use #RRGGBB, for example #A78BFA.',
              );
              if (color != null &&
                  RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(color)) {
                widget.state.updatePreferences({
                  'accent': int.parse('ff${color.substring(1)}', radix: 16),
                });
              }
            },
          ),
          ListTile(
            title: const Text('Blocked tags'),
            subtitle: Text(
              widget.state.blockedTags.isEmpty
                  ? 'No blocked tags'
                  : widget.state.blockedTags.join(', '),
            ),
            onTap: () async {
              final tags = await widget.state.askText(
                context,
                'Blocked tags (comma separated)',
                initial: widget.state.blockedTags.join(', '),
              );
              if (tags != null) {
                widget.state.updatePreferences({
                  'blockedTags': tags
                      .split(',')
                      .map((s) => s.trim())
                      .where((s) => s.isNotEmpty)
                      .take(100)
                      .toList(),
                });
              }
            },
          ),
          ListTile(
            title: const Text('Surface tint intensity'),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Accent tint on panels; performance mode suppresses it. No background blur.',
                ),
                Slider(
                  min: 0,
                  max: 100,
                  divisions: 10,
                  value: widget.state.surfaceTint.toDouble(),
                  label: '${widget.state.surfaceTint}%',
                  onChanged: (value) => widget.state.updatePreferences({
                    'surfaceTint': value.round(),
                  }),
                ),
              ],
            ),
          ),
          ListTile(
            title: const Text('Concurrent provider requests'),
            subtitle: const Text(
              '1–4 workers per submitted search. Shared engine limits and provider cooldowns still apply.',
            ),
            trailing: DropdownButton<int>(
              value: widget.state.searchConcurrency,
              items: [1, 2, 3, 4]
                  .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                  .toList(),
              onChanged: (value) {
                if (value != null) {
                  widget.state.updatePreferences({'searchConcurrency': value});
                }
              },
            ),
          ),
          ListTile(
            title: const Text('Provider search deadline'),
            subtitle: Text(
              '${widget.state.searchTimeoutSeconds} seconds; timeout cancels native work and leaves an independent retry.',
            ),
            onTap: () async {
              final entered = await widget.state.askText(
                context,
                'Search deadline (5–120 seconds)',
                initial: '${widget.state.searchTimeoutSeconds}',
                validate: _YasomiAppState.wholeNumber(5, 120),
              );
              final seconds = int.tryParse(entered ?? '');
              if (seconds == null || seconds < 5 || seconds > 120) return;
              widget.state.updatePreferences({'searchTimeoutSeconds': seconds});
            },
          ),
          ListTile(
            title: const Text('Keyboard shortcuts'),
            subtitle: const Text('Viewer navigation, full screen and close'),
            onTap: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Keyboard shortcuts'),
                content: const SingleChildScrollView(
                  child: SelectableText(
                    'Search: Enter submits the focused search field.\nViewer: Left/Right moves between results.\nPage Up/Page Down moves within a multi-image post.\nF toggles full screen.\nEscape exits full screen, then closes the viewer.\nTab/Shift+Tab moves through accessible actions.',
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ),
          ListTile(
            title: const Text('Local diagnostics'),
            subtitle: const Text(
              'Inspect or copy public runtime counts and limits',
            ),
            onTap: showDiagnostics,
          ),
          ListTile(
            title: const Text('Open-source licenses'),
            subtitle: const Text(
              'Bundled Flutter and package license registry',
            ),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Yasomi Image Search',
              applicationVersion: '0.1.1',
              applicationLegalese: 'GPL-3.0-or-later. Full native/runtime notices accompany qualified packages.',
            ),
          ),
          ListTile(
            title: const Text('Provider management'),
            subtitle: const Text(
              'Reorder or hide providers on your home screen',
            ),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => _ProviderManagement(state: widget.state),
              ),
            ),
          ),
          ListTile(
            title: const Text('Account manager'),
            subtitle: const Text('Pinterest accounts and secure authorization'),
            leading: const Icon(Icons.account_circle_outlined),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const AccountManager()),
            ),
          ),
          if (!Platform.isAndroid)
            ListTile(
              title: const Text('Download directory'),
              subtitle: Text(
                widget.state.downloadDirectory ??
                    'Downloads / Yasomi (Documents fallback)',
              ),
              onTap: () async {
                final path = await widget.state.askText(
                  context,
                  'Download directory',
                  initial: widget.state.downloadDirectory ?? '',
                );
                if (path != null) {
                  final chosen = path.trim();
                  if (chosen.isNotEmpty && !Directory(chosen).isAbsolute) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Choose an absolute directory, or leave empty for the default.',
                          ),
                        ),
                      );
                    }
                    return;
                  }
                  widget.state.setState(
                    () => widget.state.downloadDirectory = chosen.isEmpty
                        ? null
                        : chosen,
                  );
                  widget.state.save();
                }
              },
            ),
          ListTile(
            title: const Text('Thumbnail cache'),
            subtitle: Text(
              '${widget.state.cacheMiB} MiB in memory · ${widget.state.cacheTTL}s expiry',
            ),
            onTap: () async {
              final entered = await widget.state.askText(
                context,
                'Cache budget in MiB (0–512)',
                initial: '${widget.state.cacheMiB}',
                validate: _YasomiAppState.wholeNumber(0, 512),
              );
              final budget = int.tryParse(entered ?? '');
              if (budget == null || budget < 0 || budget > 512) return;
              await widget.state.configurePreferences({'cacheMiB': budget});
            },
          ),
          ListTile(
            title: const Text('Thumbnail expiry'),
            subtitle: Text('${widget.state.cacheTTL} seconds'),
            onTap: () async {
              final entered = await widget.state.askText(
                context,
                'Cache lifetime in seconds (0–86400)',
                initial: '${widget.state.cacheTTL}',
                validate: _YasomiAppState.wholeNumber(0, 86400),
              );
              final ttl = int.tryParse(entered ?? '');
              if (ttl == null || ttl < 0 || ttl > 86400) return;
              await widget.state.configurePreferences({'cacheTTL': ttl});
            },
          ),
          ListTile(
            title: const Text('Clear thumbnail cache'),
            subtitle: const Text(
              'Release retained public thumbnails; currently displayed images remain',
            ),
            onTap: () async {
              try {
                await ref.read(engineProvider).clearCache();
                if (mounted) {
                  widget.state.setState(
                    () =>
                        widget.state.storageError = 'Thumbnail cache cleared.',
                  );
                }
              } catch (_) {
                if (mounted) {
                  widget.state.setState(
                    () => widget.state.storageError =
                        'Could not clear thumbnail cache.',
                  );
                }
              }
            },
          ),
          ListTile(
            title: const Text('Export library and preferences'),
            subtitle: const Text(
              'Writes a local metadata backup without credentials',
            ),
            onTap: () async {
              try {
                await widget.state.exportLibrary();
              } catch (e) {
                if (mounted) {
                  widget.state.setState(
                    () => widget.state.storageError = 'Export failed: $e',
                  );
                }
              }
            },
          ),
          ListTile(
            title: const Text('Restore library or preferences'),
            subtitle: const Text(
              'Merge public favorites/collections and restore validated non-sensitive settings',
            ),
            onTap: () async {
              final path = await widget.state.askText(
                context,
                'Backup JSON file path',
              );
              if (path != null && path.isNotEmpty) {
                try {
                  await widget.state.importLibrary(
                    path,
                    engine: ref.read(engineProvider),
                  );
                } catch (e) {
                  if (mounted) {
                    widget.state.setState(
                      () => widget.state.storageError = 'Restore failed: $e',
                    );
                  }
                }
              }
            },
          ),
          SwitchListTile(
            title: const Text('Private search'),
            subtitle: const Text(
              'Keep new queries out of local history. Search terms still go to the sources you select.',
            ),
            value: widget.state.privateSearch,
            onChanged: (value) {
              widget.state.updatePreferences({'privateSearch': value});
            },
          ),
          SwitchListTile(
            title: const Text('Remember last provider'),
            subtitle: const Text(
              'Offer a Home resume button when private search is off. Queries are never submitted automatically.',
            ),
            value: widget.state.rememberProvider,
            onChanged: (value) =>
                widget.state.updatePreferences({'rememberProvider': value}),
          ),
          ListTile(
            title: const Text('Search local history'),
            subtitle: Text(
              '${widget.state.queryHistory.length} queries · search and copy to reuse',
            ),
            onTap: () async {
              final query = await showDialog<String>(
                context: context,
                builder: (_) =>
                    SearchHistoryDialog(queries: widget.state.queryHistory),
              );
              if (query != null) {
                await Clipboard.setData(ClipboardData(text: query));
              }
            },
          ),
          ListTile(
            title: const Text('Clear local history'),
            onTap: () {
              widget.state.setState(widget.state.queryHistory.clear);
              widget.state.save();
            },
          ),
          ListTile(
            title: const Text('Image grid size'),
            subtitle: Slider(
              min: 160,
              max: 480,
              divisions: 16,
              value: widget.state.cardWidth.toDouble(),
              label: '${widget.state.cardWidth} px',
              onChanged: (value) =>
                  widget.state.updatePreferences({'cardWidth': value.round()}),
            ),
          ),
          const ListTile(
            title: Text('Automatic provider folders'),
            subtitle: Text(
              'New downloads use a provider subfolder inside the download directory. Existing files stay at their recorded paths.',
            ),
          ),
          ListTile(
            title: const Text('Concurrent downloads'),
            subtitle: const Text(
              '1–4 workers; changes apply when the next queued batch starts',
            ),
            trailing: DropdownButton<int>(
              value: widget.state.downloadConcurrency,
              items: [1, 2, 3, 4]
                  .map((n) => DropdownMenuItem(value: n, child: Text('$n')))
                  .toList(),
              onChanged: (value) {
                if (value == null) return;
                widget.state.updatePreferences({'downloadConcurrency': value});
              },
            ),
          ),
          ListTile(
            title: const Text('Download filename template'),
            subtitle: Text(
              '${widget.state.filenameTemplate}\nA unique job suffix and supported image extension are always added.',
            ),
            onTap: () async {
              final input = await widget.state.askText(
                context,
                'Filename template',
                initial: widget.state.filenameTemplate,
              );
              if (input == null || !context.mounted) return;
              try {
                final pattern = validatedFilenameTemplate(input);
                widget.state.updatePreferences({'filenameTemplate': pattern});
              } on FormatException catch (error) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text(error.message)));
                }
              }
            },
          ),
          ListTile(
            title: const Text('Export preferences'),
            subtitle: const Text(
              'Theme, providers, filters and display settings; excludes history and accounts',
            ),
            onTap: () async {
              try {
                await widget.state.exportPreferences();
              } catch (_) {
                if (mounted) {
                  widget.state.setState(
                    () => widget.state.storageError =
                        'Preferences could not be exported.',
                  );
                }
              }
            },
          ),
          ListTile(
            title: const Text('Reset preferences'),
            subtitle: const Text(
              'Restore defaults while keeping saved media, history and downloads',
            ),
            onTap: () async {
              final reset = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Reset preferences?'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Reset'),
                    ),
                  ],
                ),
              );
              if (reset != true || !mounted) return;
              await widget.state.configurePreferences(
                defaultPreferences,
                reset: true,
              );
            },
          ),
          ListTile(
            title: const Text('Clear local favorites'),
            trailing: const Icon(Icons.delete_outline),
            onTap: () async {
              final yes = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('Clear all favorites?'),
                  content: const Text(
                    'Images in collections and downloaded files are kept.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('Clear'),
                    ),
                  ],
                ),
              );
              if (yes == true) {
                widget.state.changeLibrary((
                  saved,
                  groups,
                  covers,
                  selectedFavorites,
                ) {
                  selectedFavorites.clear();
                });
              }
            },
          ),
          SwitchListTile(
            title: const Text('Include prerelease updates'),
            value: prereleaseUpdates,
            onChanged: updateBusy
                ? null
                : (value) => setState(() => prereleaseUpdates = value),
          ),
          ListTile(
            title: Text(
              updateBusy ? 'Checking signed updates…' : 'Check for updates',
            ),
            subtitle: Text(
              updatesConfigured
                  ? 'Manually verify signed ${prereleaseUpdates ? 'stable and prerelease' : 'stable'} release metadata'
                  : 'Unconfigured: this build has no trusted publisher public key',
            ),
            enabled: updatesConfigured && !updateBusy,
            onTap: !updatesConfigured || updateBusy
                ? null
                : () async {
                    setState(() => updateBusy = true);
                    try {
                      final release = await ref
                          .read(engineProvider)
                          .checkUpdates(prereleaseUpdates, updateKey);
                      if (!context.mounted) return;
                      await showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text(
                            release == null
                                ? 'No newer signed release'
                                : 'Yasomi ${release['version']}',
                          ),
                          content: SizedBox(
                            width: 520,
                            child: SingleChildScrollView(
                              child: SelectableText(
                                release == null
                                    ? 'No newer compatible release was found in the selected channel.'
                                    : release['release_notes'] as String,
                              ),
                            ),
                          ),
                          actions: [
                            if (release != null)
                              TextButton(
                                onPressed: () async {
                                  await launchUrl(
                                    Uri.parse(
                                      'https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Installer/releases',
                                    ),
                                    mode: LaunchMode.externalApplication,
                                  );
                                },
                                child: const Text('Open releases'),
                              ),
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      );
                    } catch (_) {
                      if (mounted) {
                        widget.state.setState(
                          () => widget.state.storageError = 'Update metadata could not be authenticated or retrieved.',
                        );
                      }
                    } finally {
                      if (mounted) setState(() => updateBusy = false);
                    }
                  },
          ),
          const AboutListTile(
            applicationName: 'Yasomi Image Search',
            applicationVersion: '0.1.1',
            applicationLegalese:
                'GPL-3.0-or-later. Artwork belongs to its creators.',
          ),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Safe-for-work filtering is enforced by the shared engine. Unknown ratings are not treated as safe. No Yasomi account or telemetry.',
            ),
          ),
        ],
      ),
      _ =>
        ref
            .watch(providersProvider)
            .when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, st) =>
                  Center(child: Text('Could not load native engine: $e')),
              data: (providers) {
                final sorted =
                    [
                      ...providers.where(
                        (p) => !widget.state.hidden.contains(p['id']),
                      ),
                    ]..sort((a, b) {
                      final pinned =
                          (widget.state.pinned.contains(b['id']) ? 1 : 0)
                              .compareTo(
                                widget.state.pinned.contains(a['id']) ? 1 : 0,
                              );
                      if (pinned != 0) return pinned;
                      final ai = widget.state.providerOrder.indexOf(
                        a['id'] as String,
                      );
                      final bi = widget.state.providerOrder.indexOf(
                        b['id'] as String,
                      );
                      final order = (ai < 0 ? 999 : ai).compareTo(
                        bi < 0 ? 999 : bi,
                      );
                      if (order != 0) return order;
                      final featured = (b['id'] == 'openverse' ? 1 : 0)
                          .compareTo(a['id'] == 'openverse' ? 1 : 0);
                      if (featured != 0) return featured;
                      return (a['name'] as String).compareTo(
                        b['name'] as String,
                      );
                    });
                final searchable = sorted.where((p) => p['search'] == true);
                final external = sorted.where((p) => p['search'] != true);
                final displayed = [
                  ...searchable,
                  if (showExternalSources)
                    ...external
                  else
                    ...external.where((p) => p['id'] == 'pinterest'),
                ];
                final recent = searchable
                    .where((p) => p['id'] == widget.state.lastProvider)
                    .firstOrNull;
                final homeSource =
                    searchable
                        .where((p) => p['id'] == 'openverse')
                        .firstOrNull ??
                    searchable.firstOrNull;
                void searchFromHome() {
                  final source = homeSource;
                  final query = homeQuery.text.trim();
                  if (source == null || query.isEmpty) return;
                  open([source], source['name'] as String, initialQuery: query);
                }

                return CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.all(24),
                      sliver: SliverList.list(
                        children: [
                          Text(
                            'Search images',
                            style: Theme.of(context).textTheme.headlineLarge
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 12),
                          if (homeSource != null)
                            TextField(
                              controller: homeQuery,
                              textInputAction: TextInputAction.search,
                              onSubmitted: (_) => searchFromHome(),
                              decoration: InputDecoration(
                                labelText: 'Search ${homeSource['name']}',
                                prefixIcon: const Icon(Icons.search),
                                suffixIcon: IconButton(
                                  tooltip: 'Search from Home',
                                  onPressed: searchFromHome,
                                  icon: const Icon(Icons.arrow_forward),
                                ),
                              ),
                            ),
                          const SizedBox(height: 24),
                          if (recent != null)
                            Card(
                              child: ListTile(
                                leading: const Icon(Icons.history),
                                title: Text('Resume ${recent['name']}'),
                                subtitle: const Text(
                                  'Open this provider; no query is submitted.',
                                ),
                                onTap: () =>
                                    open([recent], recent['name'] as String),
                              ),
                            ),
                          Card(
                            child: ListTile(
                              contentPadding: const EdgeInsets.all(20),
                              leading: const Icon(
                                Icons.auto_awesome,
                                color: Color(0xFFC084FC),
                              ),
                              title: const Text('Hybrid Search'),
                              subtitle: const Text(
                                'Search available providers together',
                              ),
                              trailing: const Icon(Icons.arrow_forward),
                              onTap: () => open(
                                providers
                                    .where(
                                      (p) =>
                                          p['search'] == true &&
                                          p['aggregation'] != 'indexed_subset',
                                    )
                                    .toList(),
                                'Hybrid Search',
                              ),
                            ),
                          ),
                          if (external.isNotEmpty)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: () => setState(
                                  () => showExternalSources =
                                      !showExternalSources,
                                ),
                                child: Text(
                                  showExternalSources
                                      ? 'Hide website-only sources'
                                      : 'Show website-only sources (${external.length})',
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      sliver: SliverLayoutBuilder(
                        builder: (context, constraints) => SliverGrid.builder(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount:
                                    (constraints.crossAxisExtent / 280)
                                        .floor()
                                        .clamp(1, 5),
                                mainAxisExtent: 158,
                                crossAxisSpacing: 8,
                                mainAxisSpacing: 8,
                              ),
                          itemCount: displayed.length,
                          itemBuilder: (context, index) {
                            final p = displayed[index];
                            return Card(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () => open([p], p['name'] as String),
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          CircleAvatar(
                                            backgroundColor: const Color(
                                              0xFF29203D,
                                            ),
                                            child: Text(
                                              (p['name'] as String).substring(
                                                0,
                                                1,
                                              ),
                                            ),
                                          ),
                                          const Spacer(),
                                          IconButton(
                                            tooltip:
                                                widget.state.favoriteProviders
                                                    .contains(p['id'])
                                                ? 'Unfavorite provider'
                                                : 'Favorite provider',
                                            onPressed: () => widget.state
                                                .toggleProviderPreference(
                                                  'favoriteProviders',
                                                  p['id'] as String,
                                                ),
                                            icon: Icon(
                                              widget.state.favoriteProviders
                                                      .contains(p['id'])
                                                  ? Icons.star
                                                  : Icons.star_border,
                                              size: 19,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Pin provider',
                                            onPressed: () {
                                              widget.state
                                                  .toggleProviderPreference(
                                                    'pinned',
                                                    p['id'] as String,
                                                  );
                                            },
                                            icon: Icon(
                                              widget.state.pinned.contains(
                                                    p['id'],
                                                  )
                                                  ? Icons.push_pin
                                                  : Icons.push_pin_outlined,
                                              size: 19,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const Spacer(),
                                      Text(
                                        p['name'] as String,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 17,
                                        ),
                                      ),
                                      Text(
                                        p['search'] == true
                                            ? p['unrated_archive'] == true &&
                                                      widget.state.safeOnly
                                                  ? 'Unrated results · review before searching'
                                                  : 'Search in Yasomi'
                                            : p['id'] == 'pinterest'
                                            ? 'Search opens in your browser'
                                            : 'Website only · ${p['status']}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Color(0xFFA1A1AA),
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 24)),
                  ],
                );
              },
            ),
    },
  );
}

class SearchHistoryDialog extends StatefulWidget {
  const SearchHistoryDialog({super.key, required this.queries});
  final List<String> queries;
  @override
  State<SearchHistoryDialog> createState() => _SearchHistoryDialogState();
}

class _SearchHistoryDialogState extends State<SearchHistoryDialog> {
  String query = '';
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Local search history'),
    content: SizedBox(
      width: 520,
      height: 360,
      child: Column(
        children: [
          TextField(
            onChanged: (value) => setState(() => query = value),
            decoration: const InputDecoration(
              labelText: 'Filter saved queries',
            ),
          ),
          Expanded(
            child: ListView(
              children: widget.queries
                  .where((q) => q.toLowerCase().contains(query.toLowerCase()))
                  .map(
                    (q) => ListTile(
                      title: Text(q),
                      trailing: const Icon(Icons.copy),
                      onTap: () => Navigator.pop(context, q),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}

class _SearchPage extends ConsumerStatefulWidget {
  const _SearchPage({
    required this.providers,
    required this.title,
    required this.state,
    required this.initialQuery,
  });
  final List<Json> providers;
  final String title;
  final _YasomiAppState state;
  final String initialQuery;
  @override
  ConsumerState<_SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<_SearchPage> {
  Set<String> get unratedArchives => widget.providers
      .where((p) => p['unrated_archive'] == true)
      .map((p) => p['id'] as String)
      .toSet();
  bool includeUnratedArchives = false;
  final query = TextEditingController();
  List<String> get suggestions => localHistorySuggestions(
    widget.state.queryHistory,
    query.text,
    privateSearch: widget.state.privateSearch,
  );
  final List<Json> items = [];
  final List<Json> rendered = [];
  String ordering = 'balanced';
  String? selectedPreset;
  Json filters = {};
  String presentation = 'masonry';
  int presentationGeneration = 0;
  bool visualMatching = false;
  int visualEpoch = 0;
  Timer? previewPresentationTimer;
  final previewSamples = <String, (String, Json)>{};

  void Function(Json, PreviewSample)? previewReceiver() {
    if (!visualMatching) return null;
    final epoch = visualEpoch;
    return (item, sample) => acceptPreview(item, sample, epoch);
  }

  void clearPreviewSamples() {
    visualEpoch++;
    previewPresentationTimer?.cancel();
    previewPresentationTimer = null;
    previewSamples.clear();
  }

  void acceptPreview(Json item, PreviewSample sample, int epoch) {
    if (!mounted || !visualMatching || epoch != visualEpoch) return;
    final key = '${item['provider']}:${item['id']}';
    if (previewSamples.length >= 96 || previewSamples.containsKey(key)) return;
    previewSamples[key] = (
      item['preview_url'] as String,
      {'width': sample.$1, 'height': sample.$2, 'rgba': sample.$3},
    );
    previewPresentationTimer ??= Timer(const Duration(milliseconds: 160), () {
      previewPresentationTimer = null;
      if (mounted && visualMatching && epoch == visualEpoch) {
        unawaited(refreshPresentation(generation));
      }
    });
  }

  int fetchedRecords = 0;
  int releasedRecords = 0;
  final Map<String, String> errors = {};
  final Map<String, int> next = {};
  final Map<String, int> failedPages = {};
  late Set<String> selected;
  bool get supportsSearch => widget.providers.any((p) => p['search'] == true);
  late Engine engine;
  final Set<String> activeRequests = {};
  bool loading = false;
  bool submitted = false;
  int generation = 0;
  Future<void> refreshPresentation(int searchGeneration) async {
    final update = ++presentationGeneration;
    final samples = <String, Json>{};
    if (visualMatching) {
      for (final item in items) {
        final key = '${item['provider']}:${item['id']}';
        final sample = previewSamples[key];
        if (sample != null && sample.$1 == item['preview_url']) {
          samples[key] = sample.$2;
        }
      }
      previewSamples.removeWhere((key, _) => !samples.containsKey(key));
    }
    try {
      final groups = await engine.present(
        List<Json>.of(items),
        query.text.trim(),
        ordering,
        widget.state.providerOrder,
        filters: filters,
        previewSamples: samples.isEmpty ? null : samples,
      );
      if (!mounted ||
          generation != searchGeneration ||
          update != presentationGeneration) {
        return;
      }
      setState(() {
        errors.remove('presentation');
        rendered.clear();
        rendered.addAll(
          groups.map(
            (group) => {
              ...(group['representative'] as Json),
              '_sources': group['sources'],
              '_matching_source_keys': group['matching_source_keys'],
              '_visually_similar': group['visually_similar'],
            },
          ),
        );
      });
    } catch (_) {
      if (mounted &&
          generation == searchGeneration &&
          update == presentationGeneration) {
        setState(
          () => errors['presentation'] =
              'Could not organize results. Retry the search.',
        );
      }
    }
  }

  void chooseSources(Set<String> ids) {
    generation++;
    clearPreviewSamples();
    cancelRequests();
    setState(() {
      selected = ids;
      items.clear();
      rendered.clear();
      errors.clear();
      next.clear();
      failedPages.clear();
      fetchedRecords = 0;
      releasedRecords = 0;
      loading = false;
      submitted = false;
    });
  }

  Widget presetControls(BuildContext context) {
    final available = widget.providers
        .where((p) => p['search'] == true)
        .map((p) => p['id'] as String)
        .toSet();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 220,
            child: DropdownButton<String>(
              isExpanded: true,
              value: selectedPreset,
              hint: const Text('Provider preset'),
              items: widget.state.hybridPresets.entries
                  .map(
                    (entry) => DropdownMenuItem(
                      value: entry.key,
                      enabled: entry.value.intersection(available).isNotEmpty,
                      child: Text(
                        '${entry.key} · ${entry.value.intersection(available).length}/${entry.value.length} available',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (name) {
                if (name == null) return;
                final ids = widget.state.hybridPresets[name]!.intersection(
                  available,
                );
                if (ids.isEmpty) return;
                selectedPreset = name;
                chooseSources(ids);
                if (query.text.trim().isNotEmpty) unawaited(search());
              },
            ),
          ),
          TextButton.icon(
            icon: const Icon(Icons.bookmark_add_outlined),
            label: const Text('Save preset'),
            onPressed: selected.isEmpty
                ? null
                : () async {
                    final name = await widget.state.askText(
                      context,
                      'Provider preset name',
                      initial: selectedPreset ?? '',
                    );
                    if (name == null || !context.mounted) return;
                    if (name.isEmpty ||
                        name.length > 80 ||
                        (!widget.state.hybridPresets.containsKey(name) &&
                            widget.state.hybridPresets.length >= 24)) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Use a name up to 80 characters; at most 24 presets are retained.',
                          ),
                        ),
                      );
                      return;
                    }
                    if (widget.state.updatePreferences({
                      'hybridPresets': {
                        ...widget.state.publicPreferences['hybridPresets']
                            as Map,
                        name: selected.toList(),
                      },
                    })) {
                      setState(() => selectedPreset = name);
                    }
                  },
          ),
          IconButton(
            tooltip: 'Delete selected preset',
            icon: const Icon(Icons.delete_outline),
            onPressed: selectedPreset == null
                ? null
                : () {
                    final proposed = Map<String, dynamic>.from(
                      widget.state.publicPreferences['hybridPresets'] as Map,
                    )..remove(selectedPreset);
                    if (widget.state.updatePreferences({
                      'hybridPresets': proposed,
                    })) {
                      setState(() => selectedPreset = null);
                    }
                  },
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    engine = ref.read(engineProvider);
    selected = widget.providers
        .where((p) => p['search'] == true)
        .map((p) => p['id'] as String)
        .toSet();
    if (widget.initialQuery.isNotEmpty) {
      query.text = widget.initialQuery;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(search());
      });
    }
  }

  @override
  void dispose() {
    generation++;
    clearPreviewSamples();
    cancelRequests();
    query.dispose();
    super.dispose();
  }

  Future<void> search({bool more = false, String? retry}) async {
    if (retry == 'presentation') {
      await refreshPresentation(generation);
      return;
    }
    if (query.text.trim().isEmpty || selected.isEmpty) return;
    final safeOnly = widget.state.safeOnly;
    final archives = unratedArchives;
    final requested = selected
        .where(
          (id) => !safeOnly || includeUnratedArchives || !archives.contains(id),
        )
        .toSet();
    if (requested.isEmpty) return;
    submitted = true;
    cancelRequests();
    final id = ++generation;
    final text = query.text.trim();
    final excludedTags = List<String>.of(widget.state.blockedTags);
    final timeout = Duration(seconds: widget.state.searchTimeoutSeconds);
    final concurrency = widget.state.searchConcurrency;
    if (!more && retry == null) widget.state.recordQuery(text);
    setState(() {
      loading = true;
      if (!more && retry == null) {
        clearPreviewSamples();
        items.clear();
        rendered.clear();
        errors.clear();
        next.clear();
        failedPages.clear();
        fetchedRecords = 0;
        releasedRecords = 0;
      }
    });
    final queue = (retry == null ? requested.toList() : [retry])
        .where(
          (p) => !more || (next.containsKey(p) && !failedPages.containsKey(p)),
        )
        .toList();
    Future<void> worker() async {
      while (queue.isNotEmpty && mounted && generation == id) {
        final provider = queue.removeAt(0);
        final requestedPage = more
            ? next[provider]!
            : retry != null
            ? failedPages[provider] ?? 1
            : 1;
        final requestId = '${identityHashCode(this)}-$id-$provider';
        activeRequests.add(requestId);
        try {
          final response = await engine
              .search(
                text,
                provider,
                requestedPage,
                safeOnly:
                    safeOnly &&
                    !(includeUnratedArchives && archives.contains(provider)),
                excludedTags: excludedTags,
                requestId: requestId,
              )
              .timeout(
                timeout,
                onTimeout: () async {
                  await engine.cancelSearch(requestId);
                  throw TimeoutException(
                    'Provider search timed out; retry this provider',
                  );
                },
              );
          if (!mounted || id != generation) return;
          setState(() {
            errors.remove(provider);
            final incoming = (response['results'] as List).cast<Json>();
            fetchedRecords += incoming.length;
            final distinct = {
              ...items.map((item) => '${item['provider']}:${item['id']}'),
              ...incoming.map((item) => '${item['provider']}:${item['id']}'),
            }.length;
            final window = resultWindow(items, incoming, requested);
            releasedRecords += distinct - window.length;
            items
              ..clear()
              ..addAll(window);
            for (final error in (response['errors'] as List).cast<Json>()) {
              errors[error['provider'] as String] = error['message'] as String;
            }
            final failed = (response['errors'] as List).cast<Json>().any(
              (e) => e['provider'] == provider,
            );
            if (failed) {
              failedPages[provider] = requestedPage;
            } else {
              failedPages.remove(provider);
              next.remove(provider);
              final page = (response['next_pages'] as Json)[provider];
              if (page is int) next[provider] = page;
            }
          });
          await refreshPresentation(id);
        } catch (e) {
          if (mounted && id == generation) {
            setState(() {
              errors[provider] = e.toString();
              failedPages[provider] = requestedPage;
            });
          }
        } finally {
          activeRequests.remove(requestId);
        }
      }
    }

    await Future.wait(List.generate(concurrency, (_) => worker()));
    if (mounted && id == generation) setState(() => loading = false);
  }

  void cancelRequests() {
    for (final request in activeRequests) {
      unawaited(engine.cancelSearch(request));
    }
    activeRequests.clear();
  }

  bool get searchesOnPinterest =>
      widget.providers.firstOrNull?['id'] == 'pinterest';

  Future<void> openWebsite() async {
    final provider = widget.providers.firstOrNull;
    final uri = provider == null ? null : websiteUri(provider, query.text);
    if (uri != null && searchesOnPinterest && await canShowWebsite()) {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => WebsitePage(title: widget.title, uri: uri),
        ),
      );
      return;
    }
    var opened = false;
    if (uri != null) {
      try {
        opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } on Exception {
        opened = false;
      }
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open the website in your browser.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: Column(
      children: [
        if (!supportsSearch && searchesOnPinterest)
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: query,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => openWebsite(),
              decoration: const InputDecoration(
                hintText: 'Search Pinterest…',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
        if (supportsSearch)
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: query,
              onChanged: (_) {
                generation++;
                clearPreviewSamples();
                cancelRequests();
                setState(() {
                  loading = false;
                  submitted = false;
                  items.clear();
                  rendered.clear();
                  errors.clear();
                  next.clear();
                  failedPages.clear();
                  fetchedRecords = 0;
                  releasedRecords = 0;
                });
              },
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => search(),
              decoration: InputDecoration(
                hintText: 'Search images…',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  tooltip: 'Search',
                  onPressed: () => search(),
                  icon: const Icon(Icons.arrow_forward),
                ),
              ),
            ),
          ),
        if (supportsSearch && suggestions.isNotEmpty)
          SizedBox(
            height: 48,
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              children: [
                const Center(child: Text('Local history  ')),
                for (final value in suggestions)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ActionChip(
                      avatar: const Icon(Icons.history, size: 18),
                      label: SizedBox(
                        width: 180,
                        child: Text(
                          value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      onPressed: () {
                        query.text = value;
                        unawaited(search());
                      },
                    ),
                  ),
              ],
            ),
          ),
        if (widget.providers.length > 1 &&
            MediaQuery.viewInsetsOf(context).bottom == 0)
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: widget.providers
                  .map(
                    (p) => Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: FilterChip(
                        label: Text(p['name'] as String),
                        selected: selected.contains(p['id']),
                        onSelected: (on) {
                          final ids = Set<String>.of(selected);
                          if (on) {
                            ids.add(p['id'] as String);
                          } else {
                            ids.remove(p['id']);
                          }
                          selectedPreset = null;
                          chooseSources(ids);
                        },
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        if (widget.providers.length > 1 &&
            MediaQuery.viewInsetsOf(context).bottom == 0)
          presetControls(context),
        if (selected.isNotEmpty && MediaQuery.viewInsetsOf(context).bottom == 0)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 16,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.filter_list),
                  label: Text(
                    filters.isEmpty
                        ? 'Local filters'
                        : 'Local filters (${filters.length})',
                  ),
                  onPressed: () async {
                    final updated = await showDialog<Json>(
                      context: context,
                      builder: (_) => LocalFiltersDialog(initial: filters),
                    );
                    if (updated == null || !mounted) return;
                    setState(() {
                      filters = updated;
                      errors.remove('presentation');
                    });
                    await refreshPresentation(generation);
                  },
                ),
                FilterChip(
                  label: const Text('Match similar previews'),
                  selected: visualMatching,
                  onSelected: (enabled) {
                    setState(() {
                      clearPreviewSamples();
                      visualMatching = enabled;
                    });
                    unawaited(refreshPresentation(generation));
                  },
                ),
                DropdownButton<String>(
                  value: ordering,
                  items: const [
                    DropdownMenuItem(
                      value: 'balanced',
                      child: Text('Balanced sources'),
                    ),
                    DropdownMenuItem(
                      value: 'local_relevance',
                      child: Text('Local relevance'),
                    ),
                    DropdownMenuItem(
                      value: 'provider_order',
                      child: Text('Provider order'),
                    ),
                    DropdownMenuItem(
                      value: 'newest_reported_date',
                      child: Text('Newest reported date'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => ordering = v);
                      refreshPresentation(generation);
                    }
                  },
                ),
                DropdownButton<String>(
                  value: presentation,
                  items: const [
                    DropdownMenuItem(value: 'masonry', child: Text('Masonry')),
                    DropdownMenuItem(
                      value: 'grouped',
                      child: Text('Grouped by source'),
                    ),
                    DropdownMenuItem(value: 'tabs', child: Text('Source tabs')),
                    DropdownMenuItem(
                      value: 'side_by_side',
                      child: Text('Side by side'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => presentation = v);
                  },
                ),
              ],
            ),
          ),
        if (selected.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Icon(
                  widget.state.safeOnly
                      ? Icons.shield_outlined
                      : Icons.visibility_outlined,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.state.safeOnly
                        ? 'Safe-only · unrated content hidden'
                        : 'Unrated and mature results allowed',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        if (widget.state.safeOnly && selected.any(unratedArchives.contains))
          CheckboxListTile(
            dense: true,
            title: const Text('Include unrated archive results'),
            value: includeUnratedArchives,
            onChanged: (enabled) {
              if (enabled == null) return;
              includeUnratedArchives = enabled;
              chooseSources(selected);
            },
          ),
        if (supportsSearch && selected.isEmpty)
          const Expanded(
            child: Center(child: Text('Select at least one source to search.')),
          ),
        if (!supportsSearch)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      searchesOnPinterest
                          ? "${showsWebsitesInApp ? "Results show on Pinterest's own page inside Yasomi" : 'Results open in your browser'}; no Yasomi account setup is needed. Yasomi's Safe Search and blocked tags do not apply on Pinterest."
                          : '${widget.title} search is unavailable in Yasomi.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: openWebsite,
                    icon: Icon(
                      searchesOnPinterest && showsWebsitesInApp
                          ? Icons.search
                          : Icons.open_in_new,
                    ),
                    label: Text(
                      searchesOnPinterest
                          ? 'Search Pinterest'
                          : 'Open ${widget.title} website',
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (loading) const LinearProgressIndicator(),
        if (errors.isNotEmpty)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.15,
            ),
            child: ListView(
              shrinkWrap: true,
              children: errors.entries
                  .map(
                    (entry) => ListTile(
                      dense: true,
                      leading: const Icon(Icons.error_outline),
                      title: Text('${entry.key}: ${entry.value}', maxLines: 2),
                      trailing: TextButton(
                        onPressed: loading
                            ? null
                            : () => search(retry: entry.key),
                        child: const Text('Retry'),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        if (selected.isNotEmpty)
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Text(
                      loading
                          ? 'Searching your selected providers…'
                          : submitted
                          ? errors.isNotEmpty
                                ? 'Retry the source above or choose another source.'
                                : widget.state.safeOnly
                                ? 'No results passed Safe Search. Try a different query or source.'
                                : 'No results. Try a different query or source.'
                          : widget.state.safeOnly &&
                                !includeUnratedArchives &&
                                selected.every(unratedArchives.contains)
                          ? 'The selected sources do not supply ratings. Turn on "Include unrated archive results" to search them.'
                          : 'Submit a search to find images.',
                    ),
                  )
                : NotificationListener<ScrollNotification>(
                    onNotification: (event) {
                      if (event.metrics.extentAfter < 600 &&
                          !loading &&
                          next.keys.any((p) => !failedPages.containsKey(p))) {
                        search(more: true);
                      }
                      return false;
                    },
                    child: rendered.isEmpty
                        ? Center(
                            child: Text(
                              loading ? 'Organizing fetched results…' : 'No fetched results match the local filters. Load more to continue fetching.',
                            ),
                          )
                        : MediaGrid(
                            items: rendered,
                            cardWidth: widget.state.cardWidth,
                            animatePreviews: widget.state.animatePreviews,
                            previewSampling: previewReceiver(),
                            presentation: presentation,
                            filtersActive: filters.isNotEmpty,
                            favorite: (item) {
                              widget.state.favorite(item);
                              setState(() {});
                            },
                            saved: widget.state.favoriteKeys.toSet(),
                            isSaved: widget.state.isFavorite,
                            favoriteError: () => widget.state.storageError,
                            downloadError: () => widget.state.storageError,
                            collection: (item) =>
                                widget.state.addToCollection(context, item),
                            enqueue: (item) => widget.state.queueDownload(
                              item,
                              ref.read(engineProvider),
                            ),
                          ),
                  ),
          ),
        if (next.keys.any((p) => !failedPages.containsKey(p)))
          Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(
              onPressed: loading ? null : () => search(more: true),
              child: const Text('Load more'),
            ),
          ),
        if (releasedRecords > 0)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              '$releasedRecords records released from the fair 600-record / 4 MiB metadata window. Provider paging continues.',
            ),
          ),
      ],
    ),
  );
}

class MediaGrid extends StatelessWidget {
  const MediaGrid({
    super.key,
    this.emptyText = 'Your saved inspirations will appear here.',
    required this.items,
    required this.favorite,
    required this.saved,
    this.isSaved,
    this.favoriteError,
    this.collection,
    this.download,
    this.enqueue,
    this.downloadError,
    this.presentation = 'masonry',
    this.cardWidth = 260,
    this.animatePreviews = false,
    this.previewSampling,
    this.filtersActive = false,
  });
  final String emptyText;
  final List<Json> items;
  final void Function(Json) favorite;
  final bool Function(Json)? isSaved;
  final String? Function()? favoriteError;
  final Set<String> saved;
  final void Function(Json)? collection;
  final void Function(Json)? download;
  final Future<bool> Function(Json)? enqueue;
  final String? Function()? downloadError;
  final String presentation;
  final int cardWidth;
  final bool animatePreviews;
  final void Function(Json, PreviewSample)? previewSampling;
  final bool filtersActive;
  void _openItem(BuildContext context, Json item) {
    unawaited(
      Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) => MediaViewer(
            item: item,
            gallery: List<Json>.unmodifiable(items),
            favorite: favorite,
            collection: collection,
            download: download,
            enqueue: enqueue,
            downloadError: downloadError,
            isSaved: isSaved,
            favoriteError: favoriteError,
          ),
        ),
      ),
    );
  }

  Future<void> _showMediaMenu(
    BuildContext context,
    Json item,
    Offset position,
  ) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final local = overlay.globalToLocal(position);
    final source = publicHttps(item['source_url'] as String?);
    final image = publicHttps(item['original_url'] as String?);
    final stored = permittedLibraryMedia(item);
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(local.dx, local.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        const PopupMenuItem(value: 'view', child: Text('View image')),
        PopupMenuItem(
          value: 'report',
          enabled: reportingSource(item['source_url'] as String?) != null,
          child: const Text('Report content at source'),
        ),
        PopupMenuItem(
          value: 'favorite',
          enabled: stored,
          child: const Text('Toggle favorite'),
        ),
        PopupMenuItem(
          value: 'collection',
          enabled: stored && collection != null,
          child: const Text('Add to collection'),
        ),
        PopupMenuItem(
          value: 'download',
          enabled:
              stored &&
              item['download_allowed'] == true &&
              image != null &&
              (enqueue != null || download != null),
          child: const Text('Download image'),
        ),
        PopupMenuItem(
          value: 'copy_source',
          enabled: source != null,
          child: const Text('Copy source URL'),
        ),
        PopupMenuItem(
          value: 'copy_image',
          enabled: image != null,
          child: const Text('Copy image URL'),
        ),
        PopupMenuItem(
          value: 'source',
          enabled: source != null,
          child: const Text('Open original source'),
        ),
      ],
    );
    if (!context.mounted || choice == null) {
      return;
    }
    try {
      switch (choice) {
        case 'view':
          _openItem(context, item);
          break;
        case 'favorite':
          if (permittedLibraryMedia(item)) {
            _showMediaOutcome(
              context,
              _favoriteOutcome(item, favorite, isSaved, favoriteError),
            );
          }
          break;
        case 'collection':
          if (permittedLibraryMedia(item)) {
            collection?.call(item);
          }
          break;
        case 'download':
          if (permittedLibraryMedia(item) &&
              item['download_allowed'] == true &&
              publicHttps(item['original_url'] as String?) != null) {
            final feedback = await _downloadOutcome(
              item,
              enqueue,
              download,
              downloadError,
            );
            if (context.mounted) {
              _showMediaOutcome(context, feedback);
            }
          }
          break;
        case 'copy_source':
          if (source != null) {
            await Clipboard.setData(ClipboardData(text: source.toString()));
          }
          break;
        case 'copy_image':
          if (image != null) {
            await Clipboard.setData(ClipboardData(text: image.toString()));
          }
          break;
        case 'report':
          await reportContentAtSource(context, item['source_url'] as String?);
          break;
        case 'source':
          if (source != null) {
            await launchUrl(source, mode: LaunchMode.externalApplication);
          }
          break;
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('The selected media action could not be completed.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (items.isNotEmpty && presentation != 'masonry') {
      final groups = <String, List<Json>>{};
      for (final item in items) {
        final allSources = (item['_sources'] as List?)?.cast<Json>() ?? [item];
        final sources = matchingDisplaySources(
          item,
          filtersActive: filtersActive,
        );
        final seen = <String>{};
        for (final source in sources) {
          final id = source['provider'] as String;
          if (seen.add(id)) {
            groups.putIfAbsent(id, () => []).add({
              ...source,
              '_sources': allSources,
              '_matching_source_keys': item['_matching_source_keys'],
              '_visually_similar': item['_visually_similar'],
            });
          }
        }
      }
      Widget grid(List<Json> rows) => MediaGrid(
        items: rows,
        cardWidth: cardWidth,
        animatePreviews: animatePreviews,
        previewSampling: previewSampling,
        favorite: favorite,
        saved: saved,
        isSaved: isSaved,
        favoriteError: favoriteError,
        collection: collection,
        download: download,
        enqueue: enqueue,
        downloadError: downloadError,
      );
      if (presentation == 'tabs') {
        return DefaultTabController(
          length: groups.length,
          child: Column(
            children: [
              TabBar(
                isScrollable: true,
                tabs: groups.keys.map((id) => Tab(text: id)).toList(),
              ),
              Expanded(
                child: TabBarView(children: groups.values.map(grid).toList()),
              ),
            ],
          ),
        );
      }
      if (presentation == 'side_by_side') {
        return LayoutBuilder(
          builder: (context, c) => ListView(
            scrollDirection: Axis.horizontal,
            children: groups.entries
                .map(
                  (g) => SizedBox(
                    width: c.maxWidth < 600 ? c.maxWidth : c.maxWidth / 2,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            g.key,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        Expanded(child: grid(g.value)),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        );
      }
      return ListView(
        children: groups.entries
            .map(
              (g) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      g.key,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  SizedBox(height: 420, child: grid(g.value)),
                ],
              ),
            )
            .toList(),
      );
    }
    return items.isEmpty
        ? Center(child: Text(emptyText))
        : LayoutBuilder(
            builder: (context, constraints) => MasonryGridView.builder(
              padding: const EdgeInsets.all(16),
              gridDelegate: SliverSimpleGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: (constraints.maxWidth / cardWidth)
                    .floor()
                    .clamp(1, 6),
              ),
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              cacheExtent: 600,
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                final preview = publicHttps(item['preview_url'] as String?);
                return GestureDetector(
                  onSecondaryTapUp: (details) =>
                      _showMediaMenu(context, item, details.globalPosition),
                  onLongPressStart: (details) =>
                      _showMediaMenu(context, item, details.globalPosition),
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _openItem(context, item),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AspectRatio(
                            aspectRatio:
                                (item['width'] is num &&
                                    item['height'] is num &&
                                    (item['height'] as num) > 0)
                                ? ((item['width'] as num) /
                                          (item['height'] as num))
                                      .clamp(0.35, 3.0)
                                : 1,
                            child: SizedBox(
                              width: double.infinity,
                              child: preview == null
                                  ? const Icon(
                                      Icons.image_not_supported_outlined,
                                    )
                                  : NativeMediaImage(
                                      key: ValueKey((
                                        item['provider'],
                                        item['id'],
                                        preview,
                                      )),
                                      provider: item['provider'] as String,
                                      url: preview.toString(),
                                      size: 520,
                                      fit: BoxFit.cover,
                                      animatePreview: animatePreviews,
                                      onPreviewSample:
                                          previewSampling != null &&
                                              maySampleResultPreview(item)
                                          ? (sample) =>
                                                previewSampling!(item, sample)
                                          : null,
                                    ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    item['title'] as String? ?? 'Untitled',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                IconButton(
                                  tooltip: permittedLibraryMedia(item)
                                      ? 'Save local favorite'
                                      : 'Saving unavailable for this source',
                                  onPressed: permittedLibraryMedia(item)
                                      ? () => favorite(item)
                                      : null,
                                  icon: Icon(
                                    saved.contains(
                                          '${item['provider']}:${item['id']}',
                                        )
                                        ? Icons.favorite
                                        : Icons.favorite_border,
                                    size: 19,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                            child: Text(
                              '${item['author'] ?? 'Unknown creator'} · ${item['provider']}${(item['_sources'] as List?) != null && (item['_sources'] as List).length > 1 ? ' · ${(item['_sources'] as List).length} ${item['_visually_similar'] == true ? 'similar sources' : 'sources'}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFFA1A1AA),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );
  }
}

class MediaViewer extends StatefulWidget {
  const MediaViewer({
    super.key,
    required this.item,
    this.favorite,
    this.isSaved,
    this.favoriteError,
    this.collection,
    this.download,
    this.enqueue,
    this.downloadError,
    this.gallery = const [],
  });
  final Json item;
  final List<Json> gallery;
  final void Function(Json)? favorite;
  final bool Function(Json)? isSaved;
  final String? Function()? favoriteError;
  final void Function(Json)? collection;
  final void Function(Json)? download;
  final Future<bool> Function(Json)? enqueue;
  final String? Function()? downloadError;
  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> {
  late int index;
  int postIndex = 0;
  Json get currentItem =>
      widget.gallery.isEmpty ? widget.item : widget.gallery[index];
  static bool sameItem(Json a, Json b) =>
      a['provider'] == b['provider'] && a['id'] == b['id'];
  bool fullscreen = false;
  bool preparingDownload = false;
  final focus = FocusNode();
  @override
  void initState() {
    super.initState();
    index = widget.gallery.indexWhere(
      (m) =>
          m['provider'] == widget.item['provider'] &&
          m['id'] == widget.item['id'],
    );
    if (index < 0) index = 0;
  }

  @override
  void dispose() {
    focus.dispose();
    if (Platform.isAndroid) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  void toggleFullscreen() {
    setState(() => fullscreen = !fullscreen);
    if (Platform.isAndroid) {
      SystemChrome.setEnabledSystemUIMode(
        fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    }
  }

  @override
  void didUpdateWidget(covariant MediaViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldItem =
        oldWidget.gallery.isEmpty || index >= oldWidget.gallery.length
        ? oldWidget.item
        : oldWidget.gallery[index];
    final oldImages = postImageUrls(oldItem);
    final oldUrl = postIndex < oldImages.length ? oldImages[postIndex] : null;
    final changedRoot = !sameItem(oldWidget.item, widget.item);
    final target = changedRoot ? widget.item : oldItem;
    index = widget.gallery.indexWhere(
      (candidate) => sameItem(candidate, target),
    );
    if (index < 0) index = 0;
    final images = postImageUrls(currentItem);
    final nextPost = changedRoot || oldUrl == null
        ? -1
        : images.indexOf(oldUrl);
    postIndex = nextPost < 0 ? 0 : nextPost;
  }

  void move(int delta) {
    if (widget.gallery.isEmpty) return;
    final next = index + delta;
    if (next >= 0 && next < widget.gallery.length) {
      setState(() {
        index = next;
        postIndex = 0;
      });
    }
  }

  void movePost(int delta) {
    final next = postIndex + delta;
    if (next >= 0 && next < postImageUrls(currentItem).length) {
      setState(() => postIndex = next);
    }
  }

  Future<void> _showFullAttribution(String credit) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Full attribution'),
      content: SizedBox(
        width: 560,
        height: MediaQuery.sizeOf(dialogContext).height * 0.55,
        child: SingleChildScrollView(
          primary: false,
          child: SelectableText(credit),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Close'),
        ),
      ],
    ),
  );
  Future<void> _enqueueDownload(Json media) async {
    if (preparingDownload) {
      return;
    }
    setState(() => preparingDownload = true);
    final feedback = await _downloadOutcome(
      media,
      widget.enqueue,
      widget.download,
      widget.downloadError,
    );
    if (!mounted) {
      return;
    }
    setState(() => preparingDownload = false);
    _showMediaOutcome(context, feedback);
  }

  void _toggleFavorite(Json item) {
    final action = widget.favorite;
    if (action == null) {
      return;
    }
    final feedback = _favoriteOutcome(
      item,
      action,
      widget.isSaved,
      widget.favoriteError,
    );
    if (!mounted) {
      return;
    }
    setState(() {});
    _showMediaOutcome(context, feedback);
  }

  @override
  Widget build(BuildContext context) {
    final item = currentItem;
    final favorite = widget.favorite;
    final collection = widget.collection;
    final download = widget.download;
    final enqueue = widget.enqueue;
    final images = postImageUrls(item);
    final imageUrl = images.isEmpty ? null : images[postIndex];
    final image = imageUrl == null ? null : publicHttps(imageUrl);
    final selectedMedia = imageUrl == null
        ? item
        : postImageDownloadMedia(item, imageUrl);
    final source = publicHttps(item['source_url'] as String?);
    return Focus(
      focusNode: focus,
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (images.length > 1 &&
            event.logicalKey == LogicalKeyboardKey.pageDown) {
          movePost(1);
          return KeyEventResult.handled;
        }
        if (images.length > 1 &&
            event.logicalKey == LogicalKeyboardKey.pageUp) {
          movePost(-1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          move(1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          move(-1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.keyF) {
          toggleFullscreen();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          if (fullscreen) {
            toggleFullscreen();
          } else {
            Navigator.maybePop(context);
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Scaffold(
        floatingActionButton: fullscreen
            ? FloatingActionButton.small(
                tooltip: 'Exit fullscreen',
                onPressed: toggleFullscreen,
                child: const Icon(Icons.fullscreen_exit),
              )
            : null,
        appBar: fullscreen
            ? null
            : AppBar(
                title: Text(item['title'] as String? ?? 'Image'),
                actions: [
                  IconButton(
                    tooltip: 'Fullscreen (F)',
                    onPressed: toggleFullscreen,
                    icon: const Icon(Icons.fullscreen),
                  ),
                  if (widget.gallery.isNotEmpty) ...[
                    IconButton(
                      tooltip: 'Previous image',
                      onPressed: index > 0 ? () => move(-1) : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Center(
                      child: Text('${index + 1} / ${widget.gallery.length}'),
                    ),
                    IconButton(
                      tooltip: 'Next image',
                      onPressed: index + 1 < widget.gallery.length
                          ? () => move(1)
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ],
              ),
        body: Column(
          children: [
            if (images.length > 1)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    key: const ValueKey('previous-post-image'),
                    tooltip: 'Previous post image (PageUp)',
                    onPressed: postIndex > 0 ? () => movePost(-1) : null,
                    icon: const Icon(Icons.navigate_before),
                  ),
                  Flexible(
                    child: Text(
                      'Post image ${postIndex + 1} of ${images.length}',
                      key: const ValueKey('post-image-position'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('next-post-image'),
                    tooltip: 'Next post image (PageDown)',
                    onPressed: postIndex + 1 < images.length
                        ? () => movePost(1)
                        : null,
                    icon: const Icon(Icons.navigate_next),
                  ),
                ],
              ),
            Expanded(
              child: image == null
                  ? const Center(child: Text('No permitted image URL'))
                  : InteractiveViewer(
                      key: ValueKey((
                        item['provider'],
                        item['id'],
                        image.toString(),
                      )),
                      minScale: 0.5,
                      maxScale: 8,
                      child: Center(
                        child: NativeMediaImage(
                          provider: item['provider'] as String,
                          url: image.toString(),
                          size: 2048,
                          fit: BoxFit.contain,
                          showPlaybackControls: true,
                        ),
                      ),
                    ),
            ),
            if (!fullscreen)
              Padding(
                padding: const EdgeInsets.all(16),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.42,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        Text(
                          '${item['author'] ?? 'Unknown creator'} · ${item['license'] ?? 'License not supplied'}',
                        ),
                        if (item['attribution'] != null)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  item['attribution'] as String,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Read full attribution',
                                onPressed: () => _showFullAttribution(
                                  item['attribution'] as String,
                                ),
                                icon: const Icon(Icons.description_outlined),
                              ),
                            ],
                          ),
                        if (selectedMedia['width'] != null &&
                            selectedMedia['height'] != null)
                          Text(
                            '${selectedMedia['width']} × ${selectedMedia['height']}',
                          ),
                        if (item['tags'] is List &&
                            (item['tags'] as List).isNotEmpty)
                          Text(
                            (item['tags'] as List).take(16).join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if ((item['_sources'] as List?) != null &&
                            (item['_sources'] as List).length > 1)
                          ExpansionTile(
                            title: Text(
                              item['_visually_similar'] == true
                                  ? '${(item['_sources'] as List).length} visually similar sources'
                                  : '${(item['_sources'] as List).length} original sources',
                            ),
                            children: (item['_sources'] as List)
                                .cast<Json>()
                                .map(
                                  (s) => ListTile(
                                    title: Text(
                                      '${s['provider']} · ${s['author'] ?? 'Unknown creator'}',
                                    ),
                                    subtitle: Text(
                                      '${s['license'] ?? 'License not supplied'}\n${s['attribution'] ?? ''}',
                                    ),
                                    onTap: () {
                                      final link = publicHttps(
                                        s['source_url'] as String?,
                                      );
                                      if (link != null) {
                                        launchUrl(
                                          link,
                                          mode: LaunchMode.externalApplication,
                                        );
                                      }
                                    },
                                  ),
                                )
                                .toList(),
                          ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 12,
                          children: [
                            if (favorite != null && permittedLibraryMedia(item))
                              TextButton.icon(
                                onPressed: () => _toggleFavorite(item),
                                icon: Icon(
                                  widget.isSaved?.call(item) == true
                                      ? Icons.favorite
                                      : Icons.favorite_border,
                                ),
                                label: Text(
                                  widget.isSaved == null
                                      ? 'Toggle favorite'
                                      : widget.isSaved!(item)
                                      ? 'Remove favorite'
                                      : 'Save favorite',
                                ),
                              ),
                            if (collection != null &&
                                permittedLibraryMedia(item))
                              TextButton.icon(
                                onPressed: () => collection(item),
                                icon: const Icon(
                                  Icons.collections_bookmark_outlined,
                                ),
                                label: const Text('Collection'),
                              ),
                            if ((enqueue != null || download != null) &&
                                permittedLibraryMedia(item) &&
                                selectedMedia['download_allowed'] == true &&
                                publicHttps(
                                      selectedMedia['original_url'] as String?,
                                    ) !=
                                    null)
                              TextButton.icon(
                                onPressed: preparingDownload
                                    ? null
                                    : () => _enqueueDownload(selectedMedia),
                                icon: const Icon(Icons.download),
                                label: Text(
                                  preparingDownload
                                      ? 'Preparing download…'
                                      : 'Download',
                                ),
                              ),
                            TextButton.icon(
                              onPressed: image == null
                                  ? null
                                  : () => Clipboard.setData(
                                      ClipboardData(text: image.toString()),
                                    ),
                              icon: const Icon(Icons.link),
                              label: const Text('Copy image URL'),
                            ),
                            TextButton.icon(
                              onPressed: source == null
                                  ? null
                                  : () => launchUrl(
                                      source,
                                      mode: LaunchMode.externalApplication,
                                    ),
                              icon: const Icon(Icons.open_in_new),
                              label: const Text('Original source'),
                            ),
                            TextButton.icon(
                              onPressed:
                                  reportingSource(
                                        item['source_url'] as String?,
                                      ) ==
                                      null
                                  ? null
                                  : () => reportContentAtSource(
                                      context,
                                      item['source_url'] as String?,
                                    ),
                              icon: const Icon(Icons.flag_outlined),
                              label: const Text('Report content'),
                            ),
                            TextButton.icon(
                              onPressed: source == null
                                  ? null
                                  : () => Clipboard.setData(
                                      ClipboardData(text: source.toString()),
                                    ),
                              icon: const Icon(Icons.copy),
                              label: const Text('Copy source'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LibraryItemsPage extends StatefulWidget {
  const _LibraryItemsPage({
    required this.state,
    required this.engine,
    this.name,
  });
  final _YasomiAppState state;
  final Engine engine;
  final String? name;
  @override
  State<_LibraryItemsPage> createState() => _LibraryItemsPageState();
}

class _LibraryItemsPageState extends State<_LibraryItemsPage> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final keys = widget.name == null
        ? widget.state.favoriteKeys
        : widget.state.collections[widget.name] ?? <String>{};
    final items = keys
        .map((k) => widget.state.favorites[k])
        .whereType<Json>()
        .where(
          (m) =>
              '${m['title']} ${m['author']} ${(m['tags'] as List?)?.join(' ')}'
                  .toLowerCase()
                  .contains(query.toLowerCase()),
        )
        .toList();
    final body = Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            onChanged: (value) => setState(() => query = value),
            decoration: const InputDecoration(
              labelText: 'Search saved images',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
        Expanded(
          child: MediaGrid(
            emptyText: query.isEmpty
                ? 'Your saved inspirations will appear here.'
                : 'No saved images match this search.',
            items: items,
            cardWidth: widget.state.cardWidth,
            animatePreviews: widget.state.animatePreviews,
            saved: widget.state.favoriteKeys.toSet(),
            isSaved: widget.state.isFavorite,
            favoriteError: () => widget.state.storageError,
            downloadError: () => widget.state.storageError,
            favorite: (item) {
              widget.state.favorite(item);
              setState(() {});
            },
            collection: (item) => widget.state.addToCollection(context, item),
            enqueue: (item) => widget.state.queueDownload(item, widget.engine),
          ),
        ),
      ],
    );
    return widget.name == null
        ? body
        : Scaffold(
            appBar: AppBar(title: Text(widget.name!)),
            body: body,
          );
  }
}

class _CollectionsPage extends StatefulWidget {
  const _CollectionsPage({required this.state, required this.engine});
  final _YasomiAppState state;
  final Engine engine;
  @override
  State<_CollectionsPage> createState() => _CollectionsPageState();
}

class _CollectionsPageState extends State<_CollectionsPage> {
  String query = '';
  Iterable<MapEntry<String, Set<String>>> get matchingCollections =>
      widget.state.collections.entries.where(
        (entry) => entry.key.toLowerCase().contains(query.trim().toLowerCase()),
      );
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              'Your collections',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
          FilledButton.icon(
            onPressed: () async {
              final name = await widget.state.askText(
                context,
                'New collection',
                validate: widget.state.newCollectionNameProblem,
              );
              if (name != null && name.isNotEmpty && mounted) {
                widget.state.changeLibrary((saved, groups, covers, _) {
                  groups.putIfAbsent(name, () => {});
                });
                setState(() {});
              }
            },
            icon: const Icon(Icons.add),
            label: const Text('New'),
          ),
        ],
      ),
      const SizedBox(height: 16),
      if (widget.state.collections.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Create a collection, then add images from the media viewer.',
          ),
        ),
      TextField(
        maxLength: 120,
        onChanged: (value) => setState(() => query = value),
        decoration: const InputDecoration(
          labelText: 'Search collections',
          prefixIcon: Icon(Icons.search),
          counterText: '',
        ),
      ),
      if (widget.state.collections.isNotEmpty && matchingCollections.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text('No matching collections.'),
        ),
      ...matchingCollections.map((entry) {
        final cover =
            widget.state.favorites[widget.state.collectionCovers[entry.key]] ??
            entry.value
                .map((k) => widget.state.favorites[k])
                .whereType<Json>()
                .firstOrNull;
        return Card(
          child: ListTile(
            leading: cover?['preview_url'] is String
                ? SizedBox(
                    width: 48,
                    height: 48,
                    child: NativeMediaImage(
                      provider: cover!['provider'] as String,
                      url: cover['preview_url'] as String,
                      size: 96,
                      fit: BoxFit.cover,
                    ),
                  )
                : const Icon(Icons.collections_bookmark_outlined),
            title: Text(entry.key),
            subtitle: Text(
              '${entry.value.where(widget.state.favorites.containsKey).length} images',
            ),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => _LibraryItemsPage(
                  state: widget.state,
                  engine: widget.engine,
                  name: entry.key,
                ),
              ),
            ),
            trailing: PopupMenuButton<String>(
              onSelected: (action) async {
                if (action == 'cover') {
                  final candidates = entry.value
                      .where(widget.state.favorites.containsKey)
                      .toList();
                  final chosen = await showDialog<String>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Choose collection cover'),
                      content: SizedBox(
                        width: 480,
                        height: 360,
                        child: candidates.isEmpty
                            ? const Text(
                                'Add a saved image to this collection first.',
                              )
                            : ListView.builder(
                                itemCount: candidates.length,
                                itemBuilder: (_, index) {
                                  final key = candidates[index];
                                  final item = widget.state.favorites[key]!;
                                  return ListTile(
                                    title: Text(item['title'] as String),
                                    subtitle: Text(item['provider'] as String),
                                    onTap: () => Navigator.pop(context, key),
                                  );
                                },
                              ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        ),
                      ],
                    ),
                  );
                  if (chosen != null &&
                      mounted &&
                      entry.value.contains(chosen)) {
                    widget.state.changeLibrary((saved, groups, covers, _) {
                      covers[entry.key] = chosen;
                    });
                    setState(() {});
                  }
                }
                if (!context.mounted) return;
                if (action == 'rename') {
                  final name = await widget.state.askText(
                    context,
                    'Rename collection',
                    initial: entry.key,
                    validate: (name) => name == entry.key
                        ? null
                        : widget.state.newCollectionNameProblem(name),
                  );
                  if (name != null &&
                      name.isNotEmpty &&
                      !widget.state.collections.containsKey(name) &&
                      mounted) {
                    widget.state.changeLibrary((saved, groups, covers, _) {
                      groups[name] = groups.remove(entry.key)!;
                      final cover = covers.remove(entry.key);
                      if (cover != null) {
                        covers[name] = cover;
                      }
                    });
                    setState(() {});
                  }
                }
                if (action == 'remove') {
                  if (!context.mounted) return;
                  final yes = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: Text('Remove ${entry.key}?'),
                      content: const Text(
                        'Saved favorites and downloaded files are preserved.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('Cancel'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('Remove'),
                        ),
                      ],
                    ),
                  );
                  if (yes == true && mounted) {
                    widget.state.changeLibrary((saved, groups, covers, _) {
                      groups.remove(entry.key);
                      covers.remove(entry.key);
                    });
                    setState(() {});
                  }
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Rename')),
                PopupMenuItem(value: 'cover', child: Text('Choose cover')),
                PopupMenuItem(
                  value: 'remove',
                  child: Text('Remove collection'),
                ),
              ],
            ),
          ),
        );
      }),
    ],
  );
}

class _DownloadsPage extends StatefulWidget {
  const _DownloadsPage({required this.state, required this.engine});
  final _YasomiAppState state;
  final Engine engine;
  @override
  State<_DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<_DownloadsPage> {
  final exporting = <String>{};
  Future<void> exportJob(Json job, bool share) async {
    final id = job['id'] as String;
    if (!exporting.add(id)) return;
    setState(() {});
    try {
      final result = await AndroidDownloadExports().export(job, share: share);
      // Publication belongs to app-owned history even if this page was left.
      // A deliberately cleared history entry must not be recreated.
      if (result['status'] == 'saved' &&
          widget.state.mounted &&
          widget.state.downloads.any((entry) => identical(entry, job))) {
        widget.state.setState(() {
          job['galleryUri'] = result['uri'];
          job['exportStatus'] = 'Saved to Pictures / Yasomi';
        });
        await widget.state.save();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result['status'] == 'share_required'
                  ? result['message'] as String
                  : share
                  ? 'Android share chooser opened; source attribution is included.'
                  : 'Saved to Pictures / Yasomi.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Export failed. The private download is retained.'),
          ),
        );
      }
    } finally {
      exporting.remove(id);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    children: [
      Text('Downloads', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 12),
      Text(
        'Files are verified before completion. Up to ${widget.state.downloadConcurrency} workers per batch; original source permissions apply.',
      ),
      if (widget.state.downloads.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text('Download permitted media from the image viewer.'),
        ),
      ...widget.state.downloads.map(
        (job) => Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (job['media'] as Json)['title'] as String? ??
                      job['filename'] as String,
                ),
                Text(
                  '${job['status']} · ${((job['bytes'] as num? ?? 0) / 1024).toStringAsFixed(0)} KiB',
                ),
                if (job['status'] == 'Downloading')
                  LinearProgressIndicator(
                    value: job['total'] is num && (job['total'] as num) > 0
                        ? (job['bytes'] as num) / (job['total'] as num)
                        : null,
                  ),
                if (job['path'] != null) SelectableText(job['path'] as String),
                if (job['exportStatus'] is String)
                  Text(job['exportStatus'] as String),
                if (job['media'] is Json)
                  Text(
                    '${(job['media'] as Json)['author'] ?? 'Creator not supplied'} · ${(job['media'] as Json)['license'] ?? 'License not supplied'}',
                  ),
                if (job['error'] != null)
                  Text(
                    job['error'] as String,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                Wrap(
                  children: [
                    if (['Queued', 'Downloading'].contains(job['status']))
                      TextButton(
                        onPressed: () async {
                          await widget.state.cancelJob(job, widget.engine);
                          if (mounted) setState(() {});
                        },
                        child: const Text('Cancel'),
                      ),
                    if ([
                      'Failed',
                      'Cancelled',
                      'Interrupted',
                    ].contains(job['status']))
                      TextButton(
                        onPressed: () {
                          widget.state.setState(() {
                            job['status'] = 'Queued';
                            job.remove('error');
                          });
                          setState(() {});
                          widget.state.runDownloads(widget.engine);
                        },
                        child: const Text('Retry'),
                      ),
                    if (Platform.isAndroid && job['status'] == 'Complete') ...[
                      TextButton(
                        onPressed:
                            exporting.contains(job['id']) ||
                                job['galleryUri'] != null
                            ? null
                            : () => exportJob(job, false),
                        child: Text(
                          job['galleryUri'] == null
                              ? 'Save to gallery'
                              : 'Saved to gallery',
                        ),
                      ),
                      TextButton(
                        onPressed: exporting.contains(job['id'])
                            ? null
                            : () => exportJob(job, true),
                        child: const Text('Share with attribution'),
                      ),
                    ],
                    if (!Platform.isAndroid && job['path'] != null)
                      TextButton(
                        onPressed: () => Clipboard.setData(
                          ClipboardData(text: job['path'] as String),
                        ),
                        child: const Text('Copy file path'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

class _ProviderManagement extends ConsumerStatefulWidget {
  const _ProviderManagement({required this.state});
  final _YasomiAppState state;
  @override
  ConsumerState<_ProviderManagement> createState() =>
      _ProviderManagementState();
}

class _ProviderManagementState extends ConsumerState<_ProviderManagement> {
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Manage providers')),
    body: ref
        .watch(providersProvider)
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, st) => Center(child: Text('$e')),
          data: (providers) {
            final order = [
              ...widget.state.providerOrder.where(
                (id) => providers.any((p) => p['id'] == id),
              ),
              ...providers
                  .map((p) => p['id'] as String)
                  .where((id) => !widget.state.providerOrder.contains(id)),
            ];
            return ReorderableListView(
              onReorderItem: (oldIndex, newIndex) {
                final item = order.removeAt(oldIndex);
                order.insert(newIndex, item);
                widget.state.updatePreferences({'providerOrder': order});
                setState(() {});
              },
              children: order.map((id) {
                final p = providers.firstWhere((p) => p['id'] == id);
                return CheckboxListTile(
                  key: ValueKey(id),
                  title: Text(p['name'] as String),
                  subtitle: Text('${p['category']} · ${p['status']}'),
                  value: !widget.state.hidden.contains(id),
                  onChanged: (visible) {
                    widget.state.toggleProviderPreference('hidden', id);
                    setState(() {});
                  },
                );
              }).toList(),
            );
          },
        ),
  );
}
