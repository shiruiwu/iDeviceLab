# Alpha11 delivery audit (2026-11-26)

## Baseline
- Repository: `shiruiwu/iDeviceLab`
- Development branch: `mod-hw-alpha11`
- Audit baseline: `11b211816beaef5f4f4136c990604b0bde7c3488`; follow-up changes are recorded in branch history.
- The `main` branch is outside this change scope.

## Verified source inventory

| Area | Current repository evidence | Delivery status |
|---|---|---|
| Original tweak hooks | `src/mobile_gestalt/mobile_gestalt.m`, `src/cydia_substrate_hook/HookUtil.m`, `src/captain_hook/hook.mm` are included in the Theos target | Source present; runtime behavior not verified on device |
| Rootless packaging | Theos Makefile sets `THEOS_PACKAGE_SCHEME = rootless`; package workflow builds and inspects a DEB | Cloud build previously passed; install/load not verified |
| Configuration file | Example plist and read-only `diagnose-config.sh` exist; hook reads the primary preference path with a legacy fallback | Basic config path exists; end-to-end apply not verified |
| TrollStore manager | SwiftUI app imports plist, validates plist syntax, lists top-level keys/types, and exports the original bytes | Read-only utility, not a full manager |
| Backup / restore | Timestamped config backup/restore plus explicit-bundle-ID app-container backup with SHA-256 manifest | Config backup/restore and app-container backup implemented; app-container restore not implemented |
| Deep app cleanup | No Alpha11 app-data/keychain cleanup implementation found in the audited tree | Not implemented |
| Profile manager | Older `iDeviceLab-2.0-source-v2` has local profile storage/API | Separate legacy code; not wired to Alpha11 tweak configuration |
| Manager ↔ Core bridge | No integrated authenticated bridge between the Alpha11 manager, a privileged helper, and the tweak config path found | Not implemented |
| Diagnostics | Read-only config path/plist checks, static project validator, and backup metadata/checksum | Basic diagnostics plus backup integrity metadata |
| Device verification | No device test results are part of this source audit | Requires iPhone 12 / iOS 16.2 test session |

## Important technical distinction
A profile stored by the legacy Core is not automatically consumed by the Alpha11 tweak. The Alpha11 manager's file importer/exporter does not grant access to jailbreak system paths. A successful IPA/DEB build proves packaging and compilation only; it does not prove injection, hook coverage, config parsing on-device, or effects in target processes.


## Additional source-level findings (not runtime-verified)

The original hook implementation was reviewed for call-site coverage and hard-coded behavior. The following are concrete source findings that should be resolved or explicitly accepted before a production release:

- `HookerForMGCopyMultipleAnswers()` exists, but the constructor currently calls only `HookerForMGCopyAnswer()`; the multi-answer path is not activated by the current initializer.
- `hook_sysctl()` is defined, but the constructor calls only `hook_sysctlbyname()`. The current `replace_sysctl` body delegates to the original function and logs selected queries; it does not replace those values.
- Three CoreTelephony hooks return fixed SIM/phone-state values in source (`_CTSettingCopyMyPhoneNumber`, `_CTSIMSupportGetSIMStatus`, and `_CTSIMSupportGetSIMTrayStatus`) instead of reading a validated configuration. These hard-coded responses can produce inconsistent device state and must not be treated as configurable or verified behavior.
- Hex decoding helpers contain comments acknowledging missing input validation. Malformed configuration strings may cause invalid reads or inconsistent data; validate configuration before the tweak consumes it.
- The CI Theos build completes with compiler warnings, including deprecated property-list APIs and unused hook/helper functions. Warnings are recorded; they are not proof of runtime correctness.

These findings are intentionally documented rather than silently changing the upstream hook semantics during this maintenance pass. The current work adds management and backup tooling, not new identifier-rewriting behavior.

