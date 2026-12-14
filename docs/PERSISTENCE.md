# Acknowledged local preference writes

The legacy SharedPreferences 2.5.6 API updates its Dart cache before asynchronous
platform I/O and can return false. Yasomi checks that result. `save()` returns a
boolean acknowledgement; a global, retryable warning distinguishes active session
changes from changes acknowledged by storage. Import reports an active-but-unsaved
result if persistence fails. A queue admission is still distinct from durability.

One storage writer owns one active immutable snapshot and one coalesced latest
snapshot. It is separate from the native-preference effect queue, so cache/reset
and import can await saves without waiting on themselves. The latest privacy
choice wins overlapping writes; older completions cannot clear its error state.

Failed writes attempt to restore touched application keys and reload the actual
cache. A failed reload blocks further writes until a reload succeeds. RAM remains
exportable and reflects the current user choice. This API has no multi-key
transaction or power-loss durability guarantee: rollback is best effort if storage
remains unwritable. The warning never promises that every disk operation rolled
back, and private account keys are outside these application snapshots.

Baseline failures were reproduced in Desktop run49155375930 and Mobile
run49155379331: false writes still changed favorites, thrown writes left a cover
without its collection, and a delayed old privacy write overwrote the latest one.
The injected two-map test store models the pinned plugin contract; this is not a
claim of destructive OS fault injection. Fixed-source hosted checks are pending.

Contract: https://github.com/flutter/packages/blob/shared_preferences-v2.5.6/packages/shared_preferences/shared_preferences/lib/src/shared_preferences_legacy.dart
