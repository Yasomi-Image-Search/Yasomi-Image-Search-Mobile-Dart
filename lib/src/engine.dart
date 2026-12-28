import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'rust/api/simple.dart' as native;
import 'rust/frb_generated.dart';

typedef Json = Map<String, dynamic>;

const _mediaFields = {
  'provider',
  'id',
  'title',
  'source_url',
  'description',
  'author',
  'author_url',
  'preview_url',
  'original_url',
  'license',
  'attribution',
  'published_at',
  'width',
  'height',
  'format',
  'media_type',
  'file_size',
  'tags',
  'rating',
  'download_allowed',
};

final _publicMetadataProviders = <String>{
  'openverse',
  'nasa',
  'artic',
  'wikimedia',
  'safebooru',
  'wallhaven',
  'archive',
  'met',
};
void _readStoragePolicies(List<Json> providers) {
  final allowed = providers
      .where((p) {
        final policy = p['policy'];
        return policy is Map
            ? policy['store_public_metadata'] == true
            : _publicMetadataProviders.contains(p['id']);
      })
      .map((p) => p['id'])
      .whereType<String>()
      .toSet();
  _publicMetadataProviders
    ..clear()
    ..addAll(allowed.difference({'pinterest', 'giphy', 'klipy'}));
}

bool permittedLibraryMedia(Json item) {
  if (item['provider'] is! String ||
      !RegExp(r'^[a-z0-9_-]{1,64}$').hasMatch(item['provider'] as String) ||
      !_publicMetadataProviders.contains(item['provider']) ||
      item['id'] is! String ||
      (item['id'] as String).isEmpty ||
      (item['id'] as String).length > 256 ||
      item['title'] is! String ||
      (item['title'] as String).length > 4096) {
    return false;
  }
  if (item['source_url'] is! String ||
      (item['source_url'] as String).length > 4096 ||
      publicHttps(item['source_url'] as String) == null) {
    return false;
  }
  for (final (key, maximum) in [
    ('description', 65536),
    ('attribution', 65536),
    ('author', 4096),
    ('author_url', 4096),
    ('preview_url', 4096),
    ('original_url', 4096),
    ('license', 4096),
    ('published_at', 128),
    ('format', 128),
    ('media_type', 128),
    ('rating', 128),
  ]) {
    final value = item[key];
    if (value != null && (value is! String || value.length > maximum)) {
      return false;
    }
  }
  final size = item['file_size'];
  if (size != null && (size is! int || size < 0 || size > 0x7fffffffffffffff)) {
    return false;
  }
  if (item['download_allowed'] != null && item['download_allowed'] is! bool) {
    return false;
  }
  if (item['metadata'] != null && item['metadata'] is! Map) {
    return false;
  }
  for (final key in ['width', 'height']) {
    if (item[key] != null &&
        (item[key] is! int ||
            (item[key] as int) <= 0 ||
            (item[key] as int) > 100000)) {
      return false;
    }
  }
  final tags = item['tags'];
  if (tags != null &&
      (tags is! List ||
          tags.length > 256 ||
          tags.any((tag) => tag is! String || tag.length > 128))) {
    return false;
  }
  return true;
}

// Persist only the public media schema. Provider-specific objects and credentials
// never belong in library backups, including nested duplicate source records.
Json? publicLibraryRecord(Json item) {
  if (!permittedLibraryMedia(item)) {
    return null;
  }
  final record = _plainPublicMedia(item);
  final sources = item['_sources'];
  if (sources is List) {
    record['_sources'] = sources
        .whereType<Json>()
        .where(permittedLibraryMedia)
        .map((source) => publicLibraryRecord({...source}..remove('_sources'))!)
        .toList();
  }
  return record;
}

Json _plainPublicMedia(Json item) => {
  for (final name in _mediaFields)
    if (item.containsKey(name)) name: item[name],
  'metadata': publicRecordMetadata(item['metadata']),
};

const maxNativeDownloadMediaBytes = 128 * 1024;

/// Match only previews from the Engine's reusable-license provider allowlist.
bool maySampleResultPreview(Json result) {
  if (!const {
        'openverse',
        'wikimedia',
        'artic',
        'met',
      }.contains(result['provider']) ||
      result['media_type'] != 'image' ||
      result['preview_url'] == result['original_url']) {
    return false;
  }
  final license = (result['license'] as String?)?.trim().toLowerCase();
  return const {
        'cc0',
        'cc0-1.0',
        'pd',
        'pdm',
        'public domain',
        'by',
        'by-sa',
        'by-nc',
        'by-nc-sa',
        'by-nd',
        'by-nc-nd',
      }.contains(license) ||
      (license != null &&
          RegExp(
            r'^(cc by(?:-sa|-nc|-nc-sa|-nd|-nc-nd)?|gfdl) (1\.[0-3]|2\.[015]|3\.0|4\.0)$',
          ).hasMatch(license));
}

