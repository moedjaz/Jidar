# Android QA — emulator results and the on-device checklist

Android runtime behaviour was first exercised on an emulator during the 0.1.0
validation pass. This page records what was verified where, the defect it
exposed, and the checklist still owed on a real phone.

## What was verified on the emulator

Setup on the build laptop (LAPTOP-A89QUPP7, Windows 11, ASUS Vivobook 14):

- WHPX (Windows Hypervisor Platform) was already available; `emulator -accel-check`
  reported `WHPX(10.0.26300) is installed and usable`.
- SDK packages installed: `emulator`, `system-images;android-36;google_apis;x86_64`.
- AVD `jidar36` (Pixel 6, API 36, google_apis, x86_64) boots in about 56 s with
  `-no-window -gpu swiftshader_indirect`.

Results against the signed release APK:

| Check | Result |
| --- | --- |
| Signed release APK installs on API 36 | Pass |
| App process starts and stays alive | Pass (after the fix below) |
| `libjidar_core.so` present for `arm64-v8a`, `armeabi-v7a`, `x86_64` | Pass (after the fix below) |
| Capture protection: `FLAG_SECURE` on the main window | Pass — `dumpsys window` lists `SECURE` in the window flags and `screencap` returns an all-black image |
| Shared link intent reaches the running app (`am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT …`) | Pass — delivered to the running activity, no crash |
| Onboarding, unlock, biometric, import, notes, expiry notification, background lock | **Not executed on the emulator** — see below |

### Defect found and fixed: the APK shipped without the Rust core

The signed 0.1.0 release APK from PR J crashed at launch:

```
Unhandled Exception: Invalid argument(s): Failed to load dynamic library
'libjidar_core.so': dlopen failed: library "libjidar_core.so" not found
```

The APK contained `libflutter.so`, `libapp.so`, `libpdfium.so` and plugin
libraries but no `libjidar_core.so` for any ABI. Causes, all in the Windows
Android build path:

1. cargokit hands the Rust build the NDK compiler paths with Windows
   backslashes; OpenSSL's Configure writes them into a Makefile that is run by
   `sh`, which drops the backslashes and can no longer find `clang`. Fixed in
   the vendored cargokit (`app/rust_builder/cargokit/build_tool/lib/src/android_environment.dart`)
   by converting toolchain paths to forward slashes.
2. Building vendored OpenSSL for Android from a Windows host needs a
   Unix-path Perl with `Locale::Maketext::Simple`, `ExtUtils::MakeMaker` and the
   `Pod` modules, plus `make` on `PATH`. Strawberry Perl fails OpenSSL's
   "Unix like paths" check; Git for Windows' `perl` lacks the modules. See
   `docs/BUILD.md` for the working setup.
3. cargokit logged the failed cargo build as `SEVERE:` and Gradle still
   produced an APK. `app/android/app/build.gradle.kts` now verifies every
   packaged APK contains `libjidar_core.so` for each ABI that ships
   `libflutter.so` and fails the build otherwise.

After the fix the release APK (97.8 MB) contains the Rust core for all three
ABIs, installs and starts.

### Why the interactive flows were not run on the emulator

- The debug build for `flutter test integration_test/vault_e2e_test.dart`
  compiles the Rust core for four ABIs from scratch; a single pass exceeded
  30 minutes on this laptop and had to be cut twice. `test_driver/integration_test.dart`
  now exists so the integration test can be driven against a prebuilt APK with
  `flutter drive --use-application-binary …` on a faster machine.
- The Flutter UI exposes no accessibility tree on a clean emulator, so
  `uiautomator dump` returns empty nodes and the flows cannot be driven by
  script without an emulator-side accessibility service.

## On-device checklist (owner, real phone)

Sideload the signed release APK from the 0.1.0 release
(`Jidar-0.1.0-release.apk`, or `handoffs/MOED-4/` in the Captain's artifacts).
Android will warn about an unknown source; the APK is signed with the release
keystore, so a debug build from the same package name cannot be installed over
it.

Work through the list in order and note pass/fail per item:

1. **Onboarding** — the app opens on "Welcome to Jidar". Create a vault with a
   passphrase of at least 8 characters; the 24-word recovery phrase is shown;
   the verification step asks for three words and "Open my vault" unlocks.
   - Fails if: the app shows a blank screen, says the core is missing, or the
     phrase words do not match what is shown.
2. **Lock and unlock** — Settings → "Lock now" returns to the unlock screen;
   the correct passphrase unlocks again; a wrong passphrase shows
   "Incorrect passphrase." and repeated wrong attempts start a cool-down.
3. **Biometric unlock** — enable biometric unlock from the unlock screen or
   Settings; approve the prompt; the vault unlocks. Cancel or fail the prompt
   and the vault stays locked.
4. **Import a file** — pick a small file through the system picker; it appears
   in Files, previews, and survives a lock/unlock cycle.
5. **Notes** — create a note, write Markdown, save, reopen and edit.
6. **Link Vault** — add a link; a duplicate link is rejected; leave
   "Fetch link titles" off unless you want a network request.
7. **Share sheet** — share a link from Chrome (Share → Jidar). Jidar opens and
   asks for confirmation before saving; decline and nothing is saved.
8. **Expiry notification** — create a document or secret expiring today or
   tomorrow, allow notifications; the reminder arrives without the item title
   unless "Show item titles in reminders" is on.
9. **Capture protection** — try to screenshot the app (Power + Volume Down).
   The screenshot should be blocked or blank. Toggle capture protection in
   Settings to check the opposite.
10. **Background lock** — with auto-lock on, press Home or switch apps; return
    to Jidar and it asks for the passphrase (or biometrics). Opening the system
    file picker from inside Jidar should **not** lock the vault.
11. **Screen off** — lock the phone screen while Jidar is foreground; unlocking
    the phone should show the lock screen, not the vault.
12. **Shared-link duplicate check** — share the same link twice from Chrome;
    the second attempt should say it is already saved.

### How to report results

For each failure note: the checklist number, what happened, what you expected,
the device model and the Android version. A `adb logcat -d | grep -i flutter`
capture taken right after the failure is the most useful attachment. The
`docs/qa.md` table for Android should be updated with the date of the pass once
every row above is walked through.
