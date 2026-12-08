# CodexMonitor 0.7.23

Unifies Antigravity account ordering, improves menu bar popover navigation and footer polish, detects Grok subscription tiers, and refines Codex Reset Radar accuracy with multi-source telemetry.

## Improvements

- **Unified Antigravity Ordering**: Brings Antigravity into the same draggable account list in Account Management and mirrors the exact order in the menu bar popover and quota-ring picker while preserving iCloud account sync.
- **Antigravity Bucket Ordering**: Always renders Gemini quota pools above Claude / GPT (5-hour on the left, weekly on the right), regardless of cached key order.
- **Menu Bar Popover & Footer Polish**: Moves Codex Reset Radar into the top of the scroll view so scrolling and ring-click navigation keep full viewport focus with clean top breathing room; refreshes the footer into a single compact toolbar with hover states, refresh timestamp, and a clear quit control.
- **Grok Subscription Tier Detection**: Recognizes and normalizes Grok tiers (`Ultra`, `Super`, `Heavy`, `SuperGrok`, `Premium`, `Plus`, `Free`) across CLI billing and `grok.com/rest/subscriptions` fallback.
- **Codex Reset Radar Accuracy & Multi-Source Telemetry**: Stops reporting 100% after a reset has already completed (showing `Reset Completed` / `Done` instead), exposes 12h/72h probabilities, reasoning summary, and regular cycle forecasts from Observatory, and adds non-blocking LunarWerx community reference metrics.

## Validation

- Added display-order and Antigravity bucket-sort unit tests, expanded focus-inset UI assertions, and extended Grok tier and Codex Reset Radar decoding tests.
- Verified full Swift build and release checks prior to packaging.