/// The selected file's provenance travels to Rust; UI/library groups stay local.
Json selectedDownloadMedia(Json item) {
  if (!permittedLibraryMedia(item) || item['download_allowed'] != true) {
    throw const FormatException('This source does not permit image downloads');
  }
  final selected = _plainPublicMedia(item);
  if (utf8.encode(jsonEncode(selected)).length > maxNativeDownloadMediaBytes) {
    throw const FormatException(
      'Selected download metadata exceeds 128 KiB; no download was queued',
    );
  }
  return selected;
}

Json publicRecordMetadata(dynamic value) {
  if (value is! Map) {
    return {};
  }
  final kept = <String, dynamic>{};
  for (final name in [
    'artwork_date',
    'creation_date',
    'publisher_center',
    'posted_by',
  ]) {
    final text = value[name];
    if (text is String && text.length <= 4096) kept[name] = text;
  }
  for (final name in ['license_url', 'artist_source_url', 'poster_url']) {
    final url = value[name];
    if (url is String && url.length <= 4096 && publicHttps(url) != null) {
      kept[name] = url;
    }
  }
  final images = value['additional_images'];
  if (images is List) {
    kept['additional_images'] = images
        .whereType<String>()
        .where((url) => url.length <= 4096 && publicHttps(url) != null)
        .take(16)
        .toList();
  }
  return kept;
}

/// Select card candidates using the engine's canonical filter decision, while
/// leaving every source record attached for attribution in the viewer.
List<Json> matchingDisplaySources(Json item, {required bool filtersActive}) {
  final sources =
      (item['_sources'] as List?)?.whereType<Json>().toList() ?? [item];
  final matched = item['_matching_source_keys'];
  if (matched is List) {
    final keys = matched.whereType<String>().toSet();
    return sources
        .where(
          (source) => keys.contains('${source['provider']}:${source['id']}'),
        )
        .toList();
  }
  if (filtersActive) {
    return sources
        .where(
          (source) =>
              source['provider'] == item['provider'] &&
              source['id'] == item['id'],
        )
        .toList();
  }
  return sources;
}

abstract class Engine {
  Future<List<Json>> providers();
  Future<Json> search(
    String query,
    String provider,
    int page, {
    bool safeOnly = true,
    List<String> excludedTags = const [],
    String? requestId,
  });
  Future<void> cancelSearch(String requestId) async {}
  Future<Uint8List> mediaBytes(
    String url, {
    String provider = 'openverse',
    String? requestId,
  }) => Future.error(StateError('Native media loading unavailable'));
  Future<void> cancelMedia(String requestId) async {}
  Future<Json?> checkUpdates(bool prerelease, String trustedKey) =>
      Future.error(StateError('Native updates unavailable'));
  Future<List<Json>> present(
    List<Json> results,
    String query,
    String ordering,
    List<String> providerOrder, {
    Json filters = const {},
    Json? previewSamples,
  }) => Future.error(StateError('Native result presentation unavailable'));
  Future<void> configureCache(int bytes, int ttlSeconds) async {}
  Future<void> clearCache() async {}
  Future<Json> download(
    Json media,
    String directory,
    String filename,
    String jobId,
  ) => Future.error(StateError('Native downloads unavailable'));
  Future<void> cancelDownload(String jobId) async {}
  Future<Json> downloadProgress(String jobId) async => {};
}

final engineProvider = Provider<Engine>((ref) => NativeEngine());
final providersProvider = FutureProvider<List<Json>>(
  (ref) => ref.watch(engineProvider).providers(),
);

class NativeEngine implements Engine {
  static bool _nativeReady = false;
  static Future<void> initialize() async {
    await RustLib.init();
    _nativeReady = true;
    await NativeEngine().providers();
  }

  @override
  Future<List<Json>> providers() async {
    final providers = (jsonDecode(await native.providersJson()) as List)
        .cast<Json>();
    _readStoragePolicies(providers);
    return providers;
  }

