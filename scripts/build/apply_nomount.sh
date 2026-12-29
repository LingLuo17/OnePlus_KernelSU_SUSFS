#!/usr/bin/env bash
set -euo pipefail
echo "::group::Add NoMount"
cd "$COMMON_KERNEL_FOLDER"
DEFCONFIG="$COMMON_KERNEL_FOLDER/arch/arm64/configs/gki_defconfig"
NOMOUNT_SETUP_URL="https://raw.githubusercontent.com/maxsteeel/nomount/refs/heads/master/kernel/setup.sh"

nomount_cleanup() {
  curl -fsSL --retry 3 --retry-delay 5 --retry-all-errors "$NOMOUNT_SETUP_URL" \
    | bash -s -- --cleanup >/dev/null 2>&1 || true
}

nomount_fail() {
  nomount_cleanup
  echo "::error::$1"
  exit 1
}

echo "Integrating NoMount from the upstream master branch..."
if ! curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors "$NOMOUNT_SETUP_URL" \
  | bash -s -- master; then
  nomount_fail "NoMount integration script failed"
fi

# The setup script vendors fs/nomount and registers it in fs/Kconfig;
# both must be present before CONFIG_NOMOUNT can take effect.
[ -L "fs/nomount" ] || nomount_fail "fs/nomount symlink missing after NoMount setup"
grep -q 'source "fs/nomount/Kconfig"' fs/Kconfig \
  || nomount_fail "fs/Kconfig not registered for NoMount"

# Enable in defconfig (idempotent)
if ! grep -q '^CONFIG_NOMOUNT=y' "$DEFCONFIG"; then
  "$COMMON_KERNEL_FOLDER/scripts/config" --file "$DEFCONFIG" -e NOMOUNT
else
  echo "CONFIG_NOMOUNT=y already present, skipping"
fi

echo "NoMount source commit: $(git -C NoMount rev-parse --short HEAD 2>/dev/null || echo unknown)"
echo "✅ NoMount integrated (CONFIG_NOMOUNT=y)"
echo "::endgroup::"
