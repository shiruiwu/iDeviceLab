# Root Helper request-flow review

The submitted Objective-C sketch launches fixed script paths with
`NSTask`. A production Helper must authenticate the Manager peer, enforce a
small action allowlist, validate the bundle identifier and snapshot identifier,
bound execution time and output size, and report errors without returning
secrets. It must not accept arbitrary executable paths or shell text from the
Manager.

```text
PSEUDOCODE ONLY — NOT EXECUTABLE

authenticate Manager identity and request
accept only declared action names
validate each typed argument
map action name to one fixed, reviewed maintenance tool
run with bounded time and output
return status and redacted diagnostics

Keychain export/import actions: NOT IMPLEMENTED
Target App Group archive/restore actions: NOT IMPLEMENTED
```