  @override
  Future<Json> search(
    String query,
    String provider,
    int page, {
    bool safeOnly = true,
    List<String> excludedTags = const [],
    String? requestId,
  }) => (() {
    final job =
        requestId ??
        'search-${DateTime.now().microsecondsSinceEpoch}-${_searchSequence++}';
    final request = jsonEncode({
      'protocol_version': 1,
      'query': query,
      'providers': [provider],
      'page': page,
      'safe_only': safeOnly,
      'excluded_tags': excludedTags,
    });
    native.registerSearchJob(jobId: job);
    return native
        .searchCancellableJson(jobId: job, request: request)
        .then((response) => jsonDecode(response) as Json);
  })();
  static int _searchSequence = 0;
  @override
  Future<void> cancelSearch(String requestId) async {
    native.cancelSearch(jobId: requestId);
  }

  @override
  Future<Uint8List> mediaBytes(
    String url, {
    String provider = 'openverse',
    String? requestId,
  }) => (() {
    final job =
        requestId ??
        'media-${DateTime.now().microsecondsSinceEpoch}-${_mediaSequence++}';
    native.registerMediaJob(jobId: job);
    return native.mediaBytes(provider: provider, url: url, jobId: job);
  })();
  static int _mediaSequence = 0;
  @override
  Future<void> cancelMedia(String requestId) async {
    native.cancelMediaJob(jobId: requestId);
  }

  @override
  Future<Json?> checkUpdates(bool prerelease, String trustedKey) async =>
      jsonDecode(
        await native.checkUpdatesJson(
          currentVersion: '0.1.1',
          prerelease: prerelease,
          trustedKey: trustedKey,
        ),
      ) as Json?;
  @override
  Future<void> configureCache(int bytes, int ttlSeconds) =>
      native.configureMediaCache(bytes: bytes, ttlSeconds: ttlSeconds);
  @override
  Future<void> clearCache() => native.clearMediaCache();
  @override
  Future<List<Json>> present(
    List<Json> results,
    String query,
    String ordering,
    List<String> providerOrder, {
    Json filters = const {},
    Json? previewSamples,
  }) async => (jsonDecode(
    await native.presentResultsJson(
      request: jsonEncode({
        'results': results,
        'query': query,
        'ordering': ordering,
        'provider_order': providerOrder,
        'filters': filters,
        'preview_samples': ?previewSamples,
      }),
    ),
  ) as List).cast<Json>();
  @override
  Future<Json> download(
    Json media,
    String directory,
    String filename,
    String jobId,
  ) => (() {
    final encoded = jsonEncode(selectedDownloadMedia(media));
    native.registerDownloadJob(jobId: jobId);
    return native
        .downloadJson(
          media: encoded,
          directory: directory,
          filename: filename,
          jobId: jobId,
        )
        .then((response) => jsonDecode(response) as Json);
  })();
  @override
  Future<void> cancelDownload(String jobId) async {
    native.cancelDownload(jobId: jobId);
  }

  @override
  Future<Json> downloadProgress(String jobId) async =>
      jsonDecode(await native.downloadProgress(jobId: jobId)) as Json;
}

/// Pinterest has no accountless search API, so its own results page opens instead.
Uri? websiteUri(Json provider, String query) {
  final uri = publicHttps(provider['homepage'] as String?);
  final text = query.trim();
  return provider['id'] == 'pinterest' && text.isNotEmpty
      ? uri?.replace(path: '/search/pins/', queryParameters: {'q': text})
      : uri;
}

Uri? publicHttps(String? value) {
  final raw = value ?? '';
  if (raw.isEmpty || raw.length > 16 * 1024) return null;
  if (NativeEngine._nativeReady) {
    try {
      final normalized = native.canonicalPublicHttps(value: raw);
      return normalized == null ? null : Uri.tryParse(normalized);
    } catch (_) {
      return null;
    }
  }
  final authority = RegExp(
    r'^https://([^/?#]*)',
    caseSensitive: false,
  ).firstMatch(raw)?.group(1);
  if (authority == null ||
      authority.contains('%') ||
      authority.contains('\\') ||
      authority.codeUnits.any((c) => c > 0x7f)) {
    return null;
  }
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.hasPort && uri.port != 443)) {
    return null;
  }
  final host = uri.host.toLowerCase();
  final labels = host.split('.');
  final dnsLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  // Browsers map Unicode/escaped hosts and legacy numeric IPv4 differently to Uri.
  // Accept ASCII DNS labels (including punycode), never a numeric final label.
  if (!host.contains('.') ||
      host.length > 253 ||
      labels.any((label) => !dnsLabel.hasMatch(label)) ||
      RegExp(r'^(?:[0-9]+|0x[0-9a-f]*)$').hasMatch(labels.last) ||
      host.endsWith('.') ||
      host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.contains(':')) {
    return null;
  }
  return uri;
}