## Consolidated work still required
1. Define one versioned configuration schema and validate key names/types without exposing stored values in diagnostics.
2. Add safe configuration backup/restore with atomic writes, pre-restore backup, validation, rollback, and an audit log.
3. Implement a supported manager-to-device transport and privileged helper with explicit authorization, request validation, and bounded operations.
4. Separate per-app configuration selection from global configuration and prove process filtering with on-device tests.
5. Add safe app-container restore for explicitly selected containers, with hostile-archive validation, pre-restore snapshot, rollback, and restore verification.
6. Treat cleanup as a reversible, scoped operation. Report protected/unavailable data rather than claiming a factory-reset-equivalent wipe; keychain and system-managed data require separate platform-level handling.
7. Add integration tests for config parsing, process filtering, package layout, upgrade/uninstall behavior, and rollback.
8. Run the Rootless DEB and TrollStore IPA workflows, install on the target device, inspect logs, and record observed results.

## Work completed after the initial audit
- Added `scripts/backup-config.sh` for timestamped, byte-preserving backups of the tweak plist.
- Added `scripts/restore-config.sh` for plist validation, atomic restore, and a separate pre-restore rollback snapshot.
- Included both config commands in the Rootless config-tools DEB and added CI syntax/static checks.
- Added `scripts/backup-app-container.sh`: backs up one explicitly named app data container, writes a SHA-256 manifest, and documents that Keychain, App Groups, and system-managed data are excluded.
- Added `scripts/verify-app-container-backup.sh`: verifies the manifest filename, SHA-256 digest, and archive readability without extracting or changing app data.
- Included the app-container backup and verification commands in the Rootless tools DEB; no app data is deleted or modified by these commands.
- Corrected the tweak source control metadata architecture to `iphoneos-arm64`, matching the Theos-produced package.

## Not claimed
This audit does not claim that deep cleanup, keychain erasure, app-container restoration, full manager/Core integration, or real-device runtime validation is complete. No new device-side operation was performed by this audit.


## Follow-up hardening (2026-11-26)
- Tightened the app-container backup verifier: the manifest must contain exactly one valid lowercase 64-character SHA-256 field and exactly one matching archive filename field.
- The verifier rejects archive/manifest symlink inputs and refuses to proceed if the backup root itself is a symlink.
- Verification remains non-destructive: it checks the checksum and tar readability only. It does not extract archives or establish restore safety.
- Manager/Core integration remains unimplemented in this change. The legacy Core is a separate component and its profile store is not consumed by the Alpha11 tweak; connecting the manager to it without a supported, packaged, authenticated helper would create a misleading "connected" state.


## Six outstanding workstreams — progress checkpoint (2026-11-26)

1. **App-container restore:** a guarded restore command is now implemented. It requires explicit `--confirm`, checks the bundle/container identity, requires the app process to be stopped, validates tar paths and rejects links/special files, extracts to staging, snapshots the live container, and attempts rollback on copy/metadata failure. Device-side execution and rollback fault-injection tests remain pending.
2. **Deep cleanup:** a backup-first `mod-hw-app-clean` command now clears the selected app's local data container after verifying an automatic backup and preserving a rollback snapshot. This is a scoped local-data reset only, not factory-reset equivalence; Keychain, App Groups, shared/system stores, and server-side state remain untouched.
3. **Keychain handling:** no Keychain export, wipe, or restore is implemented. The app-container archive explicitly excludes Keychain. No credentials or tokens are read or printed.
4. **Manager/Core integration:** first implementation step added to the Alpha11 manager: a user-triggered, read-only GET to `127.0.0.1:18080/status`, with a three-second timeout and response-shape validation. The IPA build script adds the narrow `NSAllowsLocalNetworking` ATS setting. This only detects the legacy Core; it does not yet package/start it or prove end-to-end installation on-device.
5. **Per-app configuration:** the manager now reads an installed-App inventory (name, Bundle ID, version) from the read-only Core, providing reliable per-app targets for backup/restore/cleanup. Independent per-app Hook configuration and proof that the tweak consumes it are still not implemented; the inventory is not an active profile.
6. **Real-device validation:** a non-destructive `mod-hw-selftest` command is now included in the diagnostics package plan. It checks Rootless paths, Core launchd state, helper commands, and loopback status when curl is available. It has not yet been run on the iPhone 12 / iOS 16.2; hook injection and restore behavior still require device logs and tests.

