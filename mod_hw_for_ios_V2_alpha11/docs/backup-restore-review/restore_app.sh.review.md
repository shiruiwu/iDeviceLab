# `restore_app.sh` review

The restore flow is intended to restore a previously verified snapshot to the
same selected app data scope. The current implementation validates the archive,
checks the target container identity and stopped state, creates a rollback
snapshot, stages extraction, verifies the restored tree, and rolls back if the
operation fails.

## Restore flow

```text
PSEUDOCODE ONLY — NOT EXECUTABLE

validate snapshot ID under the fixed snapshot root
verify manifest schema, Bundle ID, file list, and hashes
confirm target app identity and stopped state
prepare a rollback snapshot and a staging tree
restore the selected supported data scope
verify the restored tree against the manifest
commit; otherwise restore the rollback snapshot
```

## Scope and status

- App private data container: implemented in
  `scripts/restore-app-container.sh`.
- Global and per-App Manager configuration: implemented separately in
  `scripts/restore-config.sh`.
- App Group data: planned extension, paired with the corresponding backup
  scope and explicit container validation.
- Keychain data: planned, separately scoped extension; platform API and
  entitlement behavior must be reviewed before implementation.

The current app-container restore does not restore App Groups or Keychain
records. This describes current coverage only; it does not prohibit adding
those capabilities. Keep restore confirmation, integrity checks, staging,
rollback, and clear scope reporting.
