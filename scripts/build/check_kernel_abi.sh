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

CANDIDATE_SCOPE="vmlinux"
if [ "${BUILD_INPUT_DEBUG}" = "true" ]; then
  CANDIDATE_SCOPE="full"
fi
if [ -s "$COMMON_KERNEL_FOLDER/out/Module.symvers" ]; then
  ARGS+=(--candidate-symvers "$COMMON_KERNEL_FOLDER/out/Module.symvers")
elif [ -s "$COMMON_KERNEL_FOLDER/out/vmlinux.symvers" ]; then
  ARGS+=(--candidate-symvers "$COMMON_KERNEL_FOLDER/out/vmlinux.symvers")
fi
ARGS+=(--candidate-scope "$CANDIDATE_SCOPE")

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
  # Vendor-generated android/abi_gki_aarch64.* describes this exact
  # vendor build -> CRC-changed vs full ref. Generic
  # gki/aarch64/abi.stg is the AOSP GKI ABI: some QCOM common trees
  # preserve those CRCs (full-ref check is clean there), but MTK
  # BSP trees and the sm8975/android17 tree do not follow generic
  # CRCs (OP-ACE-6-ULTRA/mt6993: 6316 changed vs full ref, 358
  # within base+oplus incl. module_layout; OP16/sm8975: 5775 vs
  # full ref, 306 within base+oplus incl. module_layout, 0 missing)
  # -> skip GKI CRC-changed for those generic refs;
  # previous-release comparison remains.
  GKI_CHANGED_SCOPE="full"
  if [[ "$GKI_REF" != */android/abi_gki_aarch64.* && ( "$OP_BRANCH" == wild/mt* || "$OP_BRANCH" == "wild/sm8975" ) ]]; then
    GKI_CHANGED_SCOPE="none"
  fi
  ARGS+=(--gki-changed-scope "$GKI_CHANGED_SCOPE")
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
