#!/usr/bin/env bash
set -euo pipefail
echo "::group::Cleanup"
for path in out build kernel/out .repo; do
  sudo rm -rf -- "${GITHUB_WORKSPACE:?}/$path" || true
done
if [[ ${CLEAN_BUILD:-true} != true ]] && command -v ccache >/dev/null 2>&1; then
  echo "📊 ccache statistics after build:"
  ccache -s
fi
echo "💽 Final disk usage:"
df -h /
echo "::endgroup::"
