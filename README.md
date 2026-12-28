# Yasomi · Android

Native Flutter Android client for the shared Rust image-discovery engine. AMOLED black, purple accents, source attribution and local data by default. No Yasomi account or local server is required. There is no iOS client.

## Features

- Categorized provider directory with pins, hiding and ordering; clearly labeled external-browser modes for unavailable integrations.
- Single-provider and progressive Hybrid Search with three provider workers, exact failed-page retries, saved provider presets, cancellation and stale-response guards. Presets show currently available providers; editing an unsubmitted query clears continuation state.
- Responsive lazy masonry, grouped sections, source tabs and side-by-side views. The Rust engine preserves original sources when grouping exact duplicates and offers balanced/local-relevance ordering.
- Zoom/pan viewer, previous/next navigation, immersive viewing, source/image URL copying, creator/license metadata and grouped source links.
- Native byte-limited HTTPS media loading, bounded decoding, static offscreen previews and explicit GIF/WebP play/pause. Performance/reduced-motion preferences suppress playback; large animations remain static.
- Local favorites/collections/covers, metadata backup/merge, optional private history, and a download queue with progress/cancellation/retry, 1–4 bounded workers and safe filename templates.
- Scoped Android gallery saving and FileProvider sharing of completed permitted images; see [native export behavior and hosted verification](docs/ANDROID_EXPORTS.md). Attribution and source remain in history and share captions.
- Persisted appearance/provider preferences, metadata filters, adjustable grid size, preference export/reset and a public thumbnail memory cache with budget, expiry and clear controls.
- Read-only Pinterest Account Manager through an approved application's separately deployed OAuth service and external browser. Android Keystore-backed secure storage holds tokens; private results remain in memory and never enter public backups/cache.
- Accountless Pinterest search shows Pinterest's own page inside the app through Android System WebView (`webview_flutter`). Cookies are cleared when the page closes. Safe Search and blocked tags do not apply there.

The engine is pinned in rust/Cargo.toml and rust/Cargo.lock. Read the [provider matrix](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Engine/blob/main/PROVIDERS.md) for real API availability and restrictions. A card does not imply a native adapter. Unknown ratings are hidden by default. Saving a public source bookmark does not imply image download permission.

## Build and verification

Requires Flutter 3.50.0 / Dart 3.14, Rust 1.99.1 managed by rustup, Android SDK 36, the Flutter-selected NDK and JDK 21. Minimum Android API follows Flutter (24 or newer). Windows also requires Visual Studio C++ tools for host Rust tooling; Android native code uses the NDK.

```sh
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze
flutter test
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
flutter build apk --release
flutter build apk --release --split-per-abi
flutter build appbundle --release
# With a connected test device/emulator:
flutter test integration_test/simple_test.dart -d DEVICE_ID
```

Outputs are under build/app/outputs/flutter-apk/ and build/app/outputs/bundle/release/. Release signing is intentionally unconfigured: these are unsigned intermediate artifacts, not installable production releases. Device integration tests use Android's normal debug signing/install mechanism. Final package inventory, signing and publication belong exclusively to the [Installer repository](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Installer).

Regenerate bindings with flutter_rust_bridge_codegen generate using pinned generator 2.11.1. A temporary Cargo patch to a sibling engine supports local development; remove it and regenerate the lockfile before publishing. Do not commit machine-specific paths. Vendored Cargokit retains its MIT notice; local fixes support numeric rustup toolchains and SDK 36.

See [verification evidence](docs/VERIFICATION.md) for commands actually executed. Unit/widget fixtures do not prove live provider access. The opt-in integration_test/live_performance_test.dart requires --dart-define=YASOMI_LIVE_TESTS=true and makes real requests.

## Limits

Pinterest live login needs an approved application and trusted HTTPS service deployment. Write scopes/actions, perceptual similarity controls, image-byte clipboard export and provider-specific remote filters remain pending. Manual signed update discovery is disabled until a trusted publisher key is configured; no production update claim is made. Fetched metadata uses a fair moving window of 600 records and 4 MiB; older records are released visibly while paging continues. Local filter decisions come from Rust and preserve full source credits. Media is limited to 12 MiB encoded, 32 megapixels intrinsic and a 2048-pixel viewer decode edge. Animations above 120 frames, 4 megapixels per canvas or 16 megapixels across source frames remain static. The Android publication candidate passed the complete debug API 35 workflow, including duplicate preservation and cancellation before start ([run 48365046153](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Mobile-Dart/actions/runs/48365046153)). Full three-ABI release-package qualification remains a separate required gate. Scoped gallery/share code has a separate mandatory API 35 fixture roundtrip. No claim is made for unexecuted platform checks.

