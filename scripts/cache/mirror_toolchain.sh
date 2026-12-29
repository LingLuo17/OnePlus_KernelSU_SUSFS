#!/usr/bin/env bash
set -euo pipefail
local_url="https://github.com/$GITHUB_REPOSITORY/releases/download/toolchain-cache/$FILENAME"
upstream="https://github.com/WildKernels/OnePlus_KernelSU_SUSFS/releases/download/toolchain-cache/$FILENAME"
options=(-x16 -s16 -k1M -j4 --file-allocation=none --console-log-level=error --summary-interval=0 --retry-wait=5 --max-tries=10)

# A timeout is not proof that a split archive ends here.
exists() {
  local status
  status=$(curl -sSIL --retry 3 --connect-timeout 10 --max-time 45 -o /dev/null -w '%{http_code}' "$1") || exit 1
  case "$status" in
    200) return 0 ;;
    404) return 1 ;;
    *) echo "::error::HTTP $status checking $1"; exit 1 ;;
  esac
}

# Always refresh moving branches. Avoid all upstream probes on a local hit.
if [[ "$KIND" != susfs ]] && { exists "$local_url" || exists "$local_url.partaa"; }; then
  echo "Already cached $FILENAME"
  exit 0
elif [[ "$KIND" != susfs ]] && exists "$upstream"; then
  aria2c "${options[@]}" -o "$FILENAME" "$upstream"
elif [[ "$KIND" != susfs ]] && exists "$upstream.partaa"; then
  echo "$upstream.partaa" > parts.list
  for suffix in {a..z}{a..z}; do
    [[ "$suffix" != aa ]] || continue
    exists "$upstream.part$suffix" || break
    echo "$upstream.part$suffix" >> parts.list
  done
  aria2c "${options[@]}" --input-file=parts.list
  cat "$FILENAME".part?? > "$FILENAME"
  rm -f -- "$FILENAME".part?? parts.list
else
  aria2c "${options[@]}" -o "$FILENAME" "$SOURCE"
fi

gzip -t "$FILENAME"
if (( $(stat -c%s "$FILENAME") > 2000000000 )); then
  split -b 1500M -a 2 "$FILENAME" "$FILENAME.part"
  parts=("$FILENAME".part??)
  # Readers use .partaa as the ready marker.
  for ((i=${#parts[@]}-1; i>=0; i--)); do
    gh release upload toolchain-cache "${parts[i]}" --clobber --repo "$GITHUB_REPOSITORY"
  done
else
  gh release upload toolchain-cache "$FILENAME" --clobber --repo "$GITHUB_REPOSITORY"
fi