The manager/Core status probe is a concrete integration milestone, not a claim that the six workstreams are complete. Continue with separately testable changes and keep device-only checks marked pending until device evidence is available.


## Core packaging milestone (2026-11-26)

- Added an Alpha11-specific Rootless companion Core under `core/`, built from the existing local-diagnostics approach but isolated from the legacy profile-writing API.
- The new service exposes only GET endpoints (`/status`, `/system`, `/apps`), binds to loopback only, and uses port 18081 to avoid colliding with the legacy service on 18080.
- Added a Rootless Theos package, LaunchDaemon plist, install/uninstall scripts, and CI packaging checks. The workflow makes maintainer scripts executable before packaging and checks they remain executable in the DEB.
- The manager now validates the Alpha11 status response, including the explicit `read-only` mode marker. It does not create/select profiles or write hook configuration.
- This is still a build/integration milestone. It is not proof that launchd starts the service or that the TrollStore app can reach it on iOS 16.2; those checks remain pending on the physical device.


## App restore and device smoke-test milestone (2026-11-26)

- Added `scripts/restore-app-container.sh` and packaged it as `mod-hw-app-restore`.
- Restore is opt-in with `--confirm`; it refuses a mismatched bundle/container ID, refuses a running app, rejects absolute/traversal paths and archive entries other than regular files/directories, stages extraction, and snapshots the current container before replacement.
- The restore command excludes Keychain, App Groups, shared containers, system databases, and server-side state. It is not a "factory reset" and does not claim to remove every app trace.
- Added `scripts/selftest-device.sh`, packaged as `mod-hw-selftest`, for non-destructive on-device checks.
- Diagnostics package version advanced to `2.0.0~final6`; package now declares `coreutils, procps`.
- Static validation and CI packaging are pending for the current HEAD. No physical-device result is claimed.


## Scoped local cleanup milestone (2026-11-26)

- Added `scripts/cleanup-app-container.sh`, packaged as `mod-hw-app-clean`.
- It requires explicit `--confirm`, verifies the target app is not running, creates and verifies an app-container backup, snapshots the current container, and clears only the container's contents while retaining the MCM metadata marker.
- It rolls back from the snapshot if the operation or metadata validation fails.
- Keychain, App Groups, shared containers, system databases, notification services, and server-side state are outside its scope. This is not a full deep-clean / fresh-flash equivalent.
- Device-side destructive-operation tests and rollback fault-injection remain pending.


## Per-app target inventory milestone (2026-11-26)

- Added a manager view that retrieves installed App names, Bundle IDs, and versions through Core `GET /apps`.
- This gives the maintenance tools a concrete Bundle ID selection source. It is read-only and does not claim per-app device profile or Hook isolation is complete.


## Configuration parser hardening (2026-11-26)

- Hardened the original MobileGestalt configuration parsing helpers without changing their Hook targets or adding new identifier rewriting behavior.
- MAC-address hex input now requires exactly 12 hexadecimal characters; malformed input returns no data instead of being partially decoded.
- UDID hex input now requires exactly 40 hexadecimal characters and is checked before CFData access; invalid values cause the loaded configuration to be discarded.
- Plist flags controlling binary-data interpretation are accepted only when the stored value is an actual Boolean, not an arbitrary string or number.
- The generic hex decoder now rejects null, empty, odd-length, non-hex, and over-capacity input before reading bytes.
- Corrected a string-count helper to inspect each character rather than repeatedly inspecting the first character.
- Added static regression assertions for these guards. Compilation and on-device config-load behavior still require the latest CI build and iPhone 12 / iOS 16.2 verification.


