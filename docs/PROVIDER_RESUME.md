# Optional provider resume

Home remains the initial screen. “Remember last provider” is off by default and
records only a bounded public provider ID when private search is off. Returning
Home offers an explicit Resume action; opening it never submits a saved query.
Hybrid searches do not replace the last single provider. Hidden or unavailable
providers have no resume action.

The opt-in choice participates in the existing proposed-settings budget,
validation, export, restore and reset. The last provider ID stays local and is
excluded from library/preferences exports. Enabling private search, disabling the
choice or resetting preferences clears it through the serialized storage writer.
Invalid legacy values are ignored. Storage errors use the existing visible save
warning and retry path.
