#!/usr/bin/env bash
set -uo pipefail
echo "::group::ABI CRC check (report only)"

CHECKER="$(dirname "$0")/../check_abi.py"
if [[ ! -f "$CHECKER" ]]; then
  echo "scripts/check_abi.py not found; skipping ABI check"
  echo "::endgroup::"
  exit 0
fi

ENTRY="abi-${OP_MODEL}_${OP_OS_VERSION}"
ABI_STAGE="$(mktemp -d)"
ARGS=(--label "${OP_MODEL}_${OP_OS_VERSION}" --report "$ABI_STAGE/abi-check.txt" --save-candidate "$ABI_STAGE/Module.symvers")

# Image-only builds do not export module symbols. Use the same file for
# the fingerprint and the report, including when a debug build falls back.
for name in Module.symvers vmlinux.symvers; do
  symvers="$COMMON_KERNEL_FOLDER/out/$name"
  [[ -s "$symvers" ]] || continue
  scope=vmlinux
  if [[ "$name" == Module.symvers && "$BUILD_INPUT_DEBUG" == true ]]; then scope=full; fi
  ARGS+=(--candidate-symvers "$symvers" --candidate-scope "$scope")
  echo "CRC fingerprint: $(sha256sum < "$symvers" | cut -c1-16) ($name)"
  break
done

GKI_REF=""
for rel in gki/aarch64/abi.stg android/abi_gki_aarch64.stg android/abi_gki_aarch64.xml; do
  if [ -f "$COMMON_KERNEL_FOLDER/$rel" ]; then
    GKI_REF="$COMMON_KERNEL_FOLDER/$rel"
    break
  fi
done
if [ -n "$GKI_REF" ]; then
  ARGS+=(--gki-raw "$GKI_REF")
  if [ -f "$GKI_REF.allowed_breaks" ]; then
    ARGS+=(--gki-allowed-breaks "$GKI_REF.allowed_breaks")
  fi
  # Check CRCs across the full reference. Lists only scope missing symbols.
  ARGS+=(--gki-changed-scope full)
  for rel in gki/aarch64/symbols/base gki/aarch64/symbols/oplus android/abi_gki_aarch64 android/abi_gki_aarch64_oplus; do
    if [ -f "$COMMON_KERNEL_FOLDER/$rel" ]; then
      ARGS+=(--gki-filter-list "$COMMON_KERNEL_FOLDER/$rel")
    fi
  done
fi

# Missing prev baseline / GKI reference is folded into the
# checker's log summary when ABI changes are found.
PREV_FILE="${BUILD_INPUT_ABI_PREV_SYMVERS_DIR}/${ENTRY}/Module.symvers"
if [ -n "${BUILD_INPUT_ABI_PREV_SYMVERS_DIR}" ] && [ -f "$PREV_FILE" ]; then
  ARGS+=(--prev-symvers "$PREV_FILE")
fi

python3 "$CHECKER" check "${ARGS[@]}" || echo "ABI checker failed for ${ENTRY} (continuing)"

STAGE_FILES=()
[ -f "$ABI_STAGE/Module.symvers" ] && STAGE_FILES+=(Module.symvers)
[ -f "$ABI_STAGE/abi-check.txt" ] && STAGE_FILES+=(abi-check.txt)
if [ ${#STAGE_FILES[@]} -gt 0 ]; then
  tar -czf "$ARTIFACTS_FOLDER/${ENTRY}.tar.gz" -C "$ABI_STAGE" "${STAGE_FILES[@]}"
fi
echo "::endgroup::"