## Consolidated status correction (2026-11-26, latest Alpha11 branch review)

This section supersedes any earlier checkpoint above where the same feature is described as not yet implemented. Earlier checkpoint text is retained as historical progress.

| Workstream | Current source state | Still required before delivery |
|---|---|---|
| App-container backup | Implemented: one Bundle ID, unique MCM container match, private archive, SHA-256 manifest | Device backup/restore round-trip |
| App-container restore | Implemented: manifest verification, Bundle ID + container ID match, stopped-process check, path/type checks, staging, pre-restore snapshot, rollback attempts | Fault-injection and iOS 16.2 runtime validation |
| App local-data cleanup | Implemented: backup + verifier + same-container snapshot before clearing contents; retains MCM metadata and attempts rollback | Device validation; verify process matching and ownership/metadata behavior |
| Keychain | Not implemented | Determine supported app-scoped behavior and platform constraints; no blanket keychain wipe is claimed |
| Manager ↔ Alpha11 Core | Source integration implemented: manager calls GET /status and GET /apps on 127.0.0.1:18081; Core is packaged as a Rootless LaunchDaemon | IPA/DEB install and localhost reachability test on target device |
| Per-app Hook profiles | Not implemented. Manager currently displays installed-app inventory only; the original tweak still loads one global preference plist | Define and implement a per-app configuration schema and demonstrate actual process-scoped consumption |
| Device validation | Self-test command exists and is packaged by the diagnostics builder | Run on iPhone 12 / iOS 16.2; capture launchd, injection, config-load and backup/restore evidence |

### Latest source review notes

- Alpha11 Core exposes read-only GET /status, /system, and /apps endpoints and binds to loopback port 18081.
- The manager validates the Core status response and renders the installed-app inventory. It does not yet edit or apply profiles.
- The original tweak's preference loader still reads the global com.modhw.ios.devices.plist path (with a legacy fallback); no per-bundle profile lookup is present in the reviewed source.
- The cleanup and restore scripts are source-implemented but have not been executed on the target device. Their rollback paths are not a substitute for fault-injection testing.
- The latest observed Theos and IPA Actions runs were pending/queued or in progress during this source review; check the branch's Actions page for their final conclusion before treating the latest source revision as built.

## Per-app Hook profile resolution — source implementation

- The original MobileGestalt configuration loader now resolves the current process Bundle ID and checks `/var/mobile/Library/Preferences/com.modhw.ios.profiles/<Bundle-ID>.plist` first.
- If no valid per-app path is present, it preserves compatibility by falling back to the global `com.modhw.ios.devices.plist`, then the legacy `/tmp/devices.plist`.
- Bundle IDs are restricted to alphanumeric characters, dot, underscore, and hyphen; leading dots, trailing dots, and consecutive dots are rejected before constructing the profile path.
- The tweak logs only which source class was selected (per-app/global/legacy), not profile contents.
- The selected plist is read during tweak initialization. This is not hot reload; restart the target process after changing its profile.
- Static regression checks now assert that per-app lookup precedes global/legacy fallback. Build and target-device process-isolation tests are pending.
- The manager still does not have a privileged profile-write API. Profile files must currently be placed in the Rootless preference directory through an authorized device file-management workflow.

## Manager per-app export flow — source implementation

- The manager now offers a Bundle ID picker populated from the Core `GET /apps` inventory.
- After importing a plist, the user can export a copy using the selected Bundle ID as the filename. The output is intended for the matching file under `com.modhw.ios.profiles`.
- The manager does not write directly into the jailbreak preference directory. Moving the exported file into place remains an explicit device file-management step.
- The static validator checks that the selection/export controls and profile directory reference remain present.
- The per-app loader and manager export are source-level milestones; the IPA/DEB build and iPhone 12 / iOS 16.2 process-isolation test are still required.

## Substrate injection coverage correction

