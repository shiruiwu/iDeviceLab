# `backup_app.sh` review

The reviewed design covers the following operations:

1. Validate the target Bundle ID and a destination under the Manager's fixed
   backup root.
2. Resolve the target app's supported data container.
3. Create a private staging area and capture the selected data scope.
4. Verify copied bytes and manifest structure.
5. Publish the snapshot atomically and remove staging data on failure.

## Scope and status

- App private data container: implemented in
  `scripts/backup-app-container.sh`.
- Global and per-App Manager configuration: implemented separately in
  `scripts/backup-config.sh`.
- App Group data: planned extension; resolve and validate each approved group
  container before including it in a snapshot.
- Keychain data: planned, separately scoped extension; determine the supported
  API and entitlement behavior before implementation.

The App Group and Keychain items are not present in the current app-container
archive. This is a statement of current coverage, not a prohibition. The UI and
manifest must accurately list the scopes included in each backup.

The implementation should retain strict argument/path validation, a private
staging directory, atomic publication, checked command statuses, integrity
verification, and explicit limits on what the snapshot preserves.
