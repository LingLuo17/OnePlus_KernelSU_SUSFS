#!/usr/bin/env bash
set -euo pipefail
echo "::group::Get kernel version"
cd "$COMMON_KERNEL_FOLDER"

CONFIG_FILES=("build.config.common" "build.config.constants" "bazel/constants.scl")
BRANCH_LINE=""
for f in "${CONFIG_FILES[@]}"; do
  if [ -f "$f" ]; then
    l=$(grep '^[[:space:]]*BRANCH=' "$f" || true)
    if [ -n "$l" ]; then BRANCH_LINE="$l"; break; fi
  fi
done

if [ -z "$BRANCH_LINE" ]; then
  echo "::error::No BRANCH= found in config files"; exit 1
fi

BRANCH_VALUE="${BRANCH_LINE#*=}"
BRANCH_VALUE=$(printf '%s' "$BRANCH_VALUE" | tr -d "\"'")
ANDROID_VERSION="${BRANCH_VALUE%-*}"

if [ -z "$ANDROID_VERSION" ]; then
  echo "::error::Could not parse android version from BRANCH=$BRANCH_VALUE"
  exit 1
fi

# KMI generation (the "8" in the stock release 6.6.30-android15-8-...) ships in
# build.config.common on OnePlusOSS trees (build.config.constants on some branches)
KMI_LINE=""
for f in "${CONFIG_FILES[@]}"; do
  if [ -f "$f" ]; then
    k=$(grep '^[[:space:]]*KMI_GENERATION=' "$f" || true)
    if [ -n "$k" ]; then KMI_LINE="$k"; break; fi
  fi
done
KMI_GENERATION="${KMI_LINE#*=}"
KMI_GENERATION="${KMI_GENERATION//[[:space:]]/}"
if [ -z "$KMI_GENERATION" ]; then
  echo "::warning::KMI_GENERATION not found in build.config.common/build.config.constants; the kernel release will omit the KMI generation"
else
  echo "✅ KMI generation: $KMI_GENERATION"
fi

# Resolve the common-kernel source commit that OnePlus ships for this build
# (the "g<hash>" in the stock release 6.6.30-android15-8-g0261dbe3cf7e-ab...-4k).
# The manifest pins it either as a 40-char commit or as a branch to resolve.
MANIFEST_XML="$CONFIG_FOLDER/manifest.xml"
KPROJ_LINE=""
if [ -f "$MANIFEST_XML" ]; then
  # project element owning a linkfile that lands at kernel_platform/common
  # (closest <project> line above it), else the project whose path IS
  # kernel_platform/common / common
  KPROJ_LINE="$(grep -B3 'dest="kernel_platform/common"' "$MANIFEST_XML" | grep '<project ' | tail -n1 || true)"
  [ -n "$KPROJ_LINE" ] || KPROJ_LINE="$(grep '<project .*path="kernel_platform/common"' "$MANIFEST_XML" | head -n1 || true)"
  [ -n "$KPROJ_LINE" ] || KPROJ_LINE="$(grep '<project .*path="common"' "$MANIFEST_XML" | head -n1 || true)"
