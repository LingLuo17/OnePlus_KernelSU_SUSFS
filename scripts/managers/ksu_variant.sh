#!/usr/bin/env bash
# Source with the selected variant to keep both build matrices and Manager in sync.
KSU_VARIANT=$1
KSU_VERSION_BASE=30000
KSU_HOST=https://github.com
KSU_BRANCH=main
MANAGER_WORKFLOW=build-manager.yml
MANAGER_ARTIFACT=manager
MANAGER_ABI=universal
MANAGER_PREFIX=
case "$1" in
  KernelSU)
    KSU_REPO=tiann/KernelSU
    MANAGER_PREFIX=KernelSU_v
    ;;
  KernelSU-Next)
    KSU_REPO=KernelSU-Next/KernelSU-Next
    KSU_BRANCH=dev
    MANAGER_WORKFLOW=build-manager-ci.yml
    MANAGER_PREFIX=KernelSU_Next_v
    ;;
  SukiSU-Nova)
    KSU_HOST=https://git.nya.shirkneko.top:20003
    KSU_REPO=shirkneko/SukiSU
    KSU_VERSION_BASE=30996
    MANAGER_PREFIX=SukiSU_Nova_v
    KSU_BRANCH=builtin
    MANAGER_ABI=arm64-v8a
    ;;
  BakaSU)
    KSU_REPO=Baka-SU/BakaSU
    KSU_VERSION_BASE=30700
    MANAGER_PREFIX=BakaSU_v
    MANAGER_ARTIFACT=Manager-release
    MANAGER_ABI=arm64-v8a
    ;;
  FinaSU)
    KSU_REPO=LyraVoid/FinaSU
    MANAGER_PREFIX=FinaSU_v
    KSU_BRANCH=master
    ;;
  *) echo "::error::Unsupported KernelSU variant: $1" >&2; return 1 ;;
esac
KSU_REPO_URL="$KSU_HOST/$KSU_REPO"

ksu_version() {
  [[ "$1" =~ ^[0-9]+$ ]] || { echo "::error::Invalid commit count for $KSU_VARIANT" >&2; return 1; }
  echo $((KSU_VERSION_BASE + 10#$1))
}
