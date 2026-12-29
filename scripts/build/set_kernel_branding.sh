#!/usr/bin/env bash
set -euo pipefail
echo "Customize Kernel Branding"
cd "$COMMON_KERNEL_FOLDER"
mkdir -p out
# AnyKernel3-style: drop ALL whitespace from the input
CUSTOM_VERSION_INPUT="$(printf '%s' "$CUSTOM_VERSION_INPUT" | tr -d '[:space:]')"
if [ -n "$CUSTOM_VERSION_INPUT" ]; then
  if [[ "$CUSTOM_VERSION_INPUT" =~ [^A-Za-z0-9._-] ]]; then
    echo "::error::custom_version contains invalid characters. Allowed: letters, digits, ., _, -. Got: '$CUSTOM_VERSION_INPUT'"
    exit 1
  fi
  # Strip a leading "x.y.z" kernel version prefix (uname already starts with the Makefile VERSION)
  CLEAN_VERSION="$(printf '%s' "$CUSTOM_VERSION_INPUT" | sed -E 's/^[0-9]+\.[0-9]+\.[0-9]+//')"
  if [ -z "$CLEAN_VERSION" ]; then
    echo "::error::custom_version is empty after stripping the leading kernel version prefix. Got: '$CUSTOM_VERSION_INPUT'"
    exit 1
  fi
  # Normalize to a single leading '-'
  case "$CLEAN_VERSION" in
    -*) : ;;
    *) CLEAN_VERSION="-${CLEAN_VERSION}" ;;
  esac
  # Non-fatal warning: final uname release would exceed the 64-char kernel limit
  TOTAL_LEN=$(( ${#TKERNEL_VER} + ${#CLEAN_VERSION} ))
  if [ "$TOTAL_LEN" -gt 64 ]; then
    echo "::warning::Final kernel version '${TKERNEL_VER}${CLEAN_VERSION}' is ${TOTAL_LEN} chars (>64) and may be truncated by the kernel."
  fi
  CUSTOM_LOCALVERSION="${CLEAN_VERSION}"
  echo "Custom version name: $CUSTOM_LOCALVERSION"
else
  # Stock-format complete release:
  #   "<X.Y.Z>-android<NN>-<KMI>-g<hash>-ab<build><defconfig tail>"
  # matching the stock OnePlus uname -r layout
  #   6.6.30-android15-8-g0261dbe3cf7e-ab12786384-4k
  # The g<hash> is the pinned common-kernel source commit resolved by the
  # "Get Kernel Version Info" step. The -ab<build> number is OnePlus' CI
  # BUILD_NUMBER (workspace_status_stamp.py appends "-ab$BUILD_NUMBER"),
  # which is not part of the OSS release, so a stable 9-digit number is
  # derived from the source commit instead. The KMI tag keeps AnyKernel3's
  # boot-version check passing (it greps for "X.X.X-androidYY"), and the
  # defconfig tail (gki_defconfig CONFIG_LOCALVERSION, e.g. "-4k") stays
  # at the end like the stock string.
  if [ -n "${KERNEL_KMI_GENERATION:-}" ]; then
    CUSTOM_LOCALVERSION="-${ANDROID_VER}-${KERNEL_KMI_GENERATION}"
  else
    CUSTOM_LOCALVERSION="-${ANDROID_VER}"
    echo "::warning::KMI generation unavailable; falling back to '-${ANDROID_VER}'"
  fi
  if [ -n "${KERNEL_SRC_HASH12:-}" ]; then
    BUILD_NUMBER="$(printf '%09d' "$((0x${KERNEL_SRC_HASH12} % 1000000000))")"
    CUSTOM_LOCALVERSION="${CUSTOM_LOCALVERSION}-g${KERNEL_SRC_HASH12}-ab${BUILD_NUMBER}"
  fi
  DEFCONFIG_LV="$(sed -n 's/^CONFIG_LOCALVERSION="\([^"]*\)"$/\1/p' arch/arm64/configs/gki_defconfig || true)"
  case "$DEFCONFIG_LV" in
    ""|"${CUSTOM_LOCALVERSION}"*) : ;;
    *) CUSTOM_LOCALVERSION="${CUSTOM_LOCALVERSION}${DEFCONFIG_LV}" ;;
  esac
  echo "Custom version name: $CUSTOM_LOCALVERSION (complete stock-format release)"
fi
echo "CUSTOM_LOCALVERSION=$CUSTOM_LOCALVERSION" >> "$GITHUB_ENV"
echo "KERNEL_RELEASE=${TKERNEL_VER}${CUSTOM_LOCALVERSION}" >> "$GITHUB_ENV"
