#!/usr/bin/env bash
# One worker per five-field project record from kernel_manifest.py.
set -euo pipefail

available() {
  local status
  status=$(timeout 150 curl -sSIL --retry 2 --connect-timeout 10 --max-time 45 -o /dev/null -w '%{http_code}' "$1") || return 2
  case $status in
    200) return 0 ;;
    404) return 1 ;;
    *) echo "HTTP $status checking $1" >&2; return 2 ;;
  esac
}

# A failed probe must never truncate the list of split archives.
lookup_cache() {
  local base="https://github.com/$GITHUB_REPOSITORY/releases/download/toolchain-cache/$1" suffix
  if available "$base"; then
    urls=("$base")
    return 0
  elif (( $? != 1 )); then
    return 1
  fi
  for suffix in {a..z}{a..z}; do
    if available "$base.part$suffix"; then
      urls+=("$base.part$suffix")
    elif (( $? == 1 )); then
      break
    else
      return 1
    fi
  done
  return 0
}

download() {
  local name=$1 origin=$2 tmp=$3 connections=16 i
  local -a options=(-k1M -j4 -d "$tmp" --retry-wait=5 --max-tries=10 --file-allocation=none --user-agent=Mozilla/5.0)
  if (( ${#urls[@]} == 0 )); then
    urls=("$origin")
    connections=1
    if [[ $origin == *git.codelinaro.org* ]]; then options+=("--header=Referer: https://git.codelinaro.org/"); fi
  fi
  if [[ $name == kernel_platform/prebuilts/build-tools && ${#urls[@]} == 1 ]]; then
    # This mirror rejects aria2 on some runners.
    timeout 2700 curl -fLsS --retry 5 --retry-all-errors --connect-timeout 30 --max-time 600 -o "$tmp/archive-000" "${urls[0]}"
    return
  fi
  options+=(-x "$connections" -s "$connections")
  if [[ ${DEBUG:-false} != true ]]; then options+=(--console-log-level=error --summary-interval=0); fi
  if (( ${#urls[@]} == 1 )); then
    options+=(-o archive-000 "${urls[0]}")
  else
    for i in "${!urls[@]}"; do
      printf '%s\n  out=archive-%03d\n' "${urls[i]}" "$i"
    done > "$tmp/parts.urls" || return 1
    options+=(-i "$tmp/parts.urls")
  fi
  timeout 2700 aria2c "${options[@]}"
}

extract() {
  local dest=$1 strip=$2 tmp=$3 decompressor=gzip
  local -a parts=("$tmp"/archive-???) args=(-x --no-same-owner --record-size=1M -C "$dest")
  if command -v pigz >/dev/null 2>&1; then decompressor="pigz -p $(nproc) -b 256"; fi
  if [[ $strip == strip ]]; then args+=(--strip-components=1); fi
  if (( ${#parts[@]} != ${#urls[@]} )); then return 1; fi
  if (( ${#parts[@]} == 1 )); then
    timeout 900 tar -I "$decompressor" "${args[@]}" -f "${parts[0]}"
  else
    cat "${parts[@]}" | timeout 900 tar -I "$decompressor" "${args[@]}" -f -
  fi
}

sync_project() {
  local work=$1 name=$2 dest=$3 origin=$4 cache=$5 strip=$6 attempt tmp
  local -a urls=()
  mkdir -p -- "$dest"
  if [[ -n $cache ]]; then
    # Limit concurrent toolchain downloads and peak disk use.
    exec 9>"$work/toolchain.lock"
    flock 9
  fi
  for attempt in 1 2 3; do
    urls=()
    if [[ $attempt == 1 && -n $cache ]]; then lookup_cache "$cache" || urls=(); fi
    tmp=$(mktemp -d "$work/archive.XXXXXXXX")
    echo "Sync $name -> $dest (attempt $attempt)"
    if download "$name" "$origin" "$tmp" && extract "$dest" "$strip" "$tmp"; then
      rm -rf -- "$tmp"
      echo "Synced $name in ${SECONDS}s"
      return 0
    fi
    rm -rf -- "$tmp"
    if (( attempt < 3 )); then sleep "$(( (2 + RANDOM % 5) * attempt ))"; fi
  done
  echo "::error::Failed to sync $name" >&2
  return 1
}

install_links() {
  local type src dest
  while IFS= read -r -d '' type && IFS= read -r -d '' src && IFS= read -r -d '' dest; do
    mkdir -p -- "$(dirname "$dest")"
    case $type in
      linkfile) ln -sfT -- "$src" "$dest" ;;
      copyfile) cp -p -- "$src" "$dest" ;;
    esac
  done < "$1"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  if [[ ${1:-} == project ]]; then
    shift
    sync_project "$@"
  else
    # Runner tmpfs can be smaller than a single toolchain archive.
    work=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/kernel-sync.XXXXXXXX")
    trap 'rm -rf -- "$work"' EXIT
    python3 "$(dirname "$0")/../kernel_manifest.py" --plan "$work"
    xargs -0 -r -n 5 -P "$(( 4 * $(nproc) ))" bash "$0" project "$work" < "$work/projects"
    install_links "$work/links"
  fi
fi
