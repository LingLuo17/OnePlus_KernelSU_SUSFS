#!/usr/bin/env bash
# Keep the upstream ZIP intact, including hidden files and Unix permissions.
set -euo pipefail
case "$1" in
  susfs)   repo=sidex15/susfs4ksu-module; id=susfs4ksu; pattern='^ksu_module_susfs.*\.zip$' ;;
  nomount) repo=maxsteeel/nomount; id=nomount; pattern='^nomount.*\.zip$' ;;
  *) echo "::error::Unknown module $1"; exit 1 ;;
esac
release=$(curl -fsS --max-time 30 --retry 3 --retry-all-errors \
  -H "Authorization: Bearer $GH_TOKEN" "https://api.github.com/repos/$repo/releases/latest")
tag=$(jq -er '.tag_name | select(test("^[A-Za-z0-9._+-]+$"))' <<< "$release")
url=$(jq -er --arg pattern "$pattern" 'first(.assets[] | select(.name | test($pattern; "i")) | .browser_download_url)' <<< "$release")
name="$1-$tag.zip"
curl -fsSL --proto '=https' --max-time 180 --retry 3 -o "$name" "$url"
if ! unzip -tq "$name" || ! unzip -p "$name" module.prop | tr -d '\r' | grep -Fx "id=$id" >/dev/null; then
  echo "::error::Invalid $name or missing module.prop at the archive root"
  exit 1
fi
printf 'version=%s\nfile=%s\n' "$tag" "$name" >> "$GITHUB_OUTPUT"
