#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Set Defaults
BUILD_TYPE="debug"
TARGET_DIR="debug"
HAS_RELEASE=0
CARGO_ARGS=("--locked")

# Parse Arguments
for arg in "$@"; do
    case "$arg" in
        release|--release)
            BUILD_TYPE="release"
            TARGET_DIR="release"
            if [[ "$HAS_RELEASE" -eq 0 ]]; then
                HAS_RELEASE=1
                CARGO_ARGS+=("--release")
            fi
            ;;
        --locked)
            ;;
        *)
            CARGO_ARGS+=("$arg")
            ;;
    esac
done

echo "==================================================="
echo "Building Reia's Rust Backend in $BUILD_TYPE mode..."
echo "==================================================="

# Run Cargo Build
cargo build "${CARGO_ARGS[@]}"

# Determine OS for the correct file extension
OS_NAME=$(uname -s)
ARCH_NAME=$(uname -m)

if [[ "$OS_NAME" == "Linux" ]]; then
    EXT="so"
    OS_ID="linux"
elif [[ "$OS_NAME" == "Darwin" ]]; then
    EXT="dylib"
    OS_ID="macos"
else
    echo "Unsupported OS: $OS_NAME"
    exit 1
fi

if [[ "$ARCH_NAME" == "x86_64" ]]; then
    ARCH_ID="x86_64"
elif [[ "$ARCH_NAME" == "arm64" || "$ARCH_NAME" == "aarch64" ]]; then
    ARCH_ID="arm64"
else
    ARCH_ID="$ARCH_NAME"
fi

# For local macOS testing, pretend the binary is 'universal' so it
# matches the reia.gdextension configuration, allowing Godot to load it.
if [[ "$OS_ID" == "macos" ]]; then
    ARCH_ID="universal"
fi

FINAL_FILENAME="libreia_backend.${OS_ID}.${BUILD_TYPE}.${ARCH_ID}.${EXT}"

# Setup Output Directory
OUT_DIR="../godot/build/bin"
if [ ! -d "$OUT_DIR" ]; then
    echo "Creating directory: $OUT_DIR"
    mkdir -p "$OUT_DIR"
fi

# Copy and Rename the Shared Object
echo "Copying binary to $OUT_DIR/$FINAL_FILENAME..."
cp "target/$TARGET_DIR/libreia_backend.$EXT" "$OUT_DIR/$FINAL_FILENAME"

echo "Build and deployment complete!"