- Auditing the original dynamic-library filter showed it declared both `Executables` and `Bundles` without `Mode = Any`. Substrate's documented default combines multiple filter types as AND conditions, which can prevent expected processes from matching.
- The filter now sets `Mode = Any`, adds `com.apple.UIKit` to the bundle filters so UIKit applications can load the tweak, and retains the explicit system daemon executable and Preferences/AuthKit bundle targets.
- The project validator parses the filter plist and checks both `Mode = Any` and the UIKit bundle entry.
- This corrects injection eligibility at source/package level; actual injection still requires device-side confirmation on iOS 16.2. Apps that do not link UIKit and are not explicit targets remain outside the filter.

## Per-app profile schema guard

- Manager per-app export now requires a dictionary plist containing a 40-character hexadecimal `UniqueDeviceID`, matching the original Hook loader's requirement.
- If `WifiAddressData` or `BluetoothAddressData` is enabled, the corresponding address must contain exactly 12 hexadecimal characters after optional colon removal.
- The export control is disabled when these requirements are not met, and the UI explains the missing schema requirement without displaying identifier values.
- Static validation checks that these guards remain in the Manager source.

## Profile-gated Hook initialization

- Because the Substrate filter now admits UIKit processes, the constructor first resolves the current process profile and skips all Hook installation if no valid configuration dictionary was loaded.
- This avoids installing identifier hooks in UIKit processes that have neither a per-app profile nor a global/legacy fallback.
- The static validator asserts this guard. Runtime injection and no-profile behavior still require device-side verification.

## Hook malformed-value safety correction

- Audited the original IOKit property hooks and found six call sites that dereferenced the result of the 12-hex-character decoder without checking for `nil`.
- All six now return a replacement CFData only when decoding succeeds; malformed values leave the system's original IOKit result unchanged.
- The project validator asserts all six guarded conversions are present. Device-level behavior still requires runtime testing.


## Read-only profile inventory and release build verification (2026-11-26)

- Alpha11 Core now exposes `GET /profiles` in addition to `/status`, `/system`, `/apps`, and `/tools`. The endpoint scans only the fixed original Hook profile directory `/var/mobile/Library/Preferences/com.modhw.ios.profiles`, accepts regular `.plist` files, and reports Bundle ID, path, and whether the plist root is a dictionary.
- The manager's per-App configuration page now displays this installed profile inventory and structural validity. It deliberately does not display profile values or claim that a target process has loaded the file.
- The profile inventory is read-only. Exported profiles still need to be transferred into the Hook profile directory through an authorized device file-management workflow. The Hook resolves the selected Bundle ID profile during process initialization; restart the target App after replacing a profile.
- The Alpha11 release build for source revision `fef14bd8` completed successfully: TrollStore IPA and diagnostics DEB package verification passed; Theos Rootless tweak and Alpha11 Core DEBs were built and uploaded. The artifacts were downloaded and inspected: IPA ZIP integrity passed; all three DEBs had valid ar/control/data members, expected package identifiers/architecture, and executable payloads. The Core DEB includes its LaunchDaemon plist, Core executable, and the updated launchctl-discovery postinst/prerm scripts.
- The profile inventory changes after `fef14bd8` are newer source changes and require their own CI build before being included in a device test bundle.

### Current delivery distinction

| Item | Current status |
|---|---|
| Latest fully inspected package set | Build `fef14bd8`; IPA + tweak DEB + Core DEB + diagnostics DEB inspected |
| Manager profile inventory UI and Core endpoint | Implemented on branch after `fef14bd8`; CI build pending |
| Manager in-app backup / restore / cleanup execution | Not implemented; current maintenance page documents copyable terminal commands |
| Manager privileged profile file transfer | Not implemented; profile installation remains manual |
| Device launchd / localhost / injection / profile isolation | Pending iPhone 12 / iOS 16.2 evidence |


## Current Alpha11 source and CI checkpoint (2026-11-30)

The preceding audit sections record the 2026-11-26 baseline and are retained as history. They must not be read as a description of every later source change. The current Alpha11 tree now contains the following additional implementation:

