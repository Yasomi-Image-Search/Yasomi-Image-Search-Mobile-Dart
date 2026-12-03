# Verification

Executed on Windows 11 x64 with Flutter 3.50.0, Dart 3.14.0, Rust 1.99.1, Visual Studio Build Tools 2022, Android SDK 36/JDK 21. Engine revision: `4f19411a8ab3699342ea1dea620402a7ddb653bd`.

- Desktop and Android: `flutter analyze` passed; 14 deterministic tests passed, including account isolation, stale search suppression, persisted preferences/collections, real GIF codec playback/pause, decode budgets, viewer navigation, and private-record backup filtering.
- Desktop: `flutter test integration_test/simple_test.dart -d windows` passed using the built Rust dynamic library. This verifies 30 registered providers, rejection of a private-IP media URL, and real provider/collection navigation.
- Android: the same native integration passed on the Android 35 x86_64 Pixel 6 emulator with WHPX acceleration. A stalled initial host runner was restarted; the diagnostic retry passed in 29.8 seconds including installation, with the device test taking 6 seconds.
- Rust bridge wrapper: three deterministic unit tests passed (account/vault validation); shared engine unit/live-provider verification is recorded by the engine repository.
- Windows release and unsigned Android universal APK/AAB builds are being refreshed after the final library-backup changes. Artifact hashes and runtime observations will be recorded after completion. Old build output is not evidence for the current source.

Widget tests use an injected engine fixture. Native integration uses the actual generated flutter_rust_bridge library but does not call live search APIs. A client-level live Openverse workload and measured CPU/memory benchmark remain pending. No production signed release, Android signing key, publisher update trust key, or Pinterest OAuth service is provisioned. No production release has been published.

Perceptual similarity controls, custom collection covers, image-byte clipboard/share integration, optional search history, advanced provider filters, and signed-update client UI remain pending; these are not advertised as working features.
Current safeguard checkpoint: final engine pin `3a09aecdad8b2847bfdbc9656372db5adafe453a`, updater verifier `8a1e0d2edf6d9dca8561940e2f4d07ae426ba818`. Both clients pass clean app analysis and 18 widget/account/actual-codec tests. Five native wrapper unit tests pass, including pre-network media cancellation cleanup and missing publisher trust rejection. The synthetic aggregate-budget GIF has 65 one-pixel image frames on a valid 512×512 logical canvas; playback is blocked by its total source-canvas budget.

Windows native integration passed a temporary real OS-vault write/read/delete roundtrip and real home/collections navigation. Framework screenshots under docs/screenshots are from the native running app and real engine catalog, with no fixture providers or downloaded artwork. The Windows Cargokit wrapper was exercised with an invalid tool command and correctly returned exit 1. Earlier universal Android output was rejected because native libraries were absent for two ABIs; the new package verifier rejects that artifact. Rebuilding current complete artifacts and Android Keystore integration remain in progress.
