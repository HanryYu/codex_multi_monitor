# CodexMonitor 0.7.22

Adds Antigravity to Account Management > Add Account, with a local quota preview and no credential fields.

## Fixes

- Choose Antigravity in the agent-type picker and add it without entering a name, email, token, or cookie. The action enables local quota display without creating a credential-based account or triggering a refresh request.
- Shows Antigravity and its sync state in Account Management, with a hide/show control. Hiding preserves cached quota and menu-bar choices; adding it again restores visibility.
- Keeps the Gemini and Claude / GPT menu-bar quota sources with independent 5-hour or weekly periods.
- Retains passive agy status-line capture, process protections, existing account data, and iCloud signing capability.

## Validation

- Covers adding without a snapshot, visibility persistence, new captures while hidden, restoring previous ring choices, and ordinary-account selection compatibility.
- Retains quota parsing, monitor lifecycle, navigation, single-instance, and network-denied capture checks.
