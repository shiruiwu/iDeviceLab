# Backup and Restore Review

This folder records the implementation review and current status of the backup
and restore feature. The review is not a product-level prohibition: backup and
restore remain valid project capabilities and may be implemented in stages.

## Supported project direction

- Back up and restore the selected app's supported private data container.
- Back up and restore the Manager's global and per-App configuration.
- App Group data may be added as an explicit, owner-authorized scope after its
  container ownership and sharing relationships are verified.
- Keychain handling may be added as a separately scoped, explicitly confirmed
  capability where the platform APIs and the app's entitlements permit it.
- Show the exact included and excluded data scopes in the UI and in every
  backup manifest. Do not claim that a snapshot includes data it did not capture.

## Implementation requirements

- Keep Helper actions allowlisted and map each action to a fixed tool path.
- Authenticate the Manager peer and validate bundle and snapshot identifiers.
- Validate the snapshot directory, manifest, file types, and hashes before any
  filesystem operation.
- Use private staging, integrity verification, atomic publication, and rollback.
- Bound execution time and output size; redact sensitive values from diagnostics.
- Require a clear confirmation before replacing existing app data.
- Report unsupported or unavailable data scopes as such rather than treating
  them as forbidden project features.

The review notes below describe the current implementation gaps and the work
needed to complete each scope. They do not disable the backup and restore module.
