# CodexMonitor 0.7.21

Adds Antigravity to the menu bar quota source picker, so its passive quota snapshots can appear as rings and percentages.

## Fixes

- Select Antigravity Gemini or Claude / GPT in Settings > Preferences > Menu Bar > Add quota display, with independent 5-hour or weekly periods.
- Updates selected Antigravity rings from the local cache while the popover is closed. Missing, disabled, amount-only, unreadable, or stale quota shows unknown instead of a misleading percentage.
- Opens the Antigravity quota panel from its ring, including a waiting state before the first snapshot. An existing local snapshot remains accessible when no account ring is selected.
- Preserves existing account selections, order, period preferences, and explicitly empty selections.
- Retains passive capture and process protections. This change adds no quota requests, credential reads, or background agy sessions.
- Restores the existing iCloud account-sync signing entitlement omitted from the 0.7.20 package, and verifies it during release validation.

## Validation

- Covers legacy preference compatibility, mixed quota sources, independent periods, stale and invalid snapshots, monitor lifecycle, and navigation between accounts and Antigravity.
- Retains parsing, private storage, concurrency, single-instance, and network-denied capture checks.
