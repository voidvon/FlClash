<div align="center">

<img src="assets/images/icon.png" alt="FlClash Loop" width="88">

# FlClash Loop

A [FlClash](https://github.com/concord-net/FlClash) fork integrating [Loop](https://github.com/voidvon/Loop)-style strategy groups, unified node management, and routing rules mode — built on the Concord core, open source and ad-free.

**English** · [简体中文](README_zh_CN.md)

[![Release](https://img.shields.io/github/v/release/voidvon/FlClash?style=flat-square&label=release)](https://github.com/voidvon/FlClash/releases/latest)
[![License](https://img.shields.io/github/license/voidvon/FlClash?style=flat-square)](LICENSE)
[![Upstream](https://img.shields.io/badge/upstream-concord--net%2FFlClash-2f81f7?style=flat-square)](https://github.com/concord-net/FlClash)

[Relationship with FlClash](#relationship-with-flclash) · [Key Differences](#differences-from-upstream-flclash) · [Screenshots](#screenshots) · [Download](#download) · [Build from source](#build-from-source)

</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/preview-dark.png">
    <img alt="FlClash Loop showing the Nodes and Rules views" src="snapshots/preview.png" width="96%">
  </picture>
</p>

## Relationship with FlClash

This repository (`voidvon/FlClash`) is a maintained fork of [`concord-net/FlClash`](https://github.com/concord-net/FlClash), currently synced with upstream **`v0.9.7`** (`d488ab61`).

It brings the strategy-group, node, and routing-rule workflow from [`voidvon/Loop`](https://github.com/voidvon/Loop) (a standalone macOS client built with Go, Fyne, and sing-box) into FlClash's Concord core and Flutter / [`prism_ui`](https://github.com/chen08209/prism_ui) codebase.

**Upstream compatibility:** All new logic is isolated under `lib/loop/` (plus `lib/common/loop_mode.dart`), with minimal integration hooks across only six upstream files (`lib/bootstrap.dart`, `lib/common/l10n_labels.dart`, `lib/enum/enum.dart`, `lib/views/navigation.dart`, `lib/views/proxies/proxies.dart`, and `lib/views/dashboard/widgets/profiles.dart`), keeping future upstream merges straightforward.

## Differences from Upstream FlClash

`loopFocusedMode` is enabled by default outside `FLUTTER_TEST` widget tests, adapting the workspace and navigation while keeping FlClash's original dashboard, core engine, and tools intact.

| Area | Upstream FlClash | FlClash Loop |
| --- | --- | --- |
| **Default workspace** | Manually switch between subscription and custom profiles | Automatically provisions and activates a custom `Loop` workspace on launch |
| **Navigation & labels** | `Proxies`, `Profiles` | `Proxies` becomes **Proxy group** (with a **Manage strategy groups** action); `Profiles` becomes **Nodes**; adds a dedicated **Rules** entry (desktop sidebar and mobile More menu) |
| **Dashboard profile card** | Opens the active profile or generic custom profile sheet | Opens the **Strategy groups** sheet for the `Loop` workspace |
| **Node management** | Subscriptions and custom proxies managed in separate places | Unified **Nodes** view (`LoopNodesView`) combining subscriptions and manual nodes (with dialer proxy chain display), automatically syncing added/removed sources with the `Available` pool and cleaning up dangling references |
| **Strategy groups** | Created manually per profile | Seeds `Available` (default node pool, `DIRECT` fallback when empty), service groups (`YouTube`, `Telegram`), and region groups (`HK` / `TW` / `SG` / `JP` / `KR` / `US` regex filters); deleting a group cleans up referencing rules and keeps a valid fallback |
| **Routing rules** | Edited inside custom profile sub-pages | Dedicated **Rules** view (`LoopRulesView`) with `MATCH` fallback switcher, rule-set bind/unbind/sync/cascade delete, rule editor, reordering, presets, restore defaults, and quick YAML editing |
| **Default rules** | None seeded automatically | Pre-resolve direct (`GEOIP,LAN,no-resolve`, `GEOSITE,private`, `DOMAIN-SUFFIX` for `cn`/`lan`/`local`/`localhost`, `GEOSITE,cn`), `YouTube` and `Telegram` service rules (including Telegram IPv4/IPv6 CIDRs), post-resolve direct (`GEOIP,LAN`, `GEOIP,CN`), and `MATCH` fallback |

### Kept from Upstream FlClash

- Concord core, system proxy, TUN mode, rule routing, and latency tests.
- Dashboard, live connections, requests, DNS queries, logs, tools, and WebDAV/local backup.
- Cross-platform Flutter / `prism_ui` architecture and full localization across all 7 locales (`en`, `zh`, `es`, `fr`, `ja`, `ko`, `ru`), including the new Loop UI strings.

## Screenshots

Rendered from the Loop views with sample placeholder data (`example.com` and dummy rules/groups).

### Nodes

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/nodes-dark.png">
    <img alt="FlClash Loop Nodes view" src="snapshots/nodes.png" width="92%">
  </picture>
</p>

### Rules

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/rules-dark.png">
    <img alt="FlClash Loop Rules view" src="snapshots/rules.png" width="92%">
  </picture>
</p>

### Strategy Groups

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/strategy-groups-dark.png">
    <img alt="FlClash Loop Strategy Groups view" src="snapshots/strategy-groups.png" width="92%">
  </picture>
</p>

## Download

Get builds from [GitHub Releases](https://github.com/voidvon/FlClash/releases/latest).

- Releases are titled with the version number only (for example `0.9.7-1`, `1.0.0`), with asset names formatted as `FlClash-<version>-<os>-<arch>[-<form>].<ext>` alongside `FlClash-<version>-SHA256SUMS`.
- Currently published release packages target **macOS Apple Silicon (`arm64`)**; builds for other platforms supported by FlClash may be added in future releases.

**macOS first launch**

The app is not notarized by Apple, so macOS may block it on first open. After dragging it to Applications, run:

```bash
xattr -dr com.apple.quarantine /Applications/FlClash*.app
```

or allow it under **System Settings → Privacy & Security → Open Anyway**.

## Build from source

Requires [Flutter](https://docs.flutter.dev/get-started/install) 3.50 (upstream release builds use 3.50.3), [Go](https://go.dev/dl/) 1.27, and [Rust](https://rustup.rs/). Desktop platforms build on their own host; Android can be built anywhere.

```bash
git clone --recursive https://github.com/voidvon/FlClash.git
cd FlClash
flutter pub get
dart run tool/package.dart macos --arch arm64 --env stable --tag v0.9.7
```

Packages are written to `dist/`. Pass `--tag v<X.Y.Z>` matching the base version when packaging Loop releases so artifact names omit the `-nightly.<date>.<sha7>` suffix.

| Platform | Additional requirements |
| --- | --- |
| macOS | Xcode and Node.js (`appdmg` is installed through npm). |
| Windows | GCC (MinGW-w64) for the core and [Inno Setup](https://jrsoftware.org/isinfo.php) 6 for the installer. |
| Linux | Debian or Ubuntu; the script installs build packages via apt and downloads `appimagetool`. |
| Android | Android SDK with the NDK (`--arch arm64` builds a single ABI). |

Run `dart run tool/package.dart --help` for additional options such as `--targets` or `--dry-run`.

## Upstream & Credits

- Upstream project: [`concord-net/FlClash`](https://github.com/concord-net/FlClash) (website, Homebrew cask, F-Droid repo, and Telegram channel are maintained upstream).
- UI component library: [`prism_ui`](https://github.com/chen08209/prism_ui).
- Workflow origin: [`voidvon/Loop`](https://github.com/voidvon/Loop).

Please report Loop-specific issues in [this repository's Issues](https://github.com/voidvon/FlClash/issues); general FlClash/Concord core issues belong upstream.

## License

Released under the [GPL-3.0 license](LICENSE), matching upstream FlClash.
