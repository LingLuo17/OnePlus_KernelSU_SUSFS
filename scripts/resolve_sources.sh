#!/usr/bin/env bash
# Resolve once for the whole job. All source URLs are public.
set -euo pipefail
source "$(dirname "$0")/managers/ksu_variant.sh" "$KSU_VARIANT"
source "$(dirname "$0")/build/source_archives.sh"

sha=$(resolve_ref "$KSU_REPO_URL.git" "$KSU_BRANCH")
echo "Manager source $KSU_VARIANT/$KSU_BRANCH at $sha"
{
  echo "ksu_repo_url=$KSU_REPO_URL"
  echo "ksu_resolved_hash=$sha"
} >> "$GITHUB_OUTPUT"

patches=$(resolve_ref https://github.com/WildKernels/kernel_patches.git main)
echo "kernel_patches_resolved_hash=$patches" >> "$GITHUB_OUTPUT"

keys=$(jq -r '[.[] | select(.susfs) | "\(.android_version)-\(.kernel_version)"] | unique[]' matrix.json)
refs='{}'
base_version=""

gitlab_revision() {
  local ref=$1 attempt query blob="" response
  if [[ "$RELEASE_TYPE" != Actions ]]; then
    blob="blobs(paths: [\"kernel_patches/include/linux/susfs.h\"], ref: \"$ref\") { nodes { rawBlob } }"
  fi
  query="{ project(fullPath: \"simonpunk/susfs4ksu\") { repository { ch: commit(ref: \"$ref\") { sha } $blob } } }"
  for attempt in 1 2 3; do
    if response=$(curl -fsS --connect-timeout 10 --max-time 40 -G https://gitlab.com/api/graphql \
          --data-urlencode "query=$query") &&
       jq -ec '.data.project.repository | select(.ch.sha | test("^[0-9a-f]{40}$"))' <<< "$response"; then
      return
    fi
    if (( attempt < 3 )); then sleep 5; fi
  done
  echo "::error::Cannot resolve GitLab revision $ref" >&2
  return 1
}

while read -r key; do
  [[ -n "$key" ]] || continue
  ref=$(susfs_ref "gki-$key")
  if [[ "$key" == android17-6.18 ]]; then
    sha=$(resolve_ref https://github.com/LingLuo17/susfs4ksu.git "$ref")
    if [[ "$RELEASE_TYPE" != Actions ]]; then
      header=$(curl -fsSL --max-time 40 --retry 3 "https://raw.githubusercontent.com/LingLuo17/susfs4ksu/$sha/kernel_patches/include/linux/susfs.h")
    fi
  elif [[ "$ref" =~ ^[0-9a-f]{40}$ && "$RELEASE_TYPE" == Actions ]]; then
    sha=$ref
  else
    revision=$(gitlab_revision "$ref")
    sha=$(jq -r '.ch.sha' <<< "$revision")
    if [[ "$ref" =~ ^[0-9a-f]{40}$ && "$ref" != "$sha" ]]; then
      echo "::error::Resolved revision does not match pin for $key"
      exit 1
    fi
    if [[ "$RELEASE_TYPE" != Actions ]]; then
      header=$(jq -r '.blobs.nodes[0].rawBlob // empty' <<< "$revision")
    fi
  fi
  echo "$key at $sha"
  if [[ "${1:-}" == single ]]; then echo "susfs_sha=$sha" >> "$GITHUB_OUTPUT"; fi
  refs=$(jq -c --arg key "$key" --arg sha "$sha" '.[$key] = $sha' <<< "$refs")
  if [[ "$RELEASE_TYPE" != Actions ]]; then
    version=$(awk -F'"' '/^#define[[:space:]]+SUSFS_VERSION[[:space:]]/ {print $2; exit}' <<< "$header")
    if [[ -z "$version" || "$version" != "${base_version:-$version}" ]]; then
      echo "::error::Missing or inconsistent SUSFS version for $key ($version vs $base_version)"
      exit 1
    fi
    base_version=$version
  fi
done <<< "$keys"

if [[ "$RELEASE_TYPE" != Actions && -z "$base_version" ]]; then
  echo "::error::Missing release version"
  exit 1
fi
echo "susfs_base_version=$base_version" >> "$GITHUB_OUTPUT"
echo "susfs_refs=$refs" >> "$GITHUB_OUTPUT"
