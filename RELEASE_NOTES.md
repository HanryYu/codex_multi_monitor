# CodexMonitor 0.7.18

Fixes repeated CodexMonitor processes caused by external tools invoking unsupported command-line options.

## Fixes

- Rejects unsupported CLI options, including `--capture-agy-quota`, before starting the interface, account refreshes, or quota schedulers.
- Allows only one running app instance per macOS user, including when several copies are launched concurrently.
- Releases the instance lock when the app exits or crashes, and prevents quota-check subprocesses from inheriting it.
- Preserves normal macOS launch arguments and the existing v0.7.17 interface and features.

## Validation

- Adds startup regression tests covering 20 concurrent launches, normal exit, forced termination, subprocess execution, invalid lock paths, and unsupported CLI options.
- Runs the startup tests as part of the release checks.
