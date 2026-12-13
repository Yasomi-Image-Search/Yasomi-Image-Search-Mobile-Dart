import 'dart:io';

/// One validated provider component below the user's selected download root.
String providerDownloadDirectory(String root, Object? provider) {
  if (!Directory(root).isAbsolute) {
    throw const FormatException('Choose an absolute download directory.');
  }
  if (provider is! String ||
      !RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(provider) ||
      RegExp(r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$').hasMatch(provider)) {
    throw const FormatException('Invalid provider download folder.');
  }
  return Directory.fromUri(Directory(root).uri.resolve(provider)).path;
}
