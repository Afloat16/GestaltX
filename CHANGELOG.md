# Changelog

English | [简体中文](CHANGELOG_ZH-CN.md)

## [1.2.0] - 2026-12-22

Build `12222100`.

### Added

- hotd0g/Splork access backend and unified MobileGestalt cache route: legacy App Group query on iOS 26.0–27.2, hotd0g parent grant + single-group race on iOS 27.3+.
- Oracle-free route selection in About: Auto, splork, and worse_query, with per-route log tags (`[splork]`, `[worse_query]`, `[mgcache]`).
- Support range updated to **iOS 26.0 – 27.4 Beta** across the app, compatibility view and documentation.
- Splork (hotd0g fork by huami1314 & lostfnm) and hotd0g credited in About and Credits & Licenses.
- **Remove CH/A Restriction** preset (formerly Additional Options) sets the green-tea / not-green-tea cache flags; it can be used to attempt force-enabling Siri AI / Apple Intelligence and removing eSIM addition limits on CH/A devices (availability depends on model, OS and Apple services).

### Changed

- Access logging now names the exploit that actually ran; scope path mismatches are rejected and failed writes report the original file as untouched.
- Generic device reads/writes pick the selected access route consistently.

## [1.1.1] - 2026-11-14

Build `11140102`.

### Added

- App Audio Library: replace notification sounds with custom audio. Apps not shown in the list can use the capture guide to obtain their notification-sound paths.
- Pairing & Device Connection: used to obtain required paths.

### Changed

