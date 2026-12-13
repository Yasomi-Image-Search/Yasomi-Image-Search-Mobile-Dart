import 'package:flutter/services.dart';

import 'engine.dart';

Json downloadExportArguments(Json job) {
  final media = job['media'];
  final path = job['path'];
  final digest = job['sha256'];
  if (job['status'] != 'Complete' ||
      media is! Json ||
      !permittedLibraryMedia(media) ||
      !const [
        'openverse',
        'wikimedia',
        'artic',
        'met',
      ].contains(media['provider']) ||
      media['download_allowed'] != true ||
      path is! String ||
      path.isEmpty ||
      path.startsWith('content:') ||
      digest is! String ||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
    throw const FormatException(
      'Only completed permitted image downloads can be exported.',
    );
  }
  final source = publicHttps(media['source_url'] as String?);
  if (source == null) {
    throw const FormatException('A public source is required.');
  }
  final caption =
      '${media['title'] ?? 'Image'}\n${media['author'] ?? 'Creator not supplied'} · ${media['license'] ?? 'License not supplied'}\n${media['attribution'] ?? ''}\n$source';
  if (caption.length > 8192) {
    throw const FormatException(
      'Source attribution exceeds the Android export limit.',
    );
  }
  return {
    'path': path,
    'sha256': digest,
    'caption': caption,
    'provider': media['provider'],
  };
}

class AndroidDownloadExports {
  static const channel = MethodChannel('org.yasomi/downloads');
  Future<Json> export(Json job, {required bool share}) async {
    final result = Map<String, dynamic>.from(
      await channel.invokeMapMethod<String, dynamic>(
            share ? 'share' : 'saveGallery',
            downloadExportArguments(job),
          ) ??
          {},
    );
    if (!share && result['status'] == 'share_required') return result;
    final uri = Uri.tryParse(result['uri'] as String? ?? '');
    if (uri == null ||
        uri.scheme != 'content' ||
        uri.authority.isEmpty ||
        result['status'] != (share ? 'chooser_launched' : 'saved')) {
      throw const FormatException(
        'Android did not confirm the requested export.',
      );
    }
    return result;
  }
}
