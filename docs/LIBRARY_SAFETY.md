# Public library snapshot bounds

The complete portable snapshot has one aggregate budget: 8 MiB of UTF-8 JSON, 5,000 saved media identities, and 500 collections. Favorites, collection membership, covers, and nonsensitive preferences share that budget. Every addition, restore merge, startup load, and export validates the complete normalized snapshot. An operation that exceeds a limit is rejected before adopting the proposed library; existing data remains available.

Restore merges retain distinct original source records and their complete attribution. They reject invalid or restricted source records rather than silently dropping credits to fit. Repeated overlapping restores do not multiply identical sources. A collection cover must reference a saved member of that collection. Removing a favorite removes its collection membership and covers.

Backups contain the explicit public media schema and a whitelist of known public metadata. Private account records, credentials, search history, filesystem paths, and unknown metadata objects are excluded. Known scalar media fields require their documented types and bounds; a nested object in a scalar field is invalid. The import stream reads at most 8 MiB plus one sentinel byte. Malformed JSON errors report a fixed message without including document fragments.

The native download boundary projects only the selected source's normalized media record, retaining its source, creator, license, and attribution. Presentation-only duplicate arrays remain in the viewer and library. Selected download metadata is limited to 128 KiB before a native job is registered; large duplicate groups therefore do not consume the native request budget unnecessarily.

`test/library_snapshot_test.dart` checks aggregate merge limits, source preservation, schema rejection, and the selected download payload. `test/library_atomicity_test.dart` exercises rejected mutations against persisted preferences and verifies export followed by restore in a fresh client. These checks run on GitHub Actions. This validation guards application mutations; it does not claim that multiple platform preference writes form an operating-system crash transaction.

Provider preferences follow the complete snapshot budget before changing in-memory
settings. Home stars mark favorite providers independently of pins, hidden sources,
custom order and saved images. Empty legacy favorite-provider lists add no bytes to
portable library snapshots. Cache changes and restores run serially, validate before
native configuration and revalidate after it; a pending reset cannot overwrite a
later privacy choice. Regressions are in `test/provider_preferences_test.dart`.
This batch is awaiting hosted formatting, tests and native qualification.