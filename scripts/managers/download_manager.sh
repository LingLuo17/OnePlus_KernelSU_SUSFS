#!/usr/bin/env bash
# Resolve a manager once. Only publish metadata after validating its APK.
set -euo pipefail
VARIANT=$KSU_VARIANT
manager_dir=$(cd "$(dirname "$0")" && pwd)
source "$manager_dir/ksu_variant.sh" "$VARIANT"
REPO="$KSU_REPO"
case "$BUILD_CHANNEL" in
  最新*|测试*|latest*|HEAD*) CHANNEL_KIND=latest ;;
  *) CHANNEL_KIND=release ;;
esac

fetch_release() {
  if [[ "$VARIANT" == SukiSU-Nova ]]; then
    curl -fsS --retry 3 --max-time 30 "$KSU_HOST/api/v1/repos/$REPO/releases$1"
  else
    curl -fsS --retry 3 --max-time 30 -H "Authorization: Bearer $GH_TOKEN" \
      "https://api.github.com/repos/$REPO/releases$1"
  fi
}

pick_release() {
  fetch_release "$1" | python3 "$manager_dir/select_apk.py" release "$CHANNEL_KIND" "$MANAGER_PREFIX" "$MANAGER_ABI"
}

release_manager() {
  local pick query build_sha url name
  if [[ "$CHANNEL_KIND" == latest ]]; then
    pick=$(pick_release /tags/manager-ci)
  else
    query="per_page=40"
    [[ "$VARIANT" != SukiSU-Nova ]] || query="limit=40"
    pick=$(pick_release /latest) || pick=""
    if [[ -z "$pick" ]]; then pick=$(pick_release "?$query"); fi
  fi
  [[ -n "$pick" ]] || { echo "::error::No official manager for $REPO ($CHANNEL_KIND)"; exit 1; }
  IFS=$'\t' read -r MANAGER_BRANCH name url MANAGER_VERSION build_sha <<< "$pick"
  if [[ "$CHANNEL_KIND" == latest ]]; then
    # Forgejo's manager-ci tag can lag behind the actual build.
    MANAGER_HEAD_SHA=$build_sha
    if [[ -z "$MANAGER_HEAD_SHA" ]]; then
      MANAGER_HEAD_SHA=$(git ls-remote --exit-code "$KSU_REPO_URL.git" refs/heads/main | cut -f1)
    fi
  else
    MANAGER_HEAD_SHA=$(git -C KernelSU rev-parse --verify "refs/tags/$MANAGER_BRANCH^{commit}" 2>/dev/null || true)
    if [[ -z "$MANAGER_HEAD_SHA" ]]; then
      MANAGER_HEAD_SHA=$(git ls-remote "$KSU_REPO_URL.git" "refs/tags/$MANAGER_BRANCH" "refs/tags/$MANAGER_BRANCH^{}" |
        awk '/\^\{\}$/ { peeled=$1; next } { tag=$1 } END { print peeled ? peeled : tag }')
    fi
  fi
  [[ "$MANAGER_HEAD_SHA" =~ ^[0-9a-f]{40}$ ]] || { echo "::error::Invalid tag commit for $MANAGER_BRANCH"; exit 1; }
  APK_FILE="manager-artifacts/$name"
  curl -fsSL --retry 3 --max-time 300 -o "$APK_FILE" "$url"
  unzip -tq "$APK_FILE" >/dev/null
  unzip -p "$APK_FILE" AndroidManifest.xml >/dev/null
}

ACTIONS_API="https://api.github.com/repos/$REPO/actions"
actions_json() {
  curl -fsSL --retry 3 --max-time 30 -H "Authorization: Bearer $GH_TOKEN" "$ACTIONS_API/$1"
}

manager_build_succeeded() {
  local run
  run=$(actions_json "runs/$MANAGER_BUILD_ID") || return 1
  jq -e --arg sha "$MANAGER_HEAD_SHA" --arg branch "$MANAGER_BRANCH" --arg workflow "$MANAGER_WORKFLOW" '
    .path == (".github/workflows/" + $workflow) and .head_branch == $branch
    and .head_sha == $sha and (.event == "push" or .event == "workflow_dispatch")
  ' <<< "$run" >/dev/null || return 1

  if jq -e '.conclusion == "success"' <<< "$run" >/dev/null; then
    return 0
  fi
  [[ "$VARIANT" == FinaSU ]] || return 1
  actions_json "runs/$MANAGER_BUILD_ID/jobs?per_page=100" |
    jq -e --arg sha "$MANAGER_HEAD_SHA" '
      any(.jobs[]; .name == "build-manager" and .head_sha == $sha and .conclusion == "success")
    ' >/dev/null
}

