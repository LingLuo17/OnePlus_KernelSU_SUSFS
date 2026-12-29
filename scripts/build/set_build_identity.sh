#!/usr/bin/env bash
set -euo pipefail
echo "::group::Set build user/host"

BUILD_USER="OnePlus"
BUILD_HOST="ubuntu-build"

echo "BUILD_USER=$BUILD_USER" >> "$GITHUB_ENV"
echo "BUILD_HOST=$BUILD_HOST" >> "$GITHUB_ENV"

echo ""
echo "✅ Build identity configured:"
echo "   User: $BUILD_USER"
echo "   Host: $BUILD_HOST"
echo "::endgroup::"

echo "::group::Resolve kernel build timestamp"
if [ -n "$CUSTOM_BUILD_TIMESTAMP" ]; then
  # AnyKernel3-style custom build timestamp: normalize spaces -> validate format -> parse -> verify weekday
  CUSTOM_BUILD_TIMESTAMP="$(printf '%s' "$CUSTOM_BUILD_TIMESTAMP" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/[[:space:]][[:space:]]*/ /g')"
  TIME_REGEX='^(Mon|Tue|Wed|Thu|Fri|Sat|Sun) (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) ( ?[1-9]|0[1-9]|[12][0-9]|3[01]) ([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9] UTC [0-9]{4}$'
  if [[ ! "$CUSTOM_BUILD_TIMESTAMP" =~ $TIME_REGEX ]]; then
    echo "::error::build_timestamp must look like 'Tue Dec  1 08:10:00 UTC 2026' (Wkd Mon DD HH:MM:SS UTC YYYY, weekday must match the date). Got: '$CUSTOM_BUILD_TIMESTAMP'"
    exit 1
  fi
  # Parse into a canonical UTC stamp (also rejects impossible dates such as Feb 30)
  NORMALIZED_TS="$(LC_ALL=C TZ=UTC date -u -d "$CUSTOM_BUILD_TIMESTAMP" +'%a %b %e %T UTC %Y' 2>/dev/null || true)"
  if [ -z "$NORMALIZED_TS" ]; then
    echo "::error::build_timestamp is not a valid UTC date/time. Got: '$CUSTOM_BUILD_TIMESTAMP'"
    exit 1
  fi
  # GNU date ignores the weekday in its input, so parse the real weekday separately and compare
  TYPED_WD="${CUSTOM_BUILD_TIMESTAMP%% *}"
  REAL_WD="$(LC_ALL=C TZ=UTC date -u -d "${CUSTOM_BUILD_TIMESTAMP#* }" +%a 2>/dev/null || true)"
  if [ -z "$REAL_WD" ] || [ "$TYPED_WD" != "$REAL_WD" ]; then
    echo "::error::build_timestamp weekday does not match the date. Expected: ${REAL_WD:-unknown} (normalized: $NORMALIZED_TS)"
    exit 1
  fi
  export KBUILD_BUILD_TIMESTAMP="$NORMALIZED_TS"
  echo "📅 Using custom build timestamp: $KBUILD_BUILD_TIMESTAMP"
else
  export KBUILD_BUILD_TIMESTAMP="$(TZ='CST-8' date +'%a %b %d %T UTC %Y')"
  echo "📅 Using current build timestamp (UTC+8): $KBUILD_BUILD_TIMESTAMP"
fi
echo "EFFECTIVE_BUILD_TIMESTAMP=$KBUILD_BUILD_TIMESTAMP" >> "$GITHUB_ENV"
echo "::endgroup::"
