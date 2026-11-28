# RustDesk Team for Android

This directory is a self-contained source snapshot of the LAN-only Team client.
Its Rust core, Flutter UI, Android platform code and build outputs are independent
of the desktop sources in the parent directory. Make Android changes here.

## Connecting

1. Put the phone and computer on the same LAN (Wi-Fi or Ethernet).
2. Add the phone's LAN IP to **Allowed IPs** on each controlled computer.
3. Open **RustDesk Team**, refresh **Local network**, and tap a computer.

Connections use the existing encrypted Team protocol and desktop allowed-IP rule.
The client supports full control, touch input, physical USB/Bluetooth keyboards,
mouse movement, buttons and scrolling. Android-reserved system shortcuts may be
handled by Android itself. The desktop must be running and permit TCP 21118 and
UDP 21119 on its LAN firewall.

The app has its own package ID, `com.carriez.flutter_hbb.team`.
It can coexist with stock RustDesk.

## Windows build

Prerequisites:

- Flutter 3.24.5, JDK 17, Rust with the `aarch64-linux-android` target.
- Android SDK platform/build-tools 36 and NDK 27.2.12479018.
- `cargo install cargo-ndk --version 3.5.4 --locked`.
- LLVM/libclang and vcpkg Android native libraries.

Run `.\prepare-native.ps1`, then `.\build-apk.ps1` in this directory. Optional parameters include
`-FlutterRoot`, `-AndroidSdk`, `-VcpkgRoot`, `-Install` and `-Device <adb-serial>`.
`-SkipNative` reuses an already-built native library; use it only for UI changes.
If PowerShell disables scripts, invoke them with
`powershell -NoProfile -ExecutionPolicy Bypass -File .\build-apk.ps1`
(and the equivalent command for `prepare-native.ps1`).

Output: `dist/rustdesk-team-arm64.apk`.

For local development, a release-mode APK uses the machine's Android debug
signing key unless `flutter/android/key.properties` supplies a release key.
Keep the same signing key for future in-place updates.

The copied `src/bridge_generated*.rs` and `flutter/lib/generated_bridge*` must
remain in sync; changing the Rust/Flutter bridge API requires regenerating both.
