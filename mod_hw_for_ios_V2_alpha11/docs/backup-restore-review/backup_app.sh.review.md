# `backup_app.sh` review

The submitted script attempted to:

1. Remove and recreate a caller-supplied output directory.
2. Discover a target app container, its App Group paths, and Keychain access
   groups.
3. Copy all discovered paths into a snapshot.
4. Export Keychain records to JSON and filter selected accessibility values.
5. Hash the resulting files.

The Keychain export and App Group copying steps are intentionally not reproduced
here. The original script also needs strict argument/path validation, validated
JSON inputs, a private staging directory, atomic publication, checked pipeline
statuses, and explicit limits on what the snapshot claims to preserve.

```text
PSEUDOCODE ONLY — NOT EXECUTABLE

validate target bundle identifier
validate a new snapshot destination under the manager's fixed backup root
resolve only the target app's supported data scope
create private staging area
capture approved, non-authentication test data plus environment metadata
verify copied bytes and manifest structure
atomically publish snapshot
remove the staging area on every failure

Keychain export: NOT IMPLEMENTED
Target App Group export: NOT IMPLEMENTED
```
