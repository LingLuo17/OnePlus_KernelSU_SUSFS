#!/usr/bin/env bash
# Shared by revision selection, batch prefetch and standalone builds.
resolve_ref() {
  local url=$1 ref=$2 attempt refs sha
  if [[ "$ref" =~ ^[0-9a-f]{40}$ ]]; then
    echo "$ref"
    return
  fi
  for attempt in 1 2 3; do
    if refs=$(timeout 60 git ls-remote --exit-code "$url" "refs/heads/$ref" "refs/tags/$ref^{}" "refs/tags/$ref"); then
      sha=$(awk -v h="refs/heads/$ref" -v p="refs/tags/$ref^{}" '
        $2 == h { head = $1 }
        $2 == p { peeled = $1 }
        { tag = $1 }
        END { print head ? head : (peeled ? peeled : tag) }' <<< "$refs")
      if [[ "$sha" =~ ^[0-9a-f]{40}$ ]]; then
        echo "$sha"
        return
      fi
    fi
    if (( attempt < 3 )); then sleep 5; fi
  done
  echo "::error::Cannot resolve $url ($ref)" >&2
  return 1
}

susfs_ref() {
  local branch="$1" pin="" config
  config="$(dirname "${BASH_SOURCE[0]}")/../custom_commit.sh"
  if bash "$config" enabled; then
    pin=$(bash "$config" get "$branch") || return 1
  fi
  echo "${pin:-${2:-$branch}}"
}

fetch() {
  curl -fsSL --proto '=https' --connect-timeout 30 --max-time 600 \
    --retry 4 --retry-all-errors --retry-delay 5 "$1" -o "$2" && test -s "$2"
}

snapshot() {
  local url="$1" sha="$2" destination="$3" cached_url="${4:-}" actual=""
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "::error::Invalid commit for $destination"; exit 1; }
  if [[ -n "$cached_url" ]] &&
     curl -fsSL --proto '=https' --connect-timeout 10 --max-time 60 --retry 2 \
       "$cached_url" -o source.tar.gz && gzip -t source.tar.gz; then
    actual=$(git get-tar-commit-id < <(gzip -dc source.tar.gz) 2>/dev/null || true)
  fi
  if [[ "$actual" != "$sha" ]]; then
    fetch "$url" source.tar.gz
    actual=$(git get-tar-commit-id < <(gzip -dc source.tar.gz) 2>/dev/null || true)
    if [[ "$actual" != "$sha" ]]; then
      echo "::error::Unexpected archive commit for $destination (expected $sha, got ${actual:-none})"
      return 1
    fi
  fi
  mkdir -p "$destination"
  tar -xzf source.tar.gz --strip-components=1 --no-same-owner -C "$destination"
  printf '%s\n' "$actual" > "$destination/.wild-upstream-sha"
  rm -f source.tar.gz
  echo "Prepared $destination at $sha"
}

kernel_snapshot() {
  snapshot "https://github.com/WildKernels/kernel_patches/archive/$1.tar.gz" "$1" "$2"
}

susfs_snapshot() {
  local key="$1" sha="$2" dest="$3" url
  if [[ "$key" == android17-6.18 ]]; then
    url="https://github.com/LingLuo17/susfs4ksu/archive/$sha.tar.gz"
  else
    url="https://gitlab.com/api/v4/projects/simonpunk%2Fsusfs4ksu/repository/archive.tar.gz?sha=$sha"
  fi
  snapshot "$url" "$sha" "$dest" \
    "https://github.com/$GITHUB_REPOSITORY/releases/download/toolchain-cache/susfs-gki-$key.tar.gz"
  if [[ ! -s "$dest/kernel_patches/50_add_susfs_in_gki-$key.patch" ]]; then
    echo "::error::Missing kernel patch for $key at $sha"
    return 1
  fi
}
