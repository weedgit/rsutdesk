param(
    [string]$AndroidSdk = "$env:USERPROFILE\Android\Sdk",
    [string]$NdkVersion = '27.2.12479018',
    [string]$VcpkgRoot = 'C:\vcpkg'
)
$ErrorActionPreference = 'Stop'
$env:ANDROID_NDK_HOME = Join-Path $AndroidSdk "ndk\$NdkVersion"
$env:ANDROID_NDK_ROOT = $env:ANDROID_NDK_HOME
if (-not (Test-Path "$env:ANDROID_NDK_HOME\source.properties")) {
    throw "Install Android NDK $NdkVersion first."
}
& "$VcpkgRoot\vcpkg.exe" install --classic `
    aom:arm64-android libvpx:arm64-android libyuv:arm64-android `
    opus:arm64-android libsodium:arm64-android openssl:arm64-android `
    cpu-features:arm64-android "--overlay-triplets=$PSScriptRoot\res\vcpkg-triplets"
if ($LASTEXITCODE) { throw 'Android native dependency build failed' }
