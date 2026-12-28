<div align="center">

# OnePlus KernelSU SUSFS

**Automated OnePlus Kernel Builds | KernelSU / KernelSU-Next / SukiSU-Nova / BakaSU / FinaSU + SUSFS Integration**

[![Release](https://img.shields.io/github/v/release/LingLuo17/OnePlus_KernelSU_SUSFS?label=Release&style=flat-square&logo=github&logoColor=white&color=2ea44f)](https://github.com/LingLuo17/OnePlus_KernelSU_SUSFS/releases)
[![Coolapk](https://img.shields.io/badge/Follow-Coolapk-3DDC84?style=flat-square&logo=android&logoColor=white)](http://www.coolapk.com/u/38407386)
[![QQ Group](https://img.shields.io/badge/QQ-Group-12B7F5?style=flat-square&logo=qq&logoColor=white)](https://qm.qq.com/q/PZIFvlcbqU)
[![Telegram LingLuokernel](https://img.shields.io/badge/Telegram-LingLuokernel-0088CC?style=flat&logo=telegram&logoColor=26A5E4)](https://t.me/LingLuokernel)

**English** | [简体中文](#chinese)

</div>

## 📖 Introduction

This repository builds **OnePlus device kernels** with GitHub Actions, integrating KernelSU / KernelSU-Next / SukiSU-Nova / BakaSU / FinaSU and the SUSFS kernel-level hiding solution, plus practical patches such as BBG and network enhancements.

- The build workflows are adapted from [WildKernels/OnePlus_KernelSU_SUSFS](https://github.com/WildKernels/OnePlus_KernelSU_SUSFS)
- Supported devices: OnePlus devices running **ColorOS15 / ColorOS16 / ColorOS17**, covering GKI `5.10 / 5.15 / 6.1 / 6.6 / 6.12 / 6.18`
- Flashing rule: ***It can be flashed as long as the kernel version matches.***
- All the Kernels are built on <a href="https://github.com/OnePlusOSS/">OnePlus Official Source</a> and are expected to work only on Stock roms!!!.

## 📦 Supported Workflows

| Workflow | Purpose | Notes |
|:---|:---|:---|
| `build-kernel-release.yml` | Batch build & optional release | Select `ColorOS15+16+17` / `ColorOS16+17` / `ColorOS15+16` / `ColorOS15` / `ColorOS16` / `ColorOS17` or a GKI filter |
| `oneplus-custom.yml` | Custom single-device build | 159 device versions, custom kernel version name & build time |

## ✨ Features

| Feature | Description |
|:---|:---|
| 🔐 KernelSU Variants | Supports KernelSU / KernelSU-Next / SukiSU-Nova / BakaSU / FinaSU variants, selectable at build time |
| 🔀 Build Manager Channel | Choose the stable or test version of the manager to build AK3. |
| 🙈 SUSFS | Kernel-level hiding working with KSU to complete environment spoofing |
| 🔔 Re-Kernel | Optional Re-Kernel driver integration |
| 🧷 NoMount | Optional NoMount VFS path-redirection metamodule; the matching companion module must be flashed separately |
| 🛡️ BBG (Baseband Guard) | Optional LSM-based protection for critical device partitions; abl/efisp whitelist for exploit devices |
| 🛠️ HMBIRD SCX | Scheduler extensions for SM8750/MT6991 devices |
| 🌐 Network Enhancement | Optional BBRv1 / BBRv3 congestion control, CAKE & PIE qdisc, IPSet + IPv6 NAT, TTL target support |
| ✅ LTO | Link Time Optimisation enabled |
| 🧠 MLGO | Optional Machine Learning-Guided Optimization (MLGO) for better kernel images |
| 🚀 Optimisation Patches | Memory, I/O, CPU scheduler, network and other general tunings |
| ⚡ TMPFS XATTR / POSIX ACL | Extended TMPFS support for meta modules and Mountify |
| </> Unicode Bypass Fix | Prevent path traversal and other detections using non-printable Unicode codepoints |
| 🐳 Droidspaces & NTSync | Optional container support with NTSync kernel compatibility |
| 🔌 Faster SDP charging | Allow 900mA instead of 500mA for (SDP) USB data ports. (Host data port must support 900mA [USB 3.0 ports]) |
| ♆♆ USB-ADB Gating | Control adb state based on USB connection state |
| 🧭 ADIOS I/O Scheduler | Adaptive I/O scheduler for lower latency under storage load (default elevator; not available on 6.1.57/6.1.75 kernels) |

## 🚀 Usage

1. **Fork this repository** (or use it directly).
2. Go to the **Actions** page and choose a workflow for your kernel version:
   - `Build and Release OnePlus Kernels` — batch build by Android version or GKI filter.
   - `OnePlus Custom Kernel Build` — build one selected device and kernel sub-version.
3. Click **Run workflow** and fill in the parameters as needed:
   - Batch build options: `release_type` / `op_model`
   - Single-device options: `op_model_c15` / `op_model_c16` / `op_model_c17` / `custom_version` / `build_timestamp`
   - `ksu_variant`: KernelSU variant (KernelSU / KernelSU-Next / SukiSU-Nova / BakaSU / FinaSU)
   - `build_channel`: Manager channel
     - `正式 (Release)` builds AK3 with the stable manager.
     - `最新 (HEAD)` builds AK3 with the test manager.
     - The run summary shows the channel and manager version, and the logs include the corresponding commits.
   - Feature toggles: `enable_bbg` / `enable_network_enhancement` / `use_rekernel` / `use_nomount` / `enable_droidspaces_ntsync` / `mlgo` / `clean_build`, etc. SUSFS is enabled for all listed devices; KernelSU and KernelSU-Next use SUSFS inline hooks and the same source commit as the selected manager.
4. After the build finishes, download the artifacts from the run page:
   - `*-AnyKernel3.zip` — flashable ZIP (recommended via custom Recovery or the KSU Manager)
   - Manager APK, SUSFS module, and optional NoMount module artifacts

> 💡 Artifacts are uploaded as Actions artifacts and are not published as releases automatically. Batch builds create a release only when `release_type` is `Pre-Release` or `Release`. Build logs (`*-Build-Logs`) are always uploaded, and patch rejects (`*-Rejects`) are uploaded when conflicts occur.

## 🔧 Custom Commit Configuration

The [`configs/config`](configs/config) configuration file lets you pin SUSFS to a specific commit.

**What is a commit?**

A commit is a hash string representing the state of a repository at a specific point in time. For example, setting a specific commit hash for `gki-android14-6.1` builds the SUSFS version for that kernel branch from that commit.

**Why pin a commit?**

- Roll back SUSFS to a stable version when upstream updates introduce bugs or compatibility issues
- Manually specify a compatible SUSFS version when the latest upstream branch fails to build

**How to get a commit hash?**

- Android 17 / 6.18: [LingLuo17/susfs4ksu](https://github.com/LingLuo17/susfs4ksu/commits/gki-android17-6.18/) (`gki-android17-6.18`)
- Other kernels: [simonpunk/susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu) (select the matching GKI branch, then open Commits)

## 🙏 Acknowledgments

- [WildKernels/OnePlus_KernelSU_SUSFS](https://github.com/WildKernels/OnePlus_KernelSU_SUSFS) & [WildKernels/kernel_patches](https://github.com/WildKernels/kernel_patches)
- [KernelSU](https://github.com/tiann/KernelSU) / [KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next) / [SukiSU-Nova](https://git.nya.shirkneko.top:20003/shirkneko/SukiSU) / [BakaSU](https://github.com/Baka-SU/BakaSU) / [FinaSU](https://github.com/LyraVoid/FinaSU)
- [SUSFS](https://gitlab.com/simonpunk/susfs4ksu)
- [AnyKernel3](https://github.com/osm0sis/AnyKernel3)
- [Baseband Guard](https://github.com/vc-teahouse/Baseband-guard)
- [Re-Kernel](https://github.com/Sakion-Team/Re-Kernel)
- [NoMount](https://github.com/maxsteeel/nomount)
- [Droidspaces](https://github.com/ravindu644/Droidspaces-OSS)
- [ADIOS](https://github.com/firelzrd/adios)
- [ZyCromerZ/Clang](https://github.com/ZyCromerZ/Clang) (build compiler)
- [OnePlusOSS](https://github.com/OnePlusOSS) (kernel sources) & [CodeLinaro](https://git.codelinaro.org/) (prebuilt toolchains)

<div align="center">

## ⚠️ Disclaimer

</div>

- Flashing this kernel will not void your warranty, but there is always a risk of bricking your device. Please make sure to:
- 💾 Back up your data
- 🧠 Understand the risks before proceeding

- Please make sure to back up the original boot image of your system in advance.

- If flashing this kernel causes your device to enter an infinite boot loop or fail to boot, enter BootLoader and flash the original boot image back.

- I take no responsibility for any issues caused by flashing this kernel.

<div align="center">

# **🚨 Proceed at your own risk!**

</div>

---

<div align="center">

<a id="chinese"></a>

# OnePlus KernelSU SUSFS

**自动化构建一加内核 | 集成 KernelSU / KernelSU-Next / SukiSU-Nova / BakaSU / FinaSU + SUSFS**

[English](#oneplus-kernelsu-susfs) | **简体中文**

</div>

## 📖 简介

本仓库通过 GitHub Actions 自动编译 **一加设备内核**，集成 KernelSU / KernelSU-Next / SukiSU-Nova / BakaSU / FinaSU 与 SUSFS 内核级隐藏方案，并附带 BBG 基带保护、网络增强等实用补丁。

- 构建工作流修改自 [WildKernels/OnePlus_KernelSU_SUSFS](https://github.com/WildKernels/OnePlus_KernelSU_SUSFS)
- 支持设备：运行 **ColorOS15 / ColorOS16 / ColorOS17** 的一加设备，覆盖 GKI `5.10 / 5.15 / 6.1 / 6.6 / 6.12 / 6.18`
- 刷入规则：***只要内核版本匹配即可刷入***
- 所有内核均基于 <a href="https://github.com/OnePlusOSS/">OnePlus 官方源码</a> 构建，并且仅预期适用于官方原厂 ROM！！！

## 📦 可用工作流

| 工作流 | 用途 | 说明 |
|:---|:---|:---|
| `build-kernel-release.yml` | 批量构建 & 可选发布 | 选择 `ColorOS15+16+17` / `ColorOS16+17` / `ColorOS15+16` / `ColorOS15` / `ColorOS16` / `ColorOS17` 或 GKI 过滤 |
| `oneplus-custom.yml` | 自定义单设备构建 | 159 个设备版本、自定义内核版本名与构建时间 |

## ✨ 功能特性

| 特性 | 说明 |
|:---|:---|
| 🔐 KernelSU 变体 | 支持 KernelSU / KernelSU-Next / SukiSU-Nova / BakaSU / FinaSU 变体，构建时按需选择 |
| 🔀 构建管理器通道 | 可选使用正式版或测试版的管理器来构建 AK3。 |
| 🙈 SUSFS | 内核级隐藏，配合 KSU 完成环境伪装 |
| 🔔 Re-Kernel | 可选集成 Re-Kernel 驱动 |
| 🧷 NoMount | 可选 NoMount VFS 路径重定向挂载元模块；需单独刷入配套模块 |
| 🛡️ BBG 基带保护 | 可选基于 LSM 保护关键设备分区；efisp 漏洞设备可加入 abl/efisp 白名单 |
| 🛠️ HMBIRD SCX | 适用于 SM8750/MT6991 设备的调度扩展 |
| 🌐 网络增强 | 可选 BBRv1 / BBRv3 拥塞控制、CAKE 与 PIE qdisc、IPSet + IPv6 NAT、TTL 目标支持 |
| ✅ LTO | 启用链接时优化 |
| 🧠 MLGO | 可选机器学习引导优化（MLGO），生成更优的内核镜像 |
| 🚀 优化补丁 | 内存、输入输出、CPU 调度器、网络及其他通用调优 |
| ⚡ TMPFS XATTR / POSIX ACL | 扩展 TMPFS 支持，用于元模块与 Mountify |
| </> Unicode 绕过修复 | 防止使用不可打印的 Unicode 码点进行路径穿越及其他检测 |
| 🐳 Droidspaces & NTSync | 可选容器支持及 NTSync 内核兼容补丁 |
| 🔌 Faster SDP charging | 允许 (SDP) USB 数据口使用 900 mA 而非 500 mA（主机数据口需支持 900 mA [USB 3.0 端口]） |
| ♆♆ USB-ADB Gating | 根据 USB 连接状态控制 adb 开关 |
| 🧭 ADIOS I/O 调度器 | 自适应 I/O 调度器，可降低高存储负载下的 I/O 延迟（默认启用，6.1.57 和 6.1.75 内核不支持） |

## 🚀 用途

1. **分支此仓库**（或直接使用）
2. 转到 **Actions（操作）** 页面，选择您内核版本的工作流：
   - `Build and Release OnePlus Kernels` —— 按安卓版本或 GKI 版本批量构建。
   - `OnePlus Custom Kernel Build` —— 选择单台设备和内核子版本构建。
3. 点击 **Run workflow（运行工作流）**，并根据需要填写参数：
   - 批量构建选项：`release_type` / `op_model`
   - 单机构建选项：`op_model_c15` / `op_model_c16` / `op_model_c17` / `custom_version` / `build_timestamp`
   - `ksu_variant`：KernelSU 变体（KernelSU / KernelSU-Next / SukiSU-Nova / BakaSU / FinaSU）
   - `build_channel`：管理器通道
     - `正式 (Release)` 使用稳定版管理器构建 AK3。
     - `最新 (HEAD)` 使用管理器的测试版本构建 AK3。
     - 运行摘要显示通道和管理器版本，日志中包含对应的提交。
   - 功能开关：`enable_bbg` / `enable_network_enhancement` / `use_rekernel` / `use_nomount` / `enable_droidspaces_ntsync` / `mlgo` / `clean_build` 等。所有列出的设备均启用 SUSFS；KernelSU 和 KernelSU-Next 使用 SUSFS 内联钩子，驱动与所选管理器来自同一提交。
4. 构建完成后，从运行页面下载工件：
   - `*-AnyKernel3.zip` —— 可刷入的 ZIP（建议通过自定义 Recovery 或在 KSU Manager 内刷入）
   - 管理器 APK、SUSFS 模块及可选的 NoMount 模块工件

> 💡 工件默认以 Actions 工件形式上传，不会自动以发布形式发布。批量构建仅在 `release_type` 选择 `Pre-Release` 或 `Release` 时创建发布。构建日志（`*-Build-Logs`）始终会上传，出现补丁冲突时还会上传补丁冲突记录（`*-Rejects`）用于故障排除。

## 🔧 自定义提交配置

配置文件 [`configs/config`](configs/config) 允许你为 SUSFS 钉住特定的提交。

**什么是提交？**

提交是一个哈希字符串，表示仓库在某一时间点的状态。例如，为 `gki-android14-6.1` 设置特定的提交哈希，会基于该提交构建该内核分支的 SUSFS 版本。

**为什么要钉住提交？**

- 当上游更新引入错误或兼容性问题时，将 SUSFS 回滚到稳定版本
- 当最新的上游分支无法构建时，手动指定兼容的 SUSFS 版本

**如何获取提交哈希？**

- Android 17 / 6.18：[LingLuo17/susfs4ksu](https://github.com/LingLuo17/susfs4ksu/commits/gki-android17-6.18/)（`gki-android17-6.18` 分支）
- 其他内核：[simonpunk/susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu)（选择对应的 GKI 分支，查看提交记录）

## 🙏 致谢

- [WildKernels/OnePlus_KernelSU_SUSFS](https://github.com/WildKernels/OnePlus_KernelSU_SUSFS) & [WildKernels/kernel_patches](https://github.com/WildKernels/kernel_patches)
- [KernelSU](https://github.com/tiann/KernelSU) / [KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next) / [SukiSU-Nova](https://git.nya.shirkneko.top:20003/shirkneko/SukiSU) / [BakaSU](https://github.com/Baka-SU/BakaSU) / [FinaSU](https://github.com/LyraVoid/FinaSU)
- [SUSFS](https://gitlab.com/simonpunk/susfs4ksu)
- [AnyKernel3](https://github.com/osm0sis/AnyKernel3)
- [Baseband Guard](https://github.com/vc-teahouse/Baseband-guard)
- [Re-Kernel](https://github.com/Sakion-Team/Re-Kernel)
- [NoMount](https://github.com/maxsteeel/nomount)
- [Droidspaces](https://github.com/ravindu644/Droidspaces-OSS)
- [ADIOS](https://github.com/firelzrd/adios)
- [ZyCromerZ/Clang](https://github.com/ZyCromerZ/Clang)（构建编译器）
- [OnePlusOSS](https://github.com/OnePlusOSS)（内核源码）& [CodeLinaro](https://git.codelinaro.org/)（预构建工具链）

<div align="center">

## ⚠️ 免责声明

</div>

- 刷入内核不会使保修失效，但总有设备变砖的风险，请务必：
- 💾 备份你的数据
- 🧠 在继续之前了解风险

- 请务必提前备份系统的原 Boot 镜像。

- 如果刷入内核导致设备进入无限启动循环或无法启动，请进入 BootLoader 并重新刷入原 Boot 镜像。

- 我不对刷写该内核所引发的任何问题负责。

<div align="center">

# **🚨 请自行承担风险！**

</div>
