#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
  install)
    # Install bindgen via cargo (no full rustc needed)
    echo "::group::Install bindgen only (no rustc)"
    curl --proto '=https' --tlsv1.2 --connect-timeout 30 --max-time 300 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain none
    source "$HOME/.cargo/env"

    # Install bindgen CLI only (~50-100MB total)
    timeout 30m cargo install bindgen-cli --version 0.69.5

    BINDGEN=$(command -v bindgen)
    BINDGEN_BIN=$(dirname "$BINDGEN")
    echo "$BINDGEN_BIN" >> $GITHUB_PATH
    echo "BINDGEN=$BINDGEN" >> "$GITHUB_ENV"

    # Verify
    bindgen --version
    echo "::endgroup::"
    ;;
  check)
    # Test Rust & bindgen
    echo "::group::Test Rust & bindgen"
    cd "$COMMON_KERNEL_FOLDER"
    export RUSTTARGET="aarch64-linux-android"
    make V=1 rustavailable
    echo "::endgroup::"
    ;;
  *) echo "Unknown operation: ${1:-}" >&2; exit 2 ;;
esac
