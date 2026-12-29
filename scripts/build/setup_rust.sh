#!/usr/bin/env bash
# Check or Detect Rust & bindgen
set -euo pipefail
echo "::group::Detect Rust & bindgen"
RUSTC_FOUND=false
BINDGEN_FOUND=false

if [ -z "$OP_RUST_COMPILER" ]; then
  for base in "$KERNEL_PLATFORM_FOLDER/prebuilts" "$KERNEL_PLATFORM_FOLDER/prebuilts-master"; do
    [ -d "$base/rust/linux-x86" ] || continue
    latest=$(ls -d "$base/rust/linux-x86/1."* 2>/dev/null | sort -V | head -n1 || true)
    if [ -n "$latest" ] && [ -x "$latest/bin/rustc" ]; then
      RUSTC_BIN="$latest/bin"
      RUSTC_FOUND=true
      break
    fi
  done
else
  if [ -x "$CONFIG_FOLDER/$OP_RUST_COMPILER/rustc" ]; then
    RUSTC_BIN="$CONFIG_FOLDER/$OP_RUST_COMPILER"
    RUSTC_FOUND=true
  fi
fi

if [ -z "$OP_BINDGEN" ]; then
  for base in "$KERNEL_PLATFORM_FOLDER/prebuilts" "$KERNEL_PLATFORM_FOLDER/prebuilts-master"; do
    [ -d "$base/clang-tools/linux-x86" ] || continue
    if [ -x "$base/clang-tools/linux-x86/bin/bindgen" ]; then
      BINDGEN_BIN="$base/clang-tools/linux-x86/bin"
      BINDGEN_FOUND=true
      chmod +x "$base/clang-tools/linux-x86/bin/bindgen"
      break
    fi
  done
else
  if [ -x "$CONFIG_FOLDER/$OP_BINDGEN/bindgen" ]; then
    BINDGEN_BIN="$CONFIG_FOLDER/$OP_BINDGEN"
    BINDGEN_FOUND=true
    chmod +x "$CONFIG_FOLDER/$OP_BINDGEN/bindgen"
  fi
fi

[ "$RUSTC_FOUND" = true ] || { echo "::error::No RUST toolchain found"; exit 1; }
[ "$BINDGEN_FOUND" = true ] || { echo "::warning::No bindgen found"; }

echo "RUSTC_BIN_PATH=$RUSTC_BIN" >> "$GITHUB_ENV"
RUSTC_VERSION="$("$RUSTC_BIN/rustc" --version | head -n1)"
echo "RUSTC_VERSION=$RUSTC_VERSION" >> "$GITHUB_ENV"
echo "RUSTC=$RUSTC_BIN/rustc" >> "$GITHUB_ENV"
echo "$RUSTC_BIN" >> $GITHUB_PATH
echo "✅ Detected RUSTC: $RUSTC_VERSION"

if [ "$BINDGEN_FOUND" = true ]; then
  echo "BINDGEN_BIN_PATH=$BINDGEN_BIN" >> "$GITHUB_ENV"
  BINDGEN_VERSION="$("$BINDGEN_BIN/bindgen" --version | head -n1)"
  echo "BINDGEN_VERSION=$BINDGEN_VERSION" >> "$GITHUB_ENV"
  echo "$BINDGEN_BIN" >> $GITHUB_PATH
  echo "BINDGEN=$BINDGEN_BIN/bindgen" >> "$GITHUB_ENV"
  echo "✅ Detected BINDGEN: $BINDGEN_VERSION"
fi

echo "::endgroup::"
