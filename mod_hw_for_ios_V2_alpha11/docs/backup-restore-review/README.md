# Backup and Restore Review

This folder records a **non-executable review** of the three proposed scripts.
The submitted versions are not stored verbatim because they export and import
Keychain items and app-group data for a target application.

## Safe review boundary

- Do not export/import target-app Keychain records or session credentials.
- Do not archive another app's App Group containers through this manager.
- Keep Helper actions allowlisted and map each action to a fixed tool path.
- Validate the snapshot directory and manifest before any filesystem operation.
- Use staging, integrity verification, atomic commit, and rollback for restore.
- Treat a restored app container as data restoration only; it does not guarantee
  that the account remains signed in.

The three review notes below summarize the requested code and the unsafe or
missing behaviors without preserving runnable credential-transfer commands.
