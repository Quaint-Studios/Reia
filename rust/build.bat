@echo off
setlocal enabledelayedexpansion

pushd "%~dp0"
if errorlevel 1 (
    echo Failed to change directory to script location!
    exit /b 1
)

rem Set Defaults
set "BUILD_TYPE=debug"
set "TARGET_DIR=debug"
set "HAS_RELEASE=0"
set "CARGO_ARGS="

rem Parse Arguments
for %%A in (%*) do (
    if /I "%%~A"=="release" (
        set "BUILD_TYPE=release"
        set "TARGET_DIR=release"
        if "!HAS_RELEASE!"=="0" (
            set "HAS_RELEASE=1"
            set "CARGO_ARGS=!CARGO_ARGS! --release"
        )
    ) else if /I "%%~A"=="--release" (
        set "BUILD_TYPE=release"
        set "TARGET_DIR=release"
        if "!HAS_RELEASE!"=="0" (
            set "HAS_RELEASE=1"
            set "CARGO_ARGS=!CARGO_ARGS! --release"
        )
    ) else if /I "%%~A"=="--locked" (
        rem Ignore duplicate --locked since it is always passed
    ) else if not "%%~A"=="" (
        set "CARGO_ARGS=!CARGO_ARGS! %%A"
    )
)

echo ===================================================
echo Building Reia's Rust Backend in !BUILD_TYPE! mode...
echo ===================================================

rem Run Cargo Build
cargo build --locked!CARGO_ARGS!
set "EXIT_CODE=!ERRORLEVEL!"
if !EXIT_CODE! NEQ 0 (
    echo Cargo build failed!
    popd
    exit /b !EXIT_CODE!
)

rem Determine Architecture
set "ARCH_ID=x86_64"
if /I "%PROCESSOR_ARCHITECTURE%"=="ARM64" set "ARCH_ID=arm64"
if /I "%PROCESSOR_ARCHITEW6432%"=="ARM64" set "ARCH_ID=arm64"

set "FINAL_FILENAME=reia_backend.windows.!BUILD_TYPE!.!ARCH_ID!.dll"

rem Setup Output Directory
set "OUT_DIR=..\godot\build\bin"
if not exist "!OUT_DIR!" (
    echo Creating directory: !OUT_DIR!
    mkdir "!OUT_DIR!"
    set "EXIT_CODE=!ERRORLEVEL!"
    if !EXIT_CODE! NEQ 0 (
        echo Failed to create output directory: !OUT_DIR!
        popd
        exit /b !EXIT_CODE!
    )
)

rem Copy and Rename the DLL
echo Copying binary to !OUT_DIR!\!FINAL_FILENAME!...
copy /Y "target\!TARGET_DIR!\reia_backend.dll" "!OUT_DIR!\!FINAL_FILENAME!" >nul
set "EXIT_CODE=!ERRORLEVEL!"
if !EXIT_CODE! NEQ 0 (
    echo Failed to copy DLL! Ensure Godot is not currently locking the file.
    popd
    exit /b !EXIT_CODE!
)

echo Build and deployment complete!
popd
exit /b 0
