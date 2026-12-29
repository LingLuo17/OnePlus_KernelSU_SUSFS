#!/usr/bin/env bash
set -euo pipefail

case "$KSU_VARIANT" in
  KernelSU|KernelSU-Next) source "$(dirname "$0")/ksu_variant.sh" "$KSU_VARIANT" ;;
  *) echo "::error::Unsupported official variant: $KSU_VARIANT"; exit 1 ;;
esac

if [[ "$OP_SUSFS" != true ]]; then
  echo "::error::$KSU_VARIANT AK3 builds require SUSFS"
  exit 1
fi
if [[ ! "$MANAGER_KSU_COMMIT" =~ ^[0-9a-f]{40}$ || ! "$OFFICIAL_MANAGER_VERSION" =~ ^[0-9]+$ ]]; then
  echo "::error::Missing $KSU_VARIANT manager commit or version"
  exit 1
fi

# Upstream Kbuild derives the driver version from the full commit history.
git clone --filter=blob:none --no-checkout --branch "$KSU_BRANCH" "$KSU_REPO_URL.git" "$KSU_FOLDER"
git -C "$KSU_FOLDER" sparse-checkout set kernel uapi
if ! git -C "$KSU_FOLDER" cat-file -e "$MANAGER_KSU_COMMIT^{commit}"; then
  git -C "$KSU_FOLDER" fetch origin "$MANAGER_KSU_COMMIT"
fi
git -C "$KSU_FOLDER" checkout --detach "$MANAGER_KSU_COMMIT"
sha=$(git -C "$KSU_FOLDER" rev-parse HEAD)
commits=$(git -C "$KSU_FOLDER" rev-list --count HEAD)
version=$(ksu_version "$commits")

if [[ "$sha" != "$MANAGER_KSU_COMMIT" ]]; then
  echo "::error::$KSU_VARIANT source differs from the selected manager commit"
  exit 1
fi
if [[ "$version" != "$OFFICIAL_MANAGER_VERSION" ]]; then
  echo "::error::$KSU_VARIANT source version $version differs from manager version $OFFICIAL_MANAGER_VERSION"
  exit 1
fi

drivers="$COMMON_KERNEL_FOLDER/drivers"
ln -sfnT "$(realpath --relative-to="$drivers" "$KSU_FOLDER/kernel")" "$drivers/kernelsu"
if ! grep -q 'obj-.*CONFIG_KSU.*kernelsu/' "$drivers/Makefile"; then
  printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$drivers/Makefile"
fi
if ! grep -qF 'source "drivers/kernelsu/Kconfig"' "$drivers/Kconfig"; then
  printf '\nsource "drivers/kernelsu/Kconfig"\n' >> "$drivers/Kconfig"
fi

"$COMMON_KERNEL_FOLDER/scripts/config" --file "$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig" -e KSU
printf '%s\n' "$KSU_VARIANT" "$version" >> "$ARTIFACTS_FOLDER/${OP_MODEL}_${OP_OS_VERSION}.txt"
{
  echo "KSU_COMMIT_SHA=$sha"
  echo "KSU_COMMIT_DATE=$(git -C "$KSU_FOLDER" log -1 --format=%cd --date=format:'%Y-%m-%d %H:%M:%S %z')"
  echo "KSUVER=$version"
} >> "$GITHUB_ENV"
echo "$KSU_VARIANT $version (${sha:0:8})"
