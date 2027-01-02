# Jidar QA — what is automated and what needs a human

This document separates what the test suites prove from what a person has to look at.
Anything listed under "Manual checks" has no automated coverage and must be signed off by
hand on a real Windows or Android device before a release is tagged.

## Automated checks

Run from the repository root unless noted.

### Rust core (`core/`)

```sh
cd core && cargo test --workspace
```

Covers, with no UI involved:

- Vault lifecycle: create, unlock, lock, wrong passphrase, passphrase change, recovery
  phrase create/normalise/verify/rotate, reset with recovery phrase.
- Encryption and header: header epoch and digest anchored in `vault_meta`, pending →
  promote, anchorless database rejected outside epoch 1, missing or foreign `vault.db`
  failing closed, KDF parameter validation and calibration.
- Unlock throttling: free attempts, the 5/10/20/30 s ladder, per-vault isolation and a
  separate namespace for biometric attempts.
- Items: files, folders, notes, note tags, documents, secrets (collection + reveal),
  links (dedupe, kind detection, bridge API update/tag/favourite/search/thumbnail and
  delete/restore/purge, privacy setting blocking enrichment before the network, reopen
  persistence), expiring items, favourites, recently deleted, smart folders, global
  search, recent items, usage accounting.
- Backup and restore: streaming format v2, MAC over every header field, staged restore,
  in-place restore with verified encrypted safety copy, staged swap and rollback,
  interrupted-swap recovery, wrong passphrase, truncated and tampered files, pre-release
  `JIDBKP01` magic rejected with a plain message, size and entry caps.
- `tests/restore_in_place.rs`: bridge-level in-place restore locks the session, rejects
  wrong passphrases/tampered backups without touching the active vault, and leaves a
  safety copy that opens only with the previous passphrase.
- Link fetcher: SSRF allowlist for IPv4 and IPv6, redirect re-validation, deadline,
  thumbnail sniffing, local/private URLs blocked at save time.
- Collections and blobs: delete removes blobs and full-text index entries, same-collection
  checks, safe file names.

Test files: `core/crates/jidar_core/tests/{vault_flow,hardening,security}.rs` plus the
crate unit tests.

### Flutter app (`app/`)

```sh
cd app && flutter analyze && flutter test
```

- `flutter analyze` must report no issues.
- `test/widget_test.dart` drives the real widget tree against the in-memory fake backend:
  onboarding, unlock error handling, collections, tags, secrets masking and reveal,
  documents, links, global search and smart folders, Markdown notes, inactivity lock and
  native lock events, clipboard auto-clear, Windows Hello, security settings persistence,
  picker vs. background locking, narrow/mobile navigation, and the activity banner, empty
  states, About/version and shortcut sheet added for 0.1.0.
- `test/link_actions_test.dart` covers the Link Vault UI actions against the fake backend:
  categories, filters, list/grid views, edit/tag/favourite, refresh-off hints and failed
  refresh reloads, copy and browser-open fallback.
- `test/button_audit_test.dart` covers interactive button fixes across the shell: quick
  open tap/Enter, note save races and inline failures, stale tag filters, dialog
  validation, secret/document search clearing and custom field removal, settings rollback
  and auto-lock persistence, concurrent unlock, native lock dismissing dialogs, smart
  folder errors and collection-load races.
- `test/restore_backup_test.dart` covers in-place restore from Settings against the fake
  backend: verify passphrase or recovery phrase, explicit replace confirmation, cancel,
  wrong-passphrase and swap-failure errors, the unlock-screen notice with the safety copy
  path, and unlocking the restored vault with the backup passphrase.
- `test/coffee_ambient_test.dart` covers the cursor-reactive coffee ambient effect: shader
  render plus pointer wake and idle settle, rendered pixel response to hover, warm palette and
  AA text contrast of the subtle in-app palette, static fallback when disabled or when reduced
  motion is requested, controls above the backdrop staying tappable and typeable, and the
  lockscreen, desktop workspace and narrow empty-state integrations.
- `test/video_preview_test.dart` covers the video preview dialog: starting a loopback
  decrypting stream, loading/playing/paused/ended states, play/pause/replay, seeking,
  stopping the stream and engine on close, the honest error state with “Open with default
  player”, temp-copy deletion on close and when no player accepts the file, stream-start
  failures, Link Vault YouTube links opening through `url_launcher` or the Windows shell
  fallback without a generic error, Media Foundation first-frame thumbnail generation
  with poster fallback, and the Windows engine publishing decoded frames through a Flutter
  texture with its aspect ratio.

### Windows end-to-end (`app/`)

```sh
cd app && flutter build windows --debug
flutter test integration_test/vault_e2e_test.dart -d windows
```

