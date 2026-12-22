<div align="center">

<img src="assets/images/icon.png" alt="FlClash Loop" width="88">

# FlClash Loop

基于 [FlClash](https://github.com/concord-net/FlClash) 的分支版本，集成 [Loop](https://github.com/voidvon/Loop) 风格的策略组、统一节点管理与分流规则模式；沿用 Concord 内核，开源无广告。

[English](README.md) · **简体中文**

[![Release](https://img.shields.io/github/v/release/voidvon/FlClash?style=flat-square&label=release)](https://github.com/voidvon/FlClash/releases/latest)
[![License](https://img.shields.io/github/license/voidvon/FlClash?style=flat-square)](LICENSE)
[![Upstream](https://img.shields.io/badge/upstream-concord--net%2FFlClash-2f81f7?style=flat-square)](https://github.com/concord-net/FlClash)

[与 FlClash 的关系](#与-flclash-的关系) · [核心区别](#与上游-flclash-的区别) · [界面截图](#界面截图) · [下载](#下载) · [从源码构建](#从源码构建)

</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/preview-dark.png">
    <img alt="FlClash Loop 节点与规则视图预览" src="snapshots/preview.png" width="96%">
  </picture>
</p>

## 与 FlClash 的关系

本仓库（`voidvon/FlClash`）是上游 [`concord-net/FlClash`](https://github.com/concord-net/FlClash) 的分支仓库，当前基线同步至上游 **`v0.9.7`**（`d488ab61`）。

项目将独立 macOS 客户端 [`voidvon/Loop`](https://github.com/voidvon/Loop)（Go / Fyne / sing-box）中的策略组、节点与分流规则管理工作流迁移到了 FlClash 的 Concord 内核与 Flutter / [`prism_ui`](https://github.com/chen08209/prism_ui) 多平台架构之上。

**上游兼容性：** 所有新增逻辑集中在 `lib/loop/`（及 `lib/common/loop_mode.dart`），仅在 6 个上游文件中保留最小挂载点（`lib/bootstrap.dart`、`lib/common/l10n_labels.dart`、`lib/enum/enum.dart`、`lib/views/navigation.dart`、`lib/views/proxies/proxies.dart`、`lib/views/dashboard/widgets/profiles.dart`），以便后续持续合并上游更新。

## 与上游 FlClash 的区别

在非 `FLUTTER_TEST` 环境下默认启用 `loopFocusedMode`，在保留 FlClash 原版仪表盘、内核能力与工具入口的同时，提供更贴近 Loop 的管理流程。

| 维度 | 上游 FlClash | FlClash Loop |
| --- | --- | --- |
| **默认工作区** | 手动在订阅配置与自定义配置间切换 | 启动时自动初始化并激活自定义 `Loop` 工作区 |
| **导航与命名** | 「代理」「配置」 | 「代理」改为「**策略组**」（新增「管理策略组」入口）；「配置」改为「**节点**」；新增独立「**规则**」入口（桌面侧栏与移动端「更多」菜单） |
| **仪表盘配置卡片** | 打开当前配置或通用自定义配置弹窗 | 直接打开 `Loop` 工作区的**策略组**管理弹窗 |
| **节点管理** | 订阅与手动节点分散管理 | 统一的「**节点**」视图（`LoopNodesView`），同时管理订阅与手动节点（含中转链式代理显示），增删来源时自动同步至 `Available` 节点池并清理悬空引用 |
| **策略组** | 在配置内手动创建 | 默认初始化 `Available`（默认节点池，为空时兜底 `DIRECT`）、服务分组（`YouTube`、`Telegram`）与地区分组（`HK` / `TW` / `SG` / `JP` / `KR` / `US` 正则筛选）；删除策略组时自动清理关联规则与引用并保留有效兜底 |
| **规则管理** | 位于自定义配置二级页面 | 独立「**规则**」视图（`LoopRulesView`），支持 `MATCH` 兜底策略切换、规则集一键绑定/解绑/同步/删除级联清理、规则增删改与排序、预设导入、恢复默认及 YAML 快速编辑 |
| **默认分流规则** | 不自动写入默认规则 | 内置解析前直连（`GEOIP,LAN,no-resolve`、`GEOSITE,private`、`DOMAIN-SUFFIX` `cn`/`lan`/`local`/`localhost`、`GEOSITE,cn`）、`YouTube` 与 `Telegram` 服务规则（含 Telegram IPv4/IPv6 CIDR）、解析后直连（`GEOIP,LAN`、`GEOIP,CN`）及 `MATCH` 兜底 |

### 完整保留的上游能力

- Concord 内核、系统代理、TUN 模式、规则分流与延迟测试。
- 仪表盘、实时连接、请求、DNS 查询、日志、工具箱，以及 WebDAV / 本地备份恢复。
- Flutter / `prism_ui` 跨平台界面架构与 7 种语言本地化（`en`、`zh`、`es`、`fr`、`ja`、`ko`、`ru`，含新增 Loop 文案）。

## 界面截图

以下截图直接基于 Loop 视图渲染，使用示例占位数据（`example.com` 及演示规则/策略组）。

### 节点

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/nodes-dark.png">
    <img alt="FlClash Loop 节点视图" src="snapshots/nodes.png" width="92%">
  </picture>
</p>

### 规则

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/rules-dark.png">
    <img alt="FlClash Loop 规则视图" src="snapshots/rules.png" width="92%">
  </picture>
</p>

### 策略组

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/strategy-groups-dark.png">
    <img alt="FlClash Loop 策略组视图" src="snapshots/strategy-groups.png" width="92%">
  </picture>
</p>

## 下载

前往 [GitHub Releases](https://github.com/voidvon/FlClash/releases/latest) 获取发布包。

- Release 标题仅保留版本号（如 `0.9.7-1`、`1.0.0`），安装包命名格式为 `FlClash-<version>-<os>-<arch>[-<form>].<ext>`，并附带 `FlClash-<version>-SHA256SUMS`。
- 当前已发布的版本提供 **macOS Apple Silicon（`arm64`）**，后续可能按需补充其他平台的安装包。

**macOS 首次打开**

应用未经 Apple 公证，macOS 首次启动可能会拦截。拖入「应用程序」后可执行：

```bash
xattr -dr com.apple.quarantine /Applications/FlClash*.app
```

或在「系统设置 → 隐私与安全性」中点击「仍要打开」。

## 从源码构建

需要 [Flutter](https://docs.flutter.dev/get-started/install) 3.50（上游正式构建使用 3.50.3）、[Go](https://go.dev/dl/) 1.27，以及通过 rustup 安装的 [Rust](https://rustup.rs/)。桌面端需在对应系统上构建，Android 可在任意系统构建。

```bash
git clone --recursive https://github.com/voidvon/FlClash.git
cd FlClash
flutter pub get
dart run tool/package.dart macos --arch arm64 --env stable --tag v0.9.7
```

产物输出到 `dist/`。打包 Loop 发布版本时传入对应基础版本的 `--tag v<X.Y.Z>`，即可避免文件名中出现 `-nightly.<date>.<sha7>` 后缀。

| 平台 | 额外依赖 |
| --- | --- |
| macOS | Xcode 与 Node.js（脚本通过 npm 安装 `appdmg`）。 |
| Windows | 编译内核用的 GCC（MinGW-w64），以及打包安装程序用的 [Inno Setup](https://jrsoftware.org/isinfo.php) 6。 |
| Linux | Debian 或 Ubuntu；脚本会通过 apt 安装构建依赖并下载 `appimagetool`。 |
| Android | 带 NDK 的 Android SDK（加上 `--arch arm64` 可只构建单个 ABI）。 |

其余参数（如 `--targets`、`--dry-run`）可通过 `dart run tool/package.dart --help` 查看。

## 上游与致谢

- 上游项目：[`concord-net/FlClash`](https://github.com/concord-net/FlClash)（官网、Homebrew Cask、F-Droid 仓库与 Telegram 频道均由上游维护）。
- 界面组件库：[`prism_ui`](https://github.com/chen08209/prism_ui)。
- 交互流程来源：[`voidvon/Loop`](https://github.com/voidvon/Loop)。

Loop 定制功能相关问题请提交至[本仓库 Issues](https://github.com/voidvon/FlClash/issues)；FlClash / Concord 通用问题建议反馈给上游仓库。

## 许可证

与上游 FlClash 一致，采用 [GPL-3.0 协议](LICENSE) 发布。
