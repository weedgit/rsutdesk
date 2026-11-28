# Standalone ARM64 Android build. All project outputs stay under this folder.
param(
    [string]$FlutterRoot = 'C:\flutter',
    [string]$AndroidSdk = "$env:USERPROFILE\Android\Sdk",
    [string]$NdkVersion = '27.2.12479018',
    [string]$VcpkgRoot = 'C:\vcpkg',
    [switch]$SkipNative,
    [switch]$Install,
    [string]$Device
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$env:ANDROID_HOME = $AndroidSdk
$env:ANDROID_NDK_HOME = Join-Path $AndroidSdk "ndk\$NdkVersion"
$env:ANDROID_NDK_ROOT = $env:ANDROID_NDK_HOME
$env:VCPKG_ROOT = $VcpkgRoot
$env:OPENSSL_NO_VENDOR = '1'
$env:OPENSSL_DIR = Join-Path $VcpkgRoot 'installed\arm64-android'
$env:OPENSSL_STATIC = '1'
Remove-Item Env:SODIUM_LIB_DIR -ErrorAction SilentlyContinue
Remove-Item Env:SODIUM_SHARED -ErrorAction SilentlyContinue
$env:LIBCLANG_PATH = 'C:\Program Files\LLVM\bin'
$llvm = Join-Path $env:ANDROID_NDK_HOME 'toolchains\llvm\prebuilt\windows-x86_64'
$resource = Get-ChildItem "$llvm\lib\clang" -Directory | Select-Object -First 1
# Host libclang needs the Android headers explicitly when cross-generating FFI.
$env:BINDGEN_EXTRA_CLANG_ARGS = (
    "--sysroot=`"$llvm\sysroot`" -isystem `"$llvm\sysroot\usr\include\aarch64-linux-android`" " +
    "-isystem `"$($resource.FullName)\include`""
).Replace('\', '/')
$env:PATH = "$FlutterRoot\bin;$AndroidSdk\platform-tools;$env:PATH"
$jni = Join-Path $root 'flutter\android\app\src\main\jniLibs\arm64-v8a'
Push-Location $root
try {
    if (-not $SkipNative) {
        if (-not (Test-Path "$env:ANDROID_NDK_HOME\source.properties")) {
            throw "Install Android NDK $NdkVersion with sdkmanager first."
        }
        if (-not (Test-Path "$env:OPENSSL_DIR\lib\libvpx.a")) {
            throw 'Missing Android native dependencies. Run prepare-native.ps1 first.'
        }
        # Override only Android's sodium build script. Windows build dependencies
        # retain the crate's bundled MSVC library.
        New-Item -ItemType Directory 'native-libs' -Force | Out-Null
        $sodiumLib = (Join-Path $env:OPENSSL_DIR 'lib').Replace('\', '/')
        @"
[target.aarch64-linux-android.sodium]
rustc-link-lib = ["static=sodium"]
rustc-link-search = ["$sodiumLib"]
"@ | Set-Content 'native-libs\sodium.toml' -Encoding ASCII
        & cargo ndk --platform 23 --target arm64-v8a build --config native-libs/sodium.toml --locked --release --features flutter --lib
        if ($LASTEXITCODE) { throw 'Android Rust build failed' }
        New-Item -ItemType Directory $jni -Force | Out-Null
        Copy-Item 'target\aarch64-linux-android\release\liblibrustdesk.so' "$jni\librustdesk.so"
        Copy-Item "$env:ANDROID_NDK_HOME\toolchains\llvm\prebuilt\windows-x86_64\sysroot\usr\lib\aarch64-linux-android\libc++_shared.so" $jni
    }
    if (-not (Test-Path "$jni\librustdesk.so")) {
        throw 'Missing native library. Build the Rust core first.'
    }
    Push-Location flutter
    try {
        & flutter pub get
        if ($LASTEXITCODE) { throw 'Flutter dependencies failed' }
        & flutter build apk --release --target-platform android-arm64 --split-per-abi
        if ($LASTEXITCODE) { throw 'APK build failed' }
    } finally { Pop-Location }
    New-Item -ItemType Directory dist -Force | Out-Null
    $apk = Join-Path $root 'dist\rustdesk-team-arm64.apk'
    Copy-Item 'flutter\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk' $apk
    if ($Install) {
        $adbArgs = @()
        if ($Device) { $adbArgs += @('-s', $Device) }
        & adb @adbArgs install -r $apk
        if ($LASTEXITCODE) { throw 'APK installation failed' }
        & adb @adbArgs shell am start -n 'com.carriez.flutter_hbb.team/com.carriez.flutter_hbb.MainActivity'
        if ($LASTEXITCODE) { throw 'App launch failed' }
    }
    Write-Host "Built $apk"
} finally { Pop-Location }
