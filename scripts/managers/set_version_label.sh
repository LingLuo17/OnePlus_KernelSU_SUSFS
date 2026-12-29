#!/usr/bin/env bash
# Set the same display suffix on each supported upstream version format.
set -euo pipefail
repo=${1:-KernelSU}
mode=${2:-auto}
file=kernel/Kbuild
if [[ "$mode" == auto ]]; then
  if grep -qF 'BakaSU' "$repo/$file"; then mode=bakasu; else mode=sukisu; fi
fi
case "$mode" in
  bakasu)
    sed -i 's/^REPO_NAME := BakaSU$/REPO_NAME := LingLuo/' "$repo/$file"
    grep -qFx 'REPO_NAME := LingLuo' "$repo/$file" ;;
  finasu)
    sed -i 's/@$(KSU_VERSION_BRANCH)/@LingLuo/' "$repo/$file"
    grep -qF '@LingLuo' "$repo/$file" ;;
  sukisu)
    file=kernel/kbuild-config/version.mk
    [[ "$SUKISU_MAIN_COMMIT_COUNT" =~ ^[0-9]+$ && "$SUKISU_RELEASE_TAG" =~ ^[0-9A-Za-z._+-]+$ ]] || exit 1
    # Supply the resolved version once so Kbuild needs no network access.
    sed -i 's/@$(call git_branch)/@LingLuo/; /fetch --unshallow/d' "$repo/$file"
    sed -i -E \
      -e "s#^RELEASE_COMMITS[[:space:]]*:=.*#RELEASE_COMMITS := $SUKISU_MAIN_COMMIT_COUNT#" \
      -e "s#^KSU_RELEASE_VER[[:space:]]*:=.*#KSU_RELEASE_VER := $SUKISU_RELEASE_TAG#" "$repo/$file"
    grep -qFx "RELEASE_COMMITS := $SUKISU_MAIN_COMMIT_COUNT" "$repo/$file"
    grep -qFx "KSU_RELEASE_VER := $SUKISU_RELEASE_TAG" "$repo/$file"
    grep -qF '@LingLuo' "$repo/$file" ;;
  *) echo "Unknown version format: $mode" >&2; exit 1 ;;
esac
git -C "$repo" update-index --skip-worktree "$file" 2>/dev/null || true