fi
KPROJ_NAME="$(printf '%s' "$KPROJ_LINE" | sed -n 's/.*[[:space:]]name="\([^"]*\)".*/\1/p')"
KPROJ_REV="$(printf '%s' "$KPROJ_LINE" | sed -n 's/.*[[:space:]]revision="\([^"]*\)".*/\1/p')"
KPROJ_REMOTE="$(printf '%s' "$KPROJ_LINE" | sed -n 's/.*[[:space:]]remote="\([^"]*\)".*/\1/p')"
KPROJ_FETCH="https://github.com/OnePlusOSS"
if [ -n "$KPROJ_REMOTE" ]; then
  rf="$(grep "name=\"$KPROJ_REMOTE\"" "$MANIFEST_XML" | grep '<remote ' | sed -n 's/.*[[:space:]]fetch="\([^"]*\)".*/\1/p' | head -n1 || true)"
  [ -n "$rf" ] && KPROJ_FETCH="${rf%/}"
fi
KERNEL_SRC_HASH12=""
if [ -n "$KPROJ_NAME" ] && [ -n "$KPROJ_REV" ]; then
  if [[ "$KPROJ_REV" =~ ^[0-9a-f]{40}$ ]]; then
    KERNEL_SRC_HASH12="${KPROJ_REV:0:12}"
  else
    full_sha="$(timeout 60 git ls-remote "${KPROJ_FETCH}/${KPROJ_NAME}.git" "$KPROJ_REV" 2>/dev/null | awk '{print $1}' | head -n1 || true)"
    if [ ${#full_sha} -ge 12 ]; then
      KERNEL_SRC_HASH12="${full_sha:0:12}"
    fi
  fi
  if [ -n "$KERNEL_SRC_HASH12" ]; then
    echo "✅ Kernel source commit: $KERNEL_SRC_HASH12 ($KPROJ_NAME @ $KPROJ_REV)"
  else
    echo "::warning::Could not resolve the common-kernel source commit ($KPROJ_NAME @ $KPROJ_REV); the kernel release will omit the g<hash>-ab<build> segment"
  fi
else
  echo "::warning::Common-kernel project not found in manifest.xml; the kernel release will omit the g<hash>-ab<build> segment"
fi

VERSION=$(grep '^VERSION *=' Makefile | awk '{print $3}')
PATCHLEVEL=$(grep '^PATCHLEVEL *=' Makefile | awk '{print $3}')
SUBLEVEL=$(grep '^SUBLEVEL *=' Makefile | awk '{print $3}')
FULL_VERSION="$VERSION.$PATCHLEVEL.$SUBLEVEL"

# The config stem declares the kernel sub-version it targets (e.g.
# OnePlus-Turbo6X-6.1.157), but most manifests pin a moving OnePlus
# branch, which OnePlus can bump underneath us. Fail loudly instead of
# silently building the newer kernel under the old config name: rename
# the drifted config to the new version, or pin the manifest to the old
# sources if the old variant must stay buildable.
if [[ "$MODEL_FLAT" =~ -([0-9]+\.[0-9]+\.[0-9]+)$ ]] \
   && [ "${BASH_REMATCH[1]}" != "$FULL_VERSION" ]; then
  echo "::error::Config '$MODEL_FLAT' declares kernel ${BASH_REMATCH[1]} but the pinned manifest source is $FULL_VERSION. Update the config name/model to the actual version (and pin the old sources in a separate manifest/config if the old variant must remain buildable)."
  exit 1
fi

cd "$ARTIFACTS_FOLDER"
echo "$ANDROID_VERSION-$FULL_VERSION" > "${OP_MODEL}_${OP_OS_VERSION}.txt"
echo "$OP_OS_VERSION" >> "${OP_MODEL}_${OP_OS_VERSION}.txt"

{
  echo "ANDROID_VER=$ANDROID_VERSION"
  echo "KERNEL_VER=$VERSION.$PATCHLEVEL"
  echo "TKERNEL_VER=$FULL_VERSION"
  echo "KERNEL_FULL_VER=$ANDROID_VERSION-$FULL_VERSION"
  echo "KERNEL_KMI_GENERATION=$KMI_GENERATION"
  echo "KERNEL_SRC_HASH12=$KERNEL_SRC_HASH12"
  if [ "${OP_SUSFS-}" = true ]; then
    echo "SUSFS_KERNEL_BRANCH=gki-$ANDROID_VERSION-$VERSION.$PATCHLEVEL"
  fi
} >> "$GITHUB_ENV"

echo "✅ Detected: $ANDROID_VERSION-$FULL_VERSION"
if [ "${OP_SUSFS-}" = true ]; then
  echo "   SUSFS Branch: gki-$ANDROID_VERSION-$VERSION.$PATCHLEVEL"
fi
echo "::endgroup::"