The integration tests run the real Rust core through the Flutter-Rust bridge on Windows:
onboarding, unlock, collections, file import/export round-trip, note tags, links, link
fetch opt-out, Windows Hello availability, capture protection, Markdown preview, smart
folders, recent items, encrypted backup, verification and in-place restore with safety
copy. They also verify the loopback video stream over real HTTP (full and range reads,
wrong-token rejection, stop), Media Foundation first-frame thumbnail extraction, and
in-app playback of a tiny MP4 whose native clock advances from a decrypting stream, whose
decoded frames are non-black and visible in the composited dialog video area (Flutter
texture widget sized and placed inside the preview pane), plus a corrupted-video error
state with the default-player fallback. A second test drives the
offline Link Vault UI against real Rust: add video/playlist/channel/web links, filter
chips and clearing on add, edit/tag/favourite, favourites removal, refresh-off toast,
grid delete, restore, purge, and backend checks for tags, favourites, search, missing
thumbnails, privacy setting and delete/purge persistence.

### Android build

```sh
cd app && flutter build apk --debug
```

This proves the Android project compiles and packages. It does not prove runtime
behaviour — see below.

## Manual checks

These have no automated coverage. Each must be walked through by a person on a real
device before release.

### Windows

| Area | What to check | Last verified |
| --- | --- | --- |
| File import dialog | "Import files" opens the native Windows picker, picked files land in the selected collection | not automated — needs manual pass |
| Save / export dialog | Exporting a file opens the native save dialog with the original file name suggested | not automated — needs manual pass |
| Drag and drop | Dragging files from Explorer onto the Files view imports them and shows the drop banner; cancelling aborts cleanly | not automated — needs manual pass |
| Backup / restore dialogs | Save dialog for backup, open dialog for verify, passphrase dialog and replace confirmation for in-place restore; the unlock screen shows the safety copy path | not automated — needs manual pass |
| Windows Hello | Prompt appears before the DPAPI-protected vault secret is used; cancelling fails closed | not automated — needs manual pass |
| Tray icon | Hide to tray and reopen from the tray; hiding locks the vault | not automated — needs manual pass |
| Capture protection | Screenshots of the app window are blocked | not automated — needs manual pass |
| Keyboard shortcuts | Ctrl+K opens quick open, Ctrl+L locks the vault, Enter/Esc in quick open | covered by widget-level keys only |
| Dark mode | Every screen and the empty states stay readable, chips use a contrasting foreground | visual check |
| Coffee ambient effect | Hovering the lockscreen and desktop workspace moves the warm coffee fluid lighting smoothly (the trail lags and settles; no animation at rest); light and dark themes stay readable; Windows “Show animations” off shows the static gradient | widget tests cover shader, pointer response, fallback, contrast and hit testing; visual pass not performed |
| Video playback | A saved MP4/MOV plays in the preview dialog with working play/pause, seek, audio and visibly moving picture; the surface sits inside the dialog with the right aspect ratio and disappears on close | playback state, frame pixels and surface placement automated; audio and visual smoothness need a manual pass |
| Video fallback | “Open with default player” decrypts to an app-private temp copy, opens the default player, and leaves no plaintext temp file after closing the dialog or locking | not automated — needs manual pass |
| Link Vault browser open | Clicking a saved YouTube video link opens the system browser (no error toast or in-app playback attempt) | system browser launch is manual; shell fallback covered by widget tests |

### Android

Emulator results, the native-library defect that pass exposed, and the
step-by-step on-device checklist live in [android-qa.md](android-qa.md).

| Area | What to check | Last verified |
| --- | --- | --- |
| Onboarding and unlock | Create a vault, unlock, rotate the recovery phrase | not verified — Android validation pass pending |
| Storage Access Framework | Import and export through the system picker | not verified — pending |
| Biometric unlock | Prompt appears, secret is used, wrong match fails closed | not verified — pending |
| Background / screen off | Home, app switch and screen off lock the vault; the SAF picker does not | not verified — pending |
| Shared links | Sharing a link into Jidar asks for confirmation before saving | not verified — pending |
| Notifications | Titles are hidden unless the user opts in; notification visibility is secret | not verified — pending |
| Backup rules | `allowBackup=false`, data extraction and backup rules exclude the vault | not verified — pending |
| Release signing | Release build signs with the keystore from `android/key.properties` | not verified — pending |
| Video playback | A saved MP4/MKV plays in the preview dialog via ExoPlayer from the loopback decrypting stream (cleartext only for 127.0.0.1); seek and close work | not verified — pending device pass |
| Video fallback | “Open with default player” opens a default video app through FileProvider and removes the cache temp copy on close/lock | not verified — pending device pass |
| Coffee ambient effect | Touch-dragging the lockscreen and empty states moves the coffee fluid; “Remove animations” shows the static gradient; scrolling lists stays smooth | not verified — pending device pass |

## Ground rules

- Do not mark a release ready on automated checks alone while any manual check above is
  still unperformed.
- When a manual check fails, file the exact step and the observed result; a passing suite
  does not cancel a failing manual pass.
- The fake backend used in widget tests never touches disk or the Rust core, so widget
  tests cannot prove encryption, KDF, backup or network behaviour.
