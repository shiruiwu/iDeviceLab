# `restore_app.sh` review

The submitted script attempted to stop the target process, copy snapshot files
back to their absolute paths, and import Keychain JSON. It is not safe to run:
it does not authenticate or validate the manifest/hash before writing, does not
recreate directory trees or remove files absent from the snapshot, does not
stage or roll back the restore, and does not reliably confirm the app stopped.
The Keychain import and target App Group restore steps are intentionally not
reproduced here.

```text
PSEUDOCODE ONLY — NOT EXECUTABLE

validate snapshot ID under the fixed snapshot root
verify manifest schema, bundle ID, file list, and hashes
confirm target app identity and stopped state
prepare a rollback snapshot and a staging tree
restore only the approved non-authentication data scope
verify the restored tree against the manifest
commit atomically; otherwise restore the rollback snapshot

Keychain import: NOT IMPLEMENTED
Target App Group restore: NOT IMPLEMENTED
```
