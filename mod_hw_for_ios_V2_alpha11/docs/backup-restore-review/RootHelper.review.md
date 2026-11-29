# Root Helper request-flow review

The submitted Objective-C sketch launches fixed script paths with
`NSTask`. A production Helper should authenticate the Manager peer, enforce a
small action allowlist, validate the bundle identifier and snapshot identifier,
bound execution time and output size, and report errors without returning
sensitive values. It must not accept arbitrary executable paths or shell text
from the Manager.

## Required request flow

```text
PSEUDOCODE ONLY — NOT EXECUTABLE

authenticate Manager identity and request
accept only declared action names
validate each typed argument
map action name to one fixed, reviewed maintenance tool
run with bounded time and output
return status and redacted diagnostics
```

## Feature status

- App data-container backup/restore: implemented by the dedicated scripts;
  Helper integration must be verified in the packaged build.
- Global and per-App configuration backup/restore: implemented by the
  configuration scripts; Helper integration must be verified.
- App Group backup/restore: planned scope; implementation and ownership checks
  remain to be completed.
- Keychain backup/restore: planned, separately scoped work; API, entitlement,
  and user-confirmation requirements remain to be reviewed.

These are implementation-status notes, not prohibitions on the feature.
