# Verification record

All current builds, SDK formatting, tests, emulator sessions, and benchmarks execute on GitHub Actions. Local source inspection and edits are not runtime evidence. Historical local checkpoints are retained in [VERIFICATION-HISTORY.md](VERIFICATION-HISTORY.md).

## Passing hosted checkpoints

| Source | Hosted run | What passed |
| --- | --- | --- |
| Desktop `5c61f06cf6402d48262fa048a3d6b2886719a69d` | [48140093803](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Desktop-Dart/actions/runs/48140093803) | Windows/Linux analysis, deterministic tests, native dependency audit, native wrapper tests, release builds, actual OS-vault roundtrips, smoke launch, and live Openverse release workflow. |
| Android candidate `622f2f2a6c43874fe7c9836d2c8fe2103f8cc15a` | [48365046153](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Mobile-Dart/actions/runs/48365046153) | Analysis/tests/audit and API 35 native registry, real temporary Keystore persistence, pre-start download cancellation, gallery/FileProvider/chooser fixture, and actual Openverse workflow including duplicate-file preservation. This isolated diagnostic branch intentionally did not build release packages. |

The Android candidate pins Engine `dd3ecfc06cf04bad169537f0826d68cd5ac923e3`. Its successful real-provider workload returned 20 records, fetched a 9,430-byte thumbnail, downloaded 51,657 bytes, retained the existing file on a duplicate publication attempt, and restored favorite/collection/cover/history state. The API 35 gallery/share test uses a separately identified generated image fixture; it is not alleged provider content. Secure-storage tests use temporary identities and clean up their own entries. No live Pinterest OAuth account test is claimed.

## Current qualification gates

- Desktop snapshot safety `3c00a84`: [48368152451](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Desktop-Dart/actions/runs/48368152451). The complete Windows/Linux/secrets run passed, including deterministic snapshot regressions, native vault checks, release builds, and live workflow.
- Android full qualification `b31194397d441b9a419dd0fa62a8b1917bedac01`: [48368592734](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Mobile-Dart/actions/runs/48368592734). The complete run passed: universal APK, all three split APKs, AAB, strict per-ABI ELF checks, and the same API 35 native/export/live/duplicate/cancellation assertions. These artifacts qualify this exact checkpoint, not later integrated source.
- Additional-image viewer/favorite source `6c78e9da872904fe4e512f1f78c916341e0e9eac` passed the complete [Windows/Linux run 48366055380](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Desktop-Dart/actions/runs/48366055380). It is being integrated into both client safety branches; the combined sources need fresh qualification. Desktop native image clipboard source `e9f2706` passed the complete [Windows/Linux run 48369149562](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Desktop-Dart/actions/runs/48369149562), including independent OS image/attribution readers on both platforms. Combined source still needs fresh qualification after integration.

Public backup validation and selected-source download boundaries are described in [LIBRARY_SAFETY.md](LIBRARY_SAFETY.md). Unit/widget tests inject fixtures. Native integration exercises actual generated bridge code. Live workflow tests explicitly opt into public network requests. None of these kinds of evidence substitutes for the others.

## Images and measurement limits

Each current workflow uploads newly produced `docs/ci-screenshots` and `docs/benchmarks/screenshots` images. Screenshot capture waits for decoded media in the visible grid/viewer, and Android collection validates PNG structure and checksums. Historical `docs/screenshots` images are not uploaded as current-run evidence. The successful Android candidate's phone viewer was inspected: the moon image, wrapped attribution/license, and source actions were visible without overflow; its title intentionally ellipsizes.

Android emulator debug timings and RSS are diagnostic samples, not release-performance comparisons. Desktop release runs record actual network timings, process CPU and sampled working set with sampling caveats. Cross-run or cross-host ratios are not controlled comparisons. GPU memory is unavailable when the runner cannot measure it; no value is inferred. Codec caches are controlled by Flutter/Skia, so application decode budgets do not guarantee a hard process-memory ceiling.

Packages remain development intermediates. Final signing, package inventory, notices, lifecycle qualification, matched benchmarks, and distribution belong to the Installer repository. No production release, production Android signing key, publisher update trust key, or deployed Pinterest confidential OAuth service is provisioned. Old artifacts prove only their recorded source checkpoint.

The combined Desktop checkpoint 7dc45756cb57de74dace74910bab6b6848122481 passed all Windows/Linux/secrets gates in [48561105592](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Desktop-Dart/actions/runs/48561105592), including source-preserving viewer actions, native image clipboard, bounded snapshot restore, private local suggestions and collection search. Its fresh viewer capture shows decoded media, attribution and all actual action callbacks. Its legacy thumbnail timing still measures encoded bytes.

The next integration batch adds media context menus, committed favorite outcome feedback, explicit benchmark metric definitions and the tested shared Engine cancellation-lease revision 9b0b30f9457572479a0bfeba0f0d50bbcf5fec0c. It requires its own Actions-generated lock refresh and complete client gates before qualification.

The combined Android checkpoint 2b26ef4e45705ac3899c2e2d3b64598235eeed0b passed the complete [48561124608](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Mobile-Dart/actions/runs/48561124608) workflow: universal/split APKs and AAB with all-ABI verification, real API 35 native/Keystore/export/live assertions, source-preserving viewer, local suggestions/collection search, and persisted-gallery-receipt regressions. It predates the next 9b/menu/favorite-feedback/metric-definition batch.

Desktop 7af75183396c61b0b500b20e1a9af236779a8cfb passed [48632506533](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Desktop-Dart/actions/runs/48632506533); Mobile 1254836f872f22b9f0e22e3fa0d75e923561669a passed [48632522352](https://github.com/Yasomi-Image-Search/Yasomi-Image-Search-Mobile-Dart/actions/runs/48632522352), including all three Android ABIs and runtime gates. These are functional Engine-9b/Serde-229 checkpoints, held separately from final curated distribution inputs.

The current batch pins Engine 90681c3527c982270c5d6ba9aed0256562ef2100 and Serde minimum 1.0.230. Independent hosted resolvers must preserve every other package/header/edge and verify the exact Serde triplet against canonical crate metadata before accepting a lock. Queue admission acknowledgment, preflight-before-history-eviction, full selectable attribution and [benchmark schema 2](BENCHMARK_CONTRACT.md) require fresh complete gates for this batch.