download_manager_artifact() {
  local id="$1" archive="manager-artifacts/manager.zip" selection name version
  echo "Checking $MANAGER_BUILD_ID ($MANAGER_BRANCH, $CREATED, ${MANAGER_HEAD_SHA:0:8})"
  curl -fsSL --retry 3 --max-time 300 -H "Authorization: Bearer $GH_TOKEN" \
    -o "$archive" "$ACTIONS_API/artifacts/$id/zip" || return 1
  selection=$(python3 "$manager_dir/select_apk.py" extract "$archive" "$MANAGER_PREFIX" "$MANAGER_ABI") || return 1
  IFS=$'\t' read -r name version <<< "$selection"
  if [[ "$VARIANT" == FinaSU ]]; then
    cert=$(python3 "$manager_dir/../finasu_compat/extract_manager_cert.py" "manager-artifacts/$name") || return 1
  fi
  MANAGER_VERSION=$version
  APK_FILE="manager-artifacts/$name"
  rm -f "$archive"
}

ci_manager() {
  # FinaSU publishes the final manager APK from multiple upstream branches and tags.
  PAGE=1
  while :; do
    DATA=$(actions_json "artifacts?name=$MANAGER_ARTIFACT&per_page=100&page=$PAGE")
    CANDIDATES=$(jq -r --arg name "$MANAGER_ARTIFACT" --arg branch "$KSU_BRANCH" --arg variant "$VARIANT" '
      [.artifacts[]
       | select(.name == $name and .expired == false)
       | select(.workflow_run.head_branch and ($variant == "FinaSU" or .workflow_run.head_branch == $branch))
       | select(.workflow_run.repository_id and .workflow_run.repository_id == .workflow_run.head_repository_id)
       | select(.workflow_run.head_sha // "" | test("^[0-9a-f]{40}$"))]
      | sort_by(.created_at, .id) | reverse[]
      | [.created_at, .workflow_run.id, .workflow_run.head_sha, .workflow_run.head_branch, .id]
      | @tsv' <<< "$DATA")
    while IFS=$'\t' read -r CREATED MANAGER_BUILD_ID MANAGER_HEAD_SHA MANAGER_BRANCH ARTIFACT_ID; do
      [ -n "$ARTIFACT_ID" ] || continue
      manager_build_succeeded || continue
      if download_manager_artifact "$ARTIFACT_ID"; then
        break 2
      fi
    done <<< "$CANDIDATES"
    [ "$(jq '.artifacts | length' <<< "$DATA")" -eq 100 ] || break
    PAGE=$((PAGE + 1))
  done
  [[ -n "$MANAGER_VERSION" ]] || { echo "::error::No matching CI artifact in $REPO"; exit 1; }
}

mkdir -p manager-artifacts
MANAGER_VERSION=""
if [[ "$CHANNEL_KIND" == release || "$VARIANT" == SukiSU-Nova ]]; then
  release_manager
else
  ci_manager
fi

if [[ "$VARIANT" == SukiSU-Nova ]]; then
  source "$manager_dir/resolve_sukisu_version.sh"
  tag=""
  if [[ "$CHANNEL_KIND" == release ]]; then tag=$MANAGER_BRANCH; fi
  metadata=$(sukisu_version "$MANAGER_HEAD_SHA" "$tag")
  REL_COUNT=$(jq -r '.count' <<< "$metadata")
  echo "sukisuVersion=$metadata" >> "$GITHUB_OUTPUT"
else
  REL_COUNT=$(git -C KernelSU rev-list --count "$MANAGER_HEAD_SHA" 2>/dev/null || echo "")
fi
if [ -n "$REL_COUNT" ]; then
  REL_KSU_VERSION=$(ksu_version "$REL_COUNT")
  if [ "$MANAGER_VERSION" != "$REL_KSU_VERSION" ]; then
    echo "::warning::管理器版本 $MANAGER_VERSION 与构建提交对应的 KSU 版本 $REL_KSU_VERSION 不一致"
  fi
fi

if [[ "$VARIANT" == FinaSU ]]; then
  if [[ "$CHANNEL_KIND" == release ]]; then
    cert=$(python3 "$manager_dir/../finasu_compat/extract_manager_cert.py" "$APK_FILE")
  fi
  read -r size hash <<< "$cert"
  [[ -n "$size" && -n "$hash" ]] || { echo "::error::Missing FinaSU manager certificate"; exit 1; }
  echo "managerCertSize=$size" >> "$GITHUB_OUTPUT"
  echo "managerCertHash=$hash" >> "$GITHUB_OUTPUT"
fi
echo "$VARIANT $MANAGER_VERSION ($MANAGER_BRANCH, $MANAGER_HEAD_SHA)"
{
  echo "managerVer=$MANAGER_VERSION"
  echo "ksuCommit=$MANAGER_HEAD_SHA"
  echo "ksuBranch=$MANAGER_BRANCH"
  echo "apk=$APK_FILE"
  if [[ "$CHANNEL_KIND" == release ]]; then echo "channelTag=$MANAGER_BRANCH"; fi
} >> "$GITHUB_OUTPUT"
