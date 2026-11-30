# Passive Antigravity quota display

CodexMonitor accepts quota snapshots that a normally running `agy` session already sends to its custom status-line script. It does not start `agy`, run `/usage`, query a local language server, read OAuth credentials, or request Google quota endpoints for this feature.

Google documents the status-line JSON transport and its `quota` fields in the [official status-line guide](https://antigravity.google/docs/cli/statusline/). The source is the CLI's supplied snapshot. A displayed update time is the time CodexMonitor received that snapshot, not proof of an additional server refresh.

## Data flow

1. The existing status-line renderer receives JSON on stdin and continues producing its normal terminal output.
2. `scripts/agy_quota_bridge.py` keeps only quota fields and minimal plan/model metadata. It checks the installed app's `CodexMonitorSupportsAgyQuotaCapture` flag before invoking the capture command.
3. `CodexMonitor --capture-agy-quota` accepts at most 1 MiB of stdin, with a two-second input deadline. It writes a private, atomic cache and exits before GUI initialization or the GUI instance lock.
4. The popover and selected menu-bar rings read `~/Library/Application Support/CodexMonitor/antigravity-quota.json` locally. Selected rings observe this file even while the popover is closed; the popover observes it only while visible. No snapshot means waiting for agy; an old or unreadable snapshot is not treated as live quota.

In Account Management > Add Account, choose **Antigravity** and click **Add**. It requires no account credentials. Account Management shows its sync state and lets you hide or show it. Adding does not start agy or request quota; it displays the snapshots already supplied by the configured status-line bridge.

In Settings > Preferences > Menu Bar > Add quota display, select **Antigravity · Gemini** or **Antigravity · Claude / GPT**, then choose the 5-hour or weekly period. These are local quota sources and do not require an account token. Rings show unknown when the snapshot is five minutes old or unavailable. The popover keeps the last readable snapshot with its capture time.

Only the most recently reported agy snapshot is shown. It is not an inventory of every signed-in Google account. Disabled pools are excluded, missing percentages stay unknown, and amount-only quotas remain amounts. Existing saved accounts and their credentials are not modified.

For an existing Python status-line renderer, place a copy of `scripts/agy_quota_bridge.py` beside it as `codex_monitor_quota.py`, then call `capture_quota(raw_stdin_bytes)` after rendering. Do not replace an existing custom renderer without preserving its output. The helper returns false on an unavailable app, invalid input, or timeout; it must not turn status-line rendering into a failure.

## Comparison reviewed on 2026-11-30

GitHub stars indicate attention, not active user counts or account safety. This is a comparison of selected projects, not a complete popularity ranking.

| Project | Stars at review | Antigravity collection paths |
| --- | ---: | --- |
| [CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/antigravity.md) | 23,479 | Local app/CLI/IDE services, managed CLI usage queries, and conditional OAuth fallback. |
| [AntigravityQuotaWatcher](https://github.com/wusimpl/AntigravityQuotaWatcher) | 2,271 | Local service polling and Google API modes; its weekly-limit detection may send test requests. |
| [Antigravity Usage Monitor](https://github.com/yuhuan-dev/antigravity-usage-monitor) | 801 | Has stdin parsing, but its full backend also includes local RPC and OAuth collection. |
| [Mimir](https://github.com/erayendes/mimir/blob/main/Sources/Mimir/AntigravityStatusLineHook.swift) | 29 | Its status-line hook is a useful passive-cache reference. Its full provider also has active collection paths. |

The passive status-line approach avoids the additional authenticated requests made by those active paths. This is a narrower engineering boundary, not a guarantee about future account enforcement. We do not use their RPC/OAuth fallbacks when cached quota is unavailable.

## Validation

Release checks cover parsing, private atomic storage, metadata filtering, cache preservation on malformed input, concurrent writes, GUI singleton behavior, and capture timeouts. `scripts/test_antigravity_capture.py` runs the actual executable 20 times with all networking and real credential directories denied, using an isolated temporary home. The capture must still succeed without creating a GUI instance lock.