- Case-insensitive cache UUID comparison (#131)
- Reject trailing text in date fields (#132)
- Share-inbox fallback (#133)
- Validate backup metadata filenames (#134)
- Reduce cache descriptor string-scan allocations (#135)
- Reuse one preview snapshot for field search (#136)
- Preserve field edits over layout presets (#137)
- Preserve existing plist keys when editing fields (#138)
- Reduce allocations in exact plist comparisons (#139)
- Traverse document differences once (#140)
- Fix Face ID failing after enabling Apple Intelligence (#128)
- Add missing localization for #128 (#146)
- Pairing paths are migrated when a reinstall moves the app data container.

### Fixed

- Fix pairing failure in side-loaded release builds.
- Add the missing Face ID recovery localization strings.
- Fix audio file selection in side-loaded builds.
- Refresh captured sounds immediately and cache the app audio list.
- Show LocalDevVPN guidance and stop capture when the tunnel does not connect.

## [1.0.9] - 2026-11-14

Build `11140100`.

### Fixed

- Fix pairing failure in side-loaded release builds.

## [1.0.8] - 2026-11-13

Build `11132300`.

### Added

- App Audio Library: replace notification sounds with custom audio. Apps not shown in the list can use the capture guide to obtain their notification-sound paths.
- Pairing & Device Connection: used to obtain required paths.

### Changed

- Case-insensitive cache UUID comparison (#131)
- Reject trailing text in date fields (#132)
- Share-inbox fallback (#133)
- Validate backup metadata filenames (#134)
- Reduce cache descriptor string-scan allocations (#135)
- Reuse one preview snapshot for field search (#136)
- Preserve field edits over layout presets (#137)
- Preserve existing plist keys when editing fields (#138)
- Reduce allocations in exact plist comparisons (#139)
- Traverse document differences once (#140)
- Fix Face ID failing after enabling Apple Intelligence (#128)
- Add missing localization for #128 (#146)
- Pairing paths are migrated when a reinstall moves the app data container.

### Fixed

- Add the missing Face ID recovery localization strings.

## [1.0.7] - 2026-11-13

Build `11130112`.

### Fixed

- Fix container discovery on iOS 27.3 so wallpaper and App Launch Images can locate their containers again.

## [1.0.6] - 2026-11-12

Build `11122300`.

### Added

- Add custom lock screen text in System Settings, applied without restarting the device.
- Add Wallpaper Settings for importing, applying and removing wallpaper packs, including `.tendies` and `.zip` import through the share extension.
- Add App Launch Images with custom photos, full-resolution saving to Photos, automatic backups and restore.
- Add Japanese localization based on [@kagithu](https://github.com/kagithu)'s contribution, with missing strings completed ([#124](https://github.com/huamidev/GestaltX/issues/124)).
- Add the iPhone Air Dynamic Island layout ([#105](https://github.com/huamidev/GestaltX/pull/105)).

### Changed

- Add a symbol to Discard Changes. Apply Changes and Discard Changes now turn gray when there are no pending changes.

### Fixed

- Preserve device-specific On-Device Siri capability values instead of overwriting them with a generic value, which could revert the Apple Intelligence Siri interface ([#102](https://github.com/huamidev/GestaltX/pull/102), [#98](https://github.com/huamidev/GestaltX/issues/98)).
- Improve shared-import cancellation and temporary-file cleanup.

**Full Changelog**: https://github.com/huamidev/GestaltX/compare/v1.0.5...v1.0.6

## [1.0.5] - 2026-11-11

Build `11111140`.

### Added

- Spanish localization, bringing the app to nine supported locales ([#97](https://github.com/huamidev/GestaltX/pull/97)).
- iPhone Air model presets ([#92](https://github.com/huamidev/GestaltX/pull/92)) and a Japanese README ([#83](https://github.com/huamidev/GestaltX/pull/83)).

### Changed

- About now lists the supported OS as iOS / iPadOS 27.x. Installation remains
  available on 26.x, where on-device MobileGestalt access is marked unsupported.
- Updated Korean translations ([#84](https://github.com/huamidev/GestaltX/pull/84)) and corrected mixed-language text in
  Traditional Chinese and other locales ([#61](https://github.com/huamidev/GestaltX/pull/61)).
- Renamed the Chinese Photos Clean Up preset to “照片消除”.
- Corrected the Internal Build label and added confirmation before enabling
  this system-wide flag ([#60](https://github.com/huamidev/GestaltX/pull/60)).

### Fixed

- Device access preserves existing App Group cache contents ([#55](https://github.com/huamidev/GestaltX/pull/55)).
- Reverting Dynamic Island restores its layout together with its capability
  flag, without discarding unrelated staged artwork changes ([#58](https://github.com/huamidev/GestaltX/pull/58)).
- Original-value recovery now checks the cache generation and layout, keeps
  unavailable originals distinct from missing fields, and avoids repeatedly
  reading old backup history ([#65](https://github.com/huamidev/GestaltX/pull/65), [#66](https://github.com/huamidev/GestaltX/pull/66)).
- Restoring an unchanged backup skips unnecessary device writes ([#69](https://github.com/huamidev/GestaltX/pull/69)).
  Failed backup deletions remain retryable ([#70](https://github.com/huamidev/GestaltX/pull/70)), and local backup
  replacement clears inherited device-ownership status ([#64](https://github.com/huamidev/GestaltX/pull/64)).
- Exports of verified device backups carry device-bound proof ([#59](https://github.com/huamidev/GestaltX/pull/59)).
  Temporary export files are removed after sharing or cancellation ([#62](https://github.com/huamidev/GestaltX/pull/62)).
- Direct file imports are captured before confirmation is deferred ([#63](https://github.com/huamidev/GestaltX/pull/63)),
  and coordinated reads run off the main thread ([#75](https://github.com/huamidev/GestaltX/pull/75)). Temporary provider
  failures ([#74](https://github.com/huamidev/GestaltX/pull/74)) or one inaccessible App Group ([#71](https://github.com/huamidev/GestaltX/pull/71)) no longer block
  other queued imports.
- Shared import handling checks container boundaries, rejects symlink paths,
  bounds filename metadata, and cleans abandoned files without interrupting
  active writers ([#72](https://github.com/huamidev/GestaltX/pull/72), [#73](https://github.com/huamidev/GestaltX/pull/73), [#76](https://github.com/huamidev/GestaltX/pull/76)).
- Device identity changes are rejected before system writes ([#67](https://github.com/huamidev/GestaltX/pull/67)).
  Duplicate cache descriptors are validated ([#56](https://github.com/huamidev/GestaltX/pull/56)), and unchanged NaN
  values compare consistently ([#68](https://github.com/huamidev/GestaltX/pull/68)).

### Download and signing

- Some users report incomplete downloads with Safari on iOS 27. If an IPA is
  reported as damaged or cannot be extracted, download it again; it may take
  several attempts. Try another browser if the issue persists. This has not
  been confirmed as a Safari or iOS defect.
- Re-sign with a certificate and profile containing at least one usable App
  Group. Keep the share extension and configure a common App Group for both
  the app and extension.

**Full Changelog**: https://github.com/huamidev/GestaltX/compare/v1.0.4...v1.0.5

## [1.0.4] - 2026-11-10

Build `11101436`.

### Added

- WAPI preset under **Device → Presets**: disable the WAPI regulatory flag or
  restore the recorded original value. The cached Boolean is resolved from the
  device's own MobileGestalt image instead of a hard-coded slot (#30).
- Per-device originals for the WAPI flag. The value survives edits, app
  restarts, journal migration, and is restored together with the other cached
  options (#30).
- New display presets: high-luminance Always-On Display, AOD flipbook and its
  entry count, HDR photo display, wallpaper parallax control, and experimental
  PWM and DisplayPort capability flags.
- New device presets: Collision SOS, Audio Mix, and Spatial FaceTime audio.
- New intelligence presets: on-device Siri, Audio Intelligence, Personal
  Translator, Photos Clean Up, Handwriting Synthesis, and always-listening Hey
  Siri. These remain capability flags; hardware and region still decide what
  actually runs.
- Korean localization, bringing the app to eight supported languages (#24).
- CI now builds an ad-hoc signed IPA automatically and uploads it as an
  artifact; tag and release runs also attach it to the matching release.

### Changed

- Additional Options and the WAPI row are shown directly in
  **Device → Presets**. The hidden ten-tap unlock on the About version string
  was removed.
- Restore and open actions are disabled while the current document has staged
  edits. Save or discard them first instead of silently losing the changes
  (#37).
- Version bumped to 1.0.4 (`CURRENT_PROJECT_VERSION` 11101436). README version
  badges and the build date were updated.
- All new user-facing strings are localized in the eight supported languages
  (English, Simplified Chinese, Traditional Chinese for Taiwan and Hong Kong,
  Vietnamese, Russian, Persian, and Korean) (#30, #38).

### Fixed

- Device access now falls back across every signed App Group instead of
  trusting the first one. This fixes the `MobileGestalt access was denied`
  error on builds signed with a certificate that carries multiple App Groups
  (#47).
- Field editing preserves exact 64-bit integers, including unsigned values
  above `Int64.max`. Read-back comparison no longer aliases `UInt64.max` with
  `-1` (#31).
- Opening a field and applying it unchanged no longer re-parses its display
  text, preserving sub-millisecond `Date` precision and nested values in
  arrays and dictionaries (#34).
- Malformed `ArtworkTraits` values are no longer replaced or lost when a model
  name or Dynamic Island layout preset is applied. The UI explains that the
  field must be fixed in MG Control first (#38).
- Device backup restores reject a different `CacheUUID`, `CacheVersion`, or
  `CacheData` length before any write, instead of restoring an incompatible
  cache layout (#32).
- Saved backups are verified against their recorded size and SHA-256 digest
  before reuse. Legacy backups without a digest remain readable (#33).
- Shared plist imports reject FIFOs, sockets, directories, and symlinks instead
  of blocking on them, while still accepting regular files (#35).
- File Provider imports coordinate their reads, so placeholders are
  materialized and concurrent changes cannot corrupt the read (#39).
- Cancelling the share extension now resumes a stalled provider continuation
  and cancels the underlying `Progress`, instead of hanging the extension
  (#36).
- Rejecting or confirming one shared plist no longer leaves later queued
  imports waiting for another foreground event. Invalid entries are skipped
  and the queue continues in order (#40).
- Backup restore now validates the saved layout before creating a recovery
  backup or journal entry, so a rejected restore has no side effects (#32).

### Security

- Backup integrity uses a persisted SHA-256 digest. A same-size replacement
  with another valid plist is detected (#33).
- Inbox scans and imports open files with `O_NOFOLLOW` and require a regular
  file descriptor, preventing named-pipe and symlink tricks (#35).

**Full Changelog**: https://github.com/huamidev/GestaltX/compare/v1.0.3...v1.0.4

[1.0.6]: https://github.com/huamidev/GestaltX/releases/tag/v1.0.6
[1.0.5]: https://github.com/huamidev/GestaltX/releases/tag/v1.0.5
[1.0.4]: https://github.com/huamidev/GestaltX/releases/tag/v1.0.4
