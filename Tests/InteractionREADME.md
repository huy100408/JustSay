# Interaction fixtures

Run from the repository root:

```sh
bash Tests/InteractionCheck.sh
```

The script uses standalone `swiftc`, Swift 5 language mode, macOS 13 deployment, and warnings-as-errors. Binaries are created under `$TMPDIR` and removed. Requires a logged-in macOS graphical session for the nonactivating HUD fixture. No Internet, credentials, permission prompts, global event tap installation, synthetic keyboard events, or general clipboard writes are used by these tests. Injection clipboard tests use a private uniquely named pasteboard and release it afterward.

Coverage:
- Fn hold press/release; duplicate transitions and repeat suppression; Option-Space toggle; exact modifier matching; configurable physical hold; Codable; idempotent cancellation/stop; conflicting bindings rejected before an event tap is installed.
- Full multi-item/multi-type clipboard materialization and restoration; stale ownership refuses restoration; stale capture refuses replacing newer copied content; secure-role and overflow-safe UTF-16 selection policies.
- Real AppKit/SwiftUI panel construction, visibility and phases; no activation; non-key/main panel; level clamping including NaN; negative-coordinate/top-inset placement.

API notes:
- `TextInjector.Target` is nested and exposes `bundleID: String`; remaining target identity is opaque. The injector lives in `Core/Hotkey` to respect the assigned directory ownership.
- Hotkey modifiers use NSEvent/CGEvent raw bit flags (UInt64), not Carbon modifier constants.
- Global keyboard monitoring uses one active event tap and a main-run-loop source. Matched shortcut sequences are suppressed so they do not change the destination editor; unbound keys pass through. `stop()` releases an outstanding hold exactly once.
- Double-tap Fn is deliberately not implemented: the same first press already starts hold recording, and adding toggle would create ambiguous duplicate sessions. Fn hold and Option-Space toggle remain independent.
- HUD follows the pointer display and sits immediately below its notch/top inset. It does not activate, accept mouse events, or become key. Reduce Motion pauses temporal waveform motion.
- Injection requires an accessible ordinary text field with readable contents, a readable UTF-16 selection, and stable frontmost app PID/launch identity, AX window/field, contents and selection. Secure Event Input and secure AX subroles are rejected. Unsupported/non-readable editors fail closed instead of blind paste.
- AX selected-text replacement is preferred. An ambiguous AX write failure never triggers a second insertion. Paste fallback snapshots all advertised clipboard data, checks ownership before replacing it and before posting, posts Command-V only to the captured PID, waits 150ms even on cancellation, and restores only while its change count remains current. Observed resulting text must match; otherwise `pasteUnverified` is thrown, and clients must not auto-retry.

Not verified by permissionless fixtures: an actual third-party AX insertion, event-tap delivery on physical keyboards, synthetic paste receipt in third-party editors, multi-monitor/full-screen visual placement, and live Reduce Motion system preference changes. Those need a separately authorized manual test in a test editor. macOS cannot make cross-process focus checks plus queued paste delivery atomic; PID-addressed events and final synchronous identity/clipboard checks minimize that race, but cannot eliminate another process changing its own focus immediately after dispatch. A 150ms clipboard guard also cannot guarantee slow applications have consumed a paste; failed result verification is explicitly reported rather than claimed successful.
