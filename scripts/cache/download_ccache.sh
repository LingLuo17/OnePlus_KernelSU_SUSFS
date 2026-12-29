#!/usr/bin/env bash
set -uo pipefail
echo "::group::Download ccache"
url="https://raw.githubusercontent.com/WildKernels/kernel_patches/refs/heads/main/ccache/ccache-x86-64"
ok=0
for attempt in 1 2 3 4 5 6; do
  if curl -LfsS --connect-timeout 30 --max-time 120 -H "User-Agent: Mozilla/5.0" "$url" -o ccache && [ -s ccache ]; then
    ok=1; break
  fi
  echo "attempt $attempt failed (GitHub raw 504/throttle); backing off..."
  sleep $(( attempt * 5 + RANDOM % 6 ))
done
if [ "$ok" = 1 ]; then
  echo "✅ downloaded ccache once for all matrix jobs"
else
  echo "::warning::custom ccache download failed; matrix jobs will fall back to the apt ccache"
  rm -f ccache
fi
echo "::endgroup::"
