# Automatic provider download folders

New queued downloads capture `<selected root>/<provider>` before entering history.
The provider component permits only bounded lowercase identifiers and excludes
Windows device names; paths, separators and traversal components are rejected.
Changing the selected root later does not redirect an already prepared job.
The native engine creates the destination and retains its atomic no-overwrite,
validation, cancellation and receipt rules. No provider filename prefix is used
as a substitute for an actual directory.

Existing files and recorded history paths are retained. A legacy queued record
without a captured directory resolves a provider folder when its worker starts;
records that already contain a destination retain that destination.

Android private downloads use `app_flutter/Yasomi/<provider>`. Gallery exports use
`Pictures/Yasomi/<provider>` through MediaStore on Android10+, with pending rows
published only after complete receipt-verified copying. The native export boundary
accepts only the exact corresponding provider child or the legacy flat Yasomi
root, validates canonical ownership, and never opens arbitrary nested paths or
content URIs as private files. Legacy flat downloads can still be shared or saved.
Android9 and earlier retain the existing explicit Share fallback.

Verification must run on GitHub Actions. Focused tests cover path/traversal/device
names, distinct provider queues and captured roots. The real controller workload
asserts the completed file's parent directory and emits
`download_provider_directory=true`. Android's actual export integration additionally
queries the stored MediaStore relative path, checks original bytes, exports a
legacy flat fixture, and rejects a different provider, traversal identifier, URI,
wrong receipt and a valid image outside the allowed root. New checks are not a
successful qualification until their exact hosted source gate passes.
Path construction follows the [Dart directory URI contract](https://api.dart.dev/dart-io/Directory/uri.html).
Completed-file proof uses [filesystem object identity](https://api.dart.dev/dart-io/FileSystemEntity/identical.html)
instead of string equality, because native receipts canonicalize paths and OS
aliases can spell the same directory differently. Android gallery placement uses
[MediaStore RELATIVE_PATH](https://developer.android.com/reference/android/provider/MediaStore.MediaColumns#RELATIVE_PATH).