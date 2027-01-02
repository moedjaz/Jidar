# Changelog

All notable changes to Jidar are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [0.1.5] — 2027-01-02

### Added

- Windows vault video picture: Media Foundation/EVR now publishes decoded
  frames into a Flutter texture inside the preview dialog at the correct
  aspect ratio (capped at 1280×720), with capture protection covering the
  picture and Android continuing on ExoPlayer.
- Cursor-reactive coffee ambient effect: a fragment-shader fluid with lagging
  pointer follow and a deep coffee-brown palette (espresso, dark chocolate,
  warm brown, near-black) on the lockscreen and onboarding, plus a subtle
  version in desktop workspace empty areas. Motion stops at rest and falls
  back to a static gradient when disabled or reduced motion is requested.
- Encrypted reminders notebook (schema v6): AES-encrypted reminder title/note
  bound to row AAD, collection scoping, optional linked item and done flag,
  Upcoming/Overdue/Done groups, edit/open/complete/delete, and due
  notifications reusing the existing local notification path.
- Consistent file actions in Documents, Photos and Videos across list and grid
  view: rename, delete, move to collection/folder, export, favourite, restore
  and purge; switching sections clears stale folder filters.
- Creator credit "Made by MoedJaz" in the sidebar, mobile More sheet and
  lockscreen, opening x.com/moedjaz; lockscreen display typography, a
  procedural 3D Jidar mark and a scrubbable exploded view.

### Fixed

- Windows launch and tray behaviour: a per-executable single-instance mutex
  focuses the existing window on a second launch and exits cleanly; tray
  balloon events no longer open the window; the temporary tray icon is removed
  on timeout/click; the installer finish page no longer starts Jidar by
  default and no autostart entries are written.
- Video section flicker: stable shell layout around the activity banner,
  synchronous cached thumbnails with previous-thumbnail retention while
  reloading, completed extractions cached even if a waiter cancels, shared
  video/photo extension classification, cached theme data and deduplicated
  video view-rect updates.

### Changed

- Database schema v6 adds the `reminders` table; existing v5 vaults migrate
  automatically on unlock, and backup/restore includes reminders.

### Known limits

- Windows video audio output and subjective playback smoothness still need a
  manual device pass; the texture path copies decoded frames through the CPU.
- Real-device visual checks for the coffee ambient effect (and Android touch
  performance) remain manual QA items.
- Reminder notifications are checked on vault load/unlock and after saves;
  there is no background OS scheduler while Jidar is closed.

## [0.1.4] — 2027-01-02

### Fixed

- ID & Cards and Secrets rows/icons now open their entries (also Favourites,
  Reminders and Smart folders).
- Vault videos play in-app (Windows Media Foundation, Android ExoPlayer) over
  a loopback decrypting stream, with an "Open with default player" fallback
  and temp cleanup; Link Vault links open in the browser; real first-frame
  video thumbnails.
- Unlock tagline: "A quiet wall around what matters."
- Proactive bug fixes: long collection titles, responsive headers, scrollable
  Collection/Search, shared links kept while locked, duplicate-titled document
  targeting, corrupt-image fallback, input privacy flags, thumbnail cache lock
  guard and inline dialog validation.

### Added

- Images stored directly in ID & Cards: direct import, gallery,
  preview/detach/delete, linked to the entry, hidden from Files listings, and
  moved/restored with the entry.

### Changed

- Restore from backup now restores in place: passphrase or recovery phrase
  verified, a safety copy of the current vault kept, rollback on failure, and
  unlock with the backup's passphrase.

## [0.1.3] — 2026-12-31

### Added

- Warm ivory/earthy/gold design system with a redrawn unlock screen.
- Grid view previews: encrypted image thumbnails, HEIC via the Windows Imaging
  Component (WIC), PDF first pages, video poster with play badge, and
  document-type cards, backed by an encrypted thumbnail cache.
- Restructured sidebar with GENERAL, FILES, VAULT DATA, KEEP AN EYE ON, SMART
  FOLDERS and CUSTOM COLLECTIONS sections; Default Storage is kept separate
  from custom collections.
- Direct import per section (Documents, Photos, Videos, Notes, Secrets, Links),
  an All files route, move-to-collection with key re-wrapping, and custom
  collection create/rename/recolour/reorder/delete.

### Fixed

- Button audit: stale filters hiding new items, dialogs closing on invalid
  input, note edits dropped mid-save, failed settings toggles, auto-lock
  persistence, concurrent unlock leaking a session, dialogs surviving lock,
  Links/favourites/restore/purge actions, and backend parity.

### Known limits

- Video first-frame extraction is not implemented (poster with play badge).
- HEIC thumbnails need the Windows HEIF extension.
- DOCX/XLSX/PPTX show document-type cards, not content thumbnails.
- Notes have no attachments.

## [0.1.2] — 2026-12-29

### Added

- White, gold and black light theme with a gold-aligned dark mode and a one-tap
  light/dark toggle; the appearance choice is persisted and applied from the
  first frame.
- Pre-built collections Personal, Work, Finance, Learning and Development for
  new vaults and existing default-empty vaults; removed the empty folder
  scaffold and the "create a collection" copy.

### Fixed

- Folders and favourites reload after changes, so new, renamed, deleted and
  moved folders and favourites refresh in the UI (the 0.1.1 fix).

## [0.1.1] — 2026-12-29

### Fixed

- New folder, rename folder, delete folder, move file into/out of a folder and
  the Favourites view now refresh in the UI. `VaultController._loadCurrent()`
  reloads folders and favourites when a collection opens or after an item
  changes; those reload calls had been dropped during earlier feature merges,
  so folder changes were saved but never displayed.
- Regression tests cover the bridge folder API (create, list, rename, move,
  delete and reopen), the folder dialogs and reload wiring in Flutter, and the
  real Rust core on Windows including backup/restore.

## [0.1.0] — 2026-12-27

First packaged release. Windows and Android only; macOS and iOS are on hold.

### Added

- Encrypted vault core in Rust: one vault per folder, master key wrapped by an
  Argon2id-derived key, SQLCipher database, per-file encrypted blobs.
- 24-word recovery phrase created at onboarding, shown once, verifiable and
  replaceable from Settings (requires the current passphrase).
- Collections, folders, files, notes (Markdown), documents, secrets, links,
  favourites, recently deleted, smart folders, tags, global search and recent
  items.
- Link vault with opt-in metadata fetching through a single hardened fetcher:
  public http(s) addresses only, private/loopback/link-local targets rejected,
  redirects re-validated per hop, 20 s deadline.
- Encrypted backup and restore (streaming format v2) with verification,
  per-field MAC, staging and size/entry caps.
- File previews: images, PDF (pdfium), text, and HEIC via the Windows Imaging
  Component.
- Windows desktop app: tray icon, drag and drop import, native file dialogs,
  capture protection, clipboard auto-clear, auto-lock, Windows Hello presence
  gate with a per-user DPAPI-protected secret.
- Android app: storage access framework import/export, biometric unlock with
  the secret held in the Keystore, shared-link confirmation, secret notification
  visibility, backups disabled for app data.
- Windows installer (`Jidar-Setup-0.1.0.exe`, per-user NSIS, Start Menu
  shortcut, uninstaller) and signed Android release builds
  (`app-release.apk`, `app-release.aab`).

### Security

- Unlock throttling: five free attempts, then 5/10/20/30 s cool-downs, per
  vault, with a separate counter for biometric attempts.
- KDF policy enforced on create and change (Argon2id, ≥ 19 MiB, t ≥ 2), with a
  calibration spot check.
- Header rollback protection: the header epoch and keyed digest are anchored
  inside the encrypted database; a missing or foreign `vault.db` fails closed.
- Passphrase change and recovery-phrase replacement verify the current secret.
- `PRAGMA cipher_memory_security = ON`, constant-time comparisons, zeroized key
  material, redacted secret types and atomic writes.
- All MOED-7 adversarial review findings fixed and covered by regression tests.

### Known limits

- Windows Hello is a user-presence gate plus a per-user DPAPI file; it is not
  hardware-bound and the WinRT signature cannot be verified.
- The biometric secret crosses the Flutter-Rust bridge as zeroizable bytes.
- Backups made by pre-release builds (format 1) are refused with a plain
  message.
- Whole-snapshot rollback of the vault folder is not detected (documented
  pre-sync limitation).
- Installers and builds are unsigned: Windows SmartScreen and Android will warn
  until the owner adds signing certificates beyond the Android release keystore.
- Android runtime behaviour has not been validated on a device yet.
