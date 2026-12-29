# Building Jidar

Jidar has two parts that are built together: the Rust core in `core/` and the
Flutter app in `app/`, linked through `flutter_rust_bridge`.

## Toolchain

Verified with:

| Tool | Version |
| --- | --- |
| Flutter | 3.50.4 (stable) |
| Dart | 3.14.x (from the Flutter SDK) |
| Rust | 1.100.1 (`stable-x86_64-pc-windows-msvc`) |
| Visual Studio Build Tools | 2022, "Desktop development with C++" |
| JDK | 17 (Android builds) |
| Android SDK | compileSdk from Flutter, NDK 28.2.13676358 |
| NSIS | 3.11 (Windows installer only) |
| Perl | Strawberry Perl (needed by the vendored OpenSSL build) |

Windows builds also need the Visual C++ runtime on the target machine.

## Windows path length (important)

The vendored OpenSSL build inside `rusqlite` (`bundled-sqlcipher-vendored-openssl`)
runs OpenSSL's `Configure` through Perl, which uses Win32 `stat` calls limited to
`MAX_PATH` (260 characters). A deep checkout path therefore makes the build fail
with a confusing message about missing `providers/implementations/ciphers/*.c`
files.

Map a short drive letter to the repository and build from there:

```sh
subst J: C:\path\to\jidar
cd /d J:\app
flutter build windows --release
```

## Core (`core/`)

```sh
cd core
cargo test --workspace
```

The workspace holds `crates/jidar_core` (library, FFI API, tests). Release
builds of the app compile this crate in release mode through the cargokit
integration in the `flutter_rust_bridge` Flutter plugin.

After changing anything in `core/crates/jidar_core/src/api.rs`, regenerate the
bindings from the repository root:

```sh
flutter_rust_bridge_codegen generate
```

## Flutter app (`app/`)

```sh
cd app
flutter pub get
flutter analyze
flutter test
```

End-to-end on Windows (uses the real Rust core):

```sh
flutter build windows --debug
flutter test integration_test/vault_e2e_test.dart -d windows
```

## Windows release and installer

```sh
cd J:\app
flutter build windows --release
```

The release bundle lands in `app/build/windows/x64/runner/Release/`
(`jidar.exe`, `jidar_core.dll`, `flutter_windows.dll`, `pdfium.dll`,
`data/`, plugin DLLs).

Build the installer with NSIS:

```sh
cd app/windows/installer
makensis.exe jidar.nsi
```

Output: `app/build/windows/x64/installer/Jidar-Setup-0.1.2.exe`.
It installs per user into `%LOCALAPPDATA%\Programs\Jidar`, creates a Start Menu
shortcut and an uninstall entry, and never touches the user's vault data.

The installer and the executable are unsigned. Signing needs a code-signing
certificate and is not configured.

## Android release

The release build is signed with a keystore that lives outside the repository.

### Windows host prerequisites

The Rust core links vendored OpenSSL (through SQLCipher). Cross-compiling that
for Android from Windows needs three things on top of the NDK:

1. `make` on `PATH` (Strawberry Perl ships `gmake.exe`; copy it to `make.exe`).
2. A Perl that produces Unix paths **and** has `Locale::Maketext::Simple`,
   `ExtUtils::MakeMaker` and the `Pod::*` modules. Git for Windows' `perl`
   satisfies the path requirement; add the modules to `PERL5LIB`, for example:

   ```sh
   export PERL5LIB="/c/Users/<you>/.capy/work/perl5:/c/Users/<you>/.capy/work/ExtUtils-MakeMaker-7.70/lib"
   ```

   Strawberry Perl fails OpenSSL's "Unix like paths" check, so keep it out of
   `PATH` when building for Android.
3. The vendored cargokit already converts NDK toolchain paths to forward
   slashes (`app/rust_builder/cargokit/build_tool/lib/src/android_environment.dart`);
   OpenSSL's `sh`-driven Makefile cannot use Windows backslashes.

Linux and macOS hosts need none of this — only the NDK and a working Perl.

### Guard against silent native build failures

cargokit logs a failed cargo build without failing Gradle, which once produced
an APK without `libjidar_core.so`. `app/android/app/build.gradle.kts` now runs
`verifyJidarCoreDebug` / `verifyJidarCoreRelease` after packaging and fails the
build when a packaged APK is missing `libjidar_core.so` for any ABI that ships
`libflutter.so`.

1. Create the keystore once (JDK `keytool`):

   ```sh
   keytool -genkeypair -keystore C:/Users/<you>/.jidar-signing/jidar-release.jks \
     -alias jidar -keyalg RSA -keysize 4096 -validity 10000
   ```

   Back up the keystore **and** its password. Losing them means the app can no
   longer be updated on devices that installed a build signed with it.

2. Write `app/android/key.properties` (gitignored):

   ```properties
   storePassword=<keystore password>
   keyPassword=<key password>
   keyAlias=jidar
   storeFile=C:/Users/<you>/.jidar-signing/jidar-release.jks
   ```

3. Build:

   ```sh
   cd app
   flutter build apk --release
   flutter build appbundle --release
   ```

   Outputs: `app/build/app/outputs/flutter-apk/app-release.apk` and
   `app/build/app/outputs/bundle/release/app-release.aab`.

Without `key.properties` the release build falls back to the debug key so local
builds still run; never ship that artifact.

## Version numbers

- Dart/Flutter version: `app/pubspec.yaml` (`version: 0.1.2+3`).
- Displayed version in the app: `app/lib/version.dart`.
- Windows executable metadata: `app/windows/runner/Runner.rc` (comes from the
  Flutter build version).
- Installer version: `APP_VERSION` in `app/windows/installer/jidar.nsi`.

Update all four together, and record the change in `CHANGELOG.md`.
