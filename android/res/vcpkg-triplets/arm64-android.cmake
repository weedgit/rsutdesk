set(VCPKG_TARGET_ARCHITECTURE arm64)
set(VCPKG_CRT_LINKAGE dynamic)
set(VCPKG_LIBRARY_LINKAGE static)
set(VCPKG_CMAKE_SYSTEM_NAME Android)
set(VCPKG_CMAKE_SYSTEM_VERSION 21)
set(VCPKG_MAKE_BUILD_TRIPLET "--host=aarch64-linux-android")
set(VCPKG_CMAKE_CONFIGURE_OPTIONS -DANDROID_ABI=arm64-v8a)
if(CMAKE_HOST_WIN32)
    # AOM otherwise selects a host "as", which is absent on Windows and would
    # target the wrong architecture even if installed.
    file(TO_CMAKE_PATH "$ENV{ANDROID_NDK_HOME}" TEAM_ANDROID_NDK)
    list(APPEND VCPKG_CMAKE_CONFIGURE_OPTIONS
        "-DCMAKE_ASM_COMPILER=${TEAM_ANDROID_NDK}/toolchains/llvm/prebuilt/windows-x86_64/bin/clang.exe"
        "-DCMAKE_ASM_FLAGS=--target=aarch64-linux-android21")
endif()
