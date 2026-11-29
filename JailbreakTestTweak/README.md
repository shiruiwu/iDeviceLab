# JailbreakTestTweak

Standalone Rootless Theos package, scoped to `com.kuaishou.nebula`.

## Modes
- Observe-only by default: records matching checks and passes through original results.
- Controlled test mode: set `enabled = true` in `/var/mobile/Library/Preferences/com.idevelab.jailbreaktesttweak.plist`; matching file, URL-scheme and environment checks are simulated as unavailable/unset.

## Report
Events are written to `/var/mobile/Library/Logs/JailbreakTestTweak/report.json`.

This first increment implements Objective-C file and URL checks plus getenv instrumentation. dyld and sysctl are deliberately left as observed-only follow-up work; no kernel-level checks are altered.