Project code is GPL-3.0-or-later. Artwork remains its creators' property. Flutter, Dart, FRB, Riverpod, Material UI and Cargokit retain their notices; Settings → Licenses shows package licenses. No telemetry, ads, passwords/session-cookie collection or plaintext token storage is implemented.

Manual update discovery uses the Installer repository's pinned Ed25519 verifier on a worker. Settings offers stable/prerelease checks, release notes and the central Releases link. Without `--dart-define=YASOMI_UPDATE_PUBLIC_KEY=AUTHENTICATED_64_HEX_PUBLIC_KEY`, checking is explicitly unconfigured. No production trust anchor is provisioned. The client never executes or silently installs an update asset.

Media requests register bounded native jobs synchronously before dispatch. Offscreen disposal cancels queued or active fetches; four fetch slots and two decoder slots bound concurrent work. Codec-internal caching remains controlled by Flutter/Skia, so these limits are not a hard process-memory guarantee. Flutter desktop credentials use a separate `pinterest-flutter` OS-vault provider namespace from the Rust edition; Android uses its application Keystore namespace. Per-account refreshes are serialized, and disconnect invalidates in-flight results before credential writes/private data delivery.
Local search history is opt-in: Private search is enabled by default. Normal mode retains at most 100 bounded queries on this device; history can be filtered, copied for reuse, or cleared, and is excluded from backups. Settings exports only validated nonsensitive preferences; library/preference restoration applies the actual cache configuration. Reset preserves saved media, history and downloads. Image grid size changes column layout. Collections can choose a cover from their permitted saved media; cover identity follows rename and backup restoration.

Verification runs in GitHub Actions. Local builds, emulators and benchmarks were stopped at the user's request; historical local results in docs/VERIFICATION.md remain labeled evidence for their recorded revisions. Current changes must pass the remote workflow before release packaging.
Filename templates support `{provider}`, `{id}`, `{title}`, `{date}` and `{ext}`, retain a unique job suffix, reject unsafe paths/control characters and remain within the native 180-byte UTF-8 filename budget. Android always stages files under its private documents/Yasomi directory; a content URI is never a filesystem destination. On API 29+, Save to gallery publishes a verified image in Pictures/Yasomi. Android 24–28 explicitly uses the system share chooser as the safe export fallback. No broad storage permission is requested. Opening a chooser does not imply recipient delivery.

Hosted native evidence is collected only after PNG checksum/termination and workflow-schema validation. Final success requires real completed workflow flags; failed diagnostic JSON is retained separately as failure evidence. The opt-in live harness and release measurements remain distinct: emulator debug timings are diagnostic, not comparable release-performance numbers. The current development session performs builds, tests, formatting and emulator work only on GitHub Actions.

Public library snapshots share an 8 MiB complete-backup budget, including every retained source credit. Oversized or invalid additions and merges leave the existing library intact; collection covers must reference saved members. See [library safety](docs/LIBRARY_SAFETY.md).

Local history supplies up to five matching query suggestions when Private search is off. Typing does not send a request; selecting a suggestion submits it. Collection names can be filtered locally. The source-preserving viewer supports additional images from a post and permitted favorite/collection/download actions.

Media cards provide right-click and long-press menus using the existing source-aware viewer, favorite, collection, download and HTTPS URL actions. Restricted actions remain disabled. The viewer reads committed favorite membership after an action and displays library rejection feedback without an optimistic saved icon.

Viewer and menu downloads acknowledge actual queue insertion; rejected metadata, templates, destinations and full queues do not claim acceptance or evict prior history. Each admitted job retains its prepared directory. Full attribution is available in a bounded selectable-text dialog while the normal viewer remains compact. [Benchmark schema 2](docs/BENCHMARK_CONTRACT.md) separates encoded thumbnail bytes from decode/paint timings.