- **In-app Root Helper pairing:** Manager Settings exposes a direct pairing action. `ModHWManagerApp.pairMaintenanceHelper()` sends the `pair` request through Core; the Root Helper checks the running app path, Manager Bundle ID, valid code-signing state and CDHash, then writes the root-owned pin. The standalone `mod-hw-manager-pair` command is a separate terminal fallback, not a prerequisite for the Manager UI flow.
- **Manager maintenance UI:** the Manager includes app-container backup, backup verification, restore, backup-first cleanup, Hook profile apply, Hook runtime status, Keychain-cleanup status, read-only self-test and iPhone 12 acceptance actions. These are source-level capabilities; their success on iPhone 12 / iOS 16.2 is not asserted without device results.
- **Global and per-App Hook profiles:** the Hook source selects `/var/mobile/Library/Preferences/com.modhw.ios.profiles/<Bundle-ID>.plist` first, then the global `com.modhw.ios.devices.plist`, then the legacy `/tmp/devices.plist` fallback. The selected profile is loaded at process initialization; a changed file does not hot-reload an already-running target process.
- **Current build artifacts:** CI produced Manager Build22 (bundle `com.modhw.manager`, iOS 16.0 minimum, arm64), Rootless Hook DEB `com.modhw.ios` 2.0.3~alpha11, Core DEB `com.idevelab.core.alpha11` 0.3.10~alpha11, diagnostics tools DEB `com.modhw.ios.diagnostics` 2.0.0~final6, and unified package `com.idevelab.fullsuite.alpha11` 2.0.3~alpha11. The unified package includes the Hook, Core, Root Helper and maintenance tools; it replaces/conflicts with the corresponding separately packaged components, so it is the one-DEB installation route.
- **CI evidence:** the Alpha11 package pipeline, Theos tweak pipeline, Core pipeline and Manager pipeline completed successfully for the Alpha11 source snapshot at `a27aae22ab5f5a98f22c08c4397f29e90ec5c6d0`. The active cleanup commit `4f3a6ea3cd55e4ff9e696eda47eaca63f61490e0` leaves every `mod_hw_for_ios_V2_alpha11/` file and active workflow file byte-identical to that built snapshot.
- **Repository cleanup:** the standalone `JailbreakTestTweak/` sample package and its dedicated workflow were removed from the active Alpha11 branch because they are not part of the mod_hw/iDeviceLab Alpha11 deliverable. The older `iDeviceLab-2.0-source-v2/` tree remains only as a documented legacy/reference source; it is not the Alpha11 build target.

**Still pending:** install the unified DEB and Build22 IPA on the actual iPhone 12 / iOS 16.2 Dopamine Rootless device; verify Core and Root Helper launch; use the Manager UI to pair; confirm global/per-App Hook records in target apps; and exercise backup, restore and cleanup with a disposable test app. CI success is not real-device acceptance.

- **Acceptance gate alignment:** corrected the read-only Core self-test to expect the shipped Core `0.3.10-alpha11` status and `sandboxed-app-group-bridge` mode, and aligned the iPhone 12 acceptance gate with the production TrollStore Manager bundle `com.modhw.manager` Build22 (rather than the older sandboxed Build19 diagnostic app). This prevents the final acceptance script from rejecting the actual production installation based on stale test constants.

- **Scoped Keychain cleanup:** the current Hook source processes a validated cleanup request when the target App next launches. It verifies the current process's `application-identifier` entitlement matches the target Bundle ID, then issues `SecItemDelete` for generic-password, internet-password, certificate, key and identity classes restricted to that private access group and `kSecAttrSynchronizable = false`. Shared access groups and synchronizable/iCloud items are not targeted. This is a source-level implementation; success and OS-specific behavior still require controlled iPhone 12 / iOS 16.2 testing. The 2026-11-26 “diagnostic only / not implemented” rows above remain historical baseline findings.
