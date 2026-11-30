# CodexMonitor 0.7.19

Restores Antigravity quota visibility while keeping the protection against accumulating app processes.

## Antigravity quota

- Accepts the quota snapshots already supplied by normal agy status-line updates and displays the reported model pools, remaining quota, reset times, and capture time.
- Handles `--capture-agy-quota` as a short-lived command that saves quota and exits before starting the menu-bar app.
- Uses passive snapshots only: no Google quota API, OAuth credential access, local-server polling, automated `/usage` calls, or background agy sessions.
- Keeps only quota and minimal plan/model metadata in a private atomic cache. Unrelated session fields are not forwarded or saved.
- Shows waiting or cached state when current data is unavailable, without inventing quota values.
- Checks the installed app's capture capability before the status-line bridge launches it, so older apps are not accidentally started as GUI instances.

## Validation

- Covers parsing, private storage, metadata filtering, invalid input, concurrent captures, and single-instance behavior.
- Verifies 20 captures using the actual executable with all networking and real credential directories denied.
