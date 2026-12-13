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
Search settings provide 1–4 provider workers and a 5–120 second application
search deadline. A deadline explicitly cancels the registered native request and
retains that provider's failed page for retry; Rust's independent transport and
rate policies remain in force. Each submitted search captures its safety/tag
settings so queued providers use the same context. Surface tint is applied to
panels and suppressed by Performance Mode. Diagnostics are opt-in local counters
and resource limits, with an explicit copy action; queries, URLs, paths, account
details and credentials are excluded. Settings exposes the actual viewer shortcut
reference and bundled Flutter license registry. Hosted checks for this batch are
pending; these controls do not imply production OAuth approval or renderer/GPU
endurance proof.
Private-account presentation is a separate, unqualified feature batch. Pinterest
profile avatars, board covers and Pin preview URLs are accepted only from declared
pinimg HTTPS URLs; Rust applies public-address DNS pinning and redirect validation
without cookies or OAuth headers. These bytes use no public cache or disk. The
shared four-fetch gate and bounded decoder remain active. Account epoch changes
suppress late images, image disposal cancels registered jobs, and a vault-read
preflight abort discards its unstarted registration. Private paging keeps at most
300 rows / 2 MiB in a moving memory window, with an explicit release notice and
unchanged failed-page retry cursor. Full account descriptions remain selectable in
a bounded details view. The Home badge counts locally saved sessions, not verified
live authorizations. Fixtures do not constitute approved live OAuth proof.
Official API schema references: https://developer.pinterest.com/docs/api/v5/boards-list/
and https://developers.pinterest.com/docs/api/v5/pins-list/ . Hosted bridge refresh,
formatting, native tests and runtime qualification are still required.
Production external links use a bounded synchronous Rust URL/IDNA normalizer
without DNS or network access. Legitimate Unicode and punycode domains remain
valid, including stored source/creator URLs; browser numeric IPv4 aliases and
literal IP hosts are rejected after standard normalization. Raw metadata remains
unchanged when serialized. Before native initialization, fixture-only callers use
a strict ASCII DNS fallback (including explicit punycode); Unicode paths remain
supported. The fallback is not the production IDNA implementation. See WHATWG URL
§3.5: https://url.spec.whatwg.org/#host-parsing . This is navigation syntax policy,
not a DNS/public-address guarantee; native media networking separately validates
resolved addresses. Hosted native integration checks legacy-IDN snapshot retention
and numeric/fullwidth/enclosed digit aliases before broad URL-safety claims.