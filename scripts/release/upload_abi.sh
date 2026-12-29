#!/usr/bin/env bash
set -uo pipefail
shopt -s nullglob
abi_tars=()
for t in ./downloaded-artifacts/abi-*.tar.gz; do
  case "$(basename "$t")" in
    abi-prev-symvers.tar.gz) continue ;;
  esac
  abi_tars+=("$t")
done
if [ ${#abi_tars[@]} -eq 0 ]; then
  echo "No per-device ABI symvers artifacts found; skipping abi-symvers.tar.gz upload"
  exit 0
fi
mkdir -p abi-pack
for t in "${abi_tars[@]}"; do
  entry=$(basename "$t" .tar.gz)
  mkdir -p "abi-pack/$entry"
  tar -xzf "$t" -C "abi-pack/$entry" || echo "Failed to unpack $t"
done
tar -czf abi-symvers.tar.gz -C abi-pack .
echo "Uploading abi-symvers.tar.gz (${#abi_tars[@]} device entries) to ${NEW_TAG:-}..."
gh release upload "$NEW_TAG" abi-symvers.tar.gz
