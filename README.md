<p align="left">
  <img src="assets/icon.svg" width="72" height="72" alt="KeepAwake icon">
</p>

# KeepAwake

Native, local-only macOS Menu Bar sleep management utility built with Swift 6, SwiftUI, AppKit, and IOKit. Designed to keep MacBooks awake reliably during AI agent runs (T3 Code, Codex, Claude), long builds, and background tasks—with honest Closed-Lid Mode support, automatic safety protection, crash recovery, and zero subscriptions, telemetry, or external dependencies.

- **Platform:** macOS 14.0 (Sonoma) or later — Apple Silicon (`arm64`) and Intel (`x86_64`)
- **Stack:** Swift 6 strict concurrency, SwiftUI, AppKit, IOKit, CoreGraphics, ServiceManagement, OSLog
- **License:** [MIT](LICENSE)

---

## Core Modes

| Mode | Mechanism | Admin Rights? | External Display Required? | Notes |
| --- | --- | --- | --- | --- |
| **Mode A — Standard Awake** | `IOPMAssertionCreateWithName` (`kIOPMAssertPreventUserIdleSystemSleep`), optional `kIOPMAssertNetworkClientActive`, plus `ProcessInfo.beginActivity` | No | No | Prevents automatic idle sleep. Display sleep remains controlled by macOS. Never uses deprecated `PreventSystemSleep`. |
| **Mode B — Closed-Lid (Native Clamshell)** | Native macOS Closed-Display Mode (AC power + external display) + Standard Awake assertions | No | Yes (AC + external display) | Automatically preferred when an external display and AC power are detected. |
| **Mode B — Closed-Lid (Privileged Override)** | Explicit consent + macOS admin authorization -> trusted signed `KeepAwakeWatchdog` applying `/usr/bin/pmset -a disablesleep 1` and restoring `0` on exit/crash/deadline | Yes (per session) | No | Only SIP-compliant way to stay awake with the lid closed and no external display on Apple Silicon and Intel. Requires a signed, root-owned app bundle. |
| **Mode B — Closed-Lid (Limited Fallback)** | Standard assertions only (`assertionOnly`) | No | N/A | Shown explicitly as **Limited** when admin auth is declined, helper trust checks fail (e.g., ad-hoc dev build), or prerequisites are unavailable. Closing the lid without an external display may still sleep. |
| **Mode C — Smart Awake** | Process identity tracking (`libproc` PID + executable path + start time + optional child tree) + local `keepawake-cli` IPC (`run`, `start`, `finish`) + configurable grace period | Optional (`smartClosedLid`) | Depends on lid mode | Holds sleep prevention while tracked tasks run, waits for the configured grace delay after the last task finishes, then releases assertions cleanly. Never force-sleeps macOS. |

---

## Key Features

- **Native Dark-First Menu Bar UI:** Compact 352 pt graphite popover with live status capsule (`Active`, `Inactive`, `Limited`, `Error`), power controls, session duration presets (`1h`, `4h`, `8h`, `∞`) with live countdown bar, 2×2 system telemetry (Battery %, Charging/AC status, Thermal State, Session Uptime, Active Processes), collapsible Smart Awake drawer, Settings window, and filterable Logs & Diagnostics viewer.
- **Keep Network Active (Honest Semantics):** Uses Apple's documented `kIOPMAssertNetworkClientActive` assertion to maintain CPU, disk, and network connectivity in dark/full wake on AC power (and inhibit idle sleep while network is active on battery).
- **AI Agent & Developer Workflow Integration:**
  - Track running processes by **PID + executable path + start time** (immune to PID reuse) with optional descendant tracking (`Track Child Processes`).
  - Because host apps like **T3 Code** and **Codex** stay running after an individual task ends, KeepAwake ships a local CLI (`keepawake-cli`) for exact command wrapping and explicit `start` / `finish` signals over a private user-owned Unix domain socket (`~/Library/Application Support/KeepAwake/ipc.sock`).
- **Safety & Protection:**
  - **Battery Protection:** Live `IOKit.ps` monitoring, default warning at **25%**, automatic release at **20%**, and **Only While Charging** toggle (blocks starts on battery or unknown laptop power; desktop Macs exempt).
  - **Thermal Protection:** Monitors `ProcessInfo.thermalState` (`Nominal`, `Fair`, `Serious`, `Critical`), warns at `Serious`, and automatically releases awake holds at `Critical` by default. KeepAwake never invents synthetic CPU temperature °C values.
  - **Crash-Safe Recovery:** Atomic recovery journal (`recovery-state.json`), session-scoped `KeepAwakeWatchdog` with `kqueue` PID exit monitoring, startup dirty-state detection, and one-click **Safe Restore Sleep Settings** (`pmset -a disablesleep 0`) in both the UI and CLI.
- **Launch at Login:** Uses native `SMAppService.mainApp` and surfaces pending System Settings approval inline.

---

## Capabilities & macOS Limitations

1. **Power assertions alone do not prevent closed-lid sleep without an external display on Apple Silicon.** macOS `IOPMrootDomain` enforces lid-close sleep unless native Clamshell Mode criteria (AC power + external display) are met or system-wide `SleepDisabled` (`pmset -a disablesleep 1`) is enabled.
2. **Closed-Lid Privileged Override requires a trusted, signed installation.** `SystemAuthorizationRunner` validates that `KeepAwake.app` and `Contents/Helpers/KeepAwakeWatchdog` are properly code-signed with matching Team ID (`com.keepawake.watchdog`), free of symlinks, and located in a root-owned, non-user-writable path (such as `/Applications/KeepAwake.app` owned by `root:wheel`). Local ad-hoc builds built with `Scripts/build-app.sh` run Standard Awake, Native Clamshell, Smart Awake, CLI IPC, and all monitoring/safety features cleanly, while gracefully reporting **Limited** / unavailable elevation for `pmset disablesleep`.
3. **Never place an awake MacBook in a closed bag or backpack** while Closed-Lid Override is active. Always keep the machine ventilated.
4. **Physical closed-lid behavior must be verified manually on real hardware.** Automated tests cover all policy transitions, safety trips, IPC framing, and recovery states using fakes without mutating host `pmset` settings. See [docs/CLOSED_LID_TEST_PLAN.md](docs/CLOSED_LID_TEST_PLAN.md).

---

## Build, Install & Run

### Requirements

- macOS 14.0+
- Swift 6.0+ (Command Line Tools or Xcode 16+)

### Build & Test with SwiftPM

```sh
swift build
swift test
swift build -c release
```

### Build, Install & Run `KeepAwake.app`

```sh
bash Scripts/build-app.sh
codesign --verify --deep --strict --verbose=2 dist/KeepAwake.app

# Local run (Standard Awake, Native Clamshell, Smart Awake, Limited fallback):
open dist/KeepAwake.app

# Full installation with root-protected Closed-Lid watchdog + CLI in PATH:
sudo bash Scripts/install-app.sh
open /Applications/KeepAwake.app
```

`Scripts/install-app.sh` installs `/Applications/KeepAwake.app` (`root:wheel`, non-writable by non-root users), installs the verified watchdog binary to `/Library/PrivilegedHelperTools/com.keepawake.watchdog` (matching the bundled watchdog's code-signing CDHash), and symlinks `/usr/local/bin/keepawake-cli`.

For notarized public distribution, sign with a Developer ID Application certificate before running `Scripts/install-app.sh`:

```sh
KEEPAWAKE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID1234)" bash Scripts/build-app.sh
sudo bash Scripts/install-app.sh
```

### Open in Xcode

Open `KeepAwake.xcodeproj` in Xcode (requires a full Xcode installation; `xcodebuild -project KeepAwake.xcodeproj -scheme KeepAwakeApp -configuration Debug build`).

---

## AI Agent & CLI Usage

KeepAwake's CLI communicates with the running `KeepAwake.app` over a private per-user Unix socket (`0600`, same-UID verified via `getpeereid`) and never sends command arguments or environment variables to the app or logs.

```sh
# Wrap any AI agent or long build (automatically starts and finishes a Smart Awake task)
keepawake-cli run --name "Codex Refactor" -- codex
keepawake-cli run --name "Swift Release Build" -- swift build -c release

# Explicit lifecycle signals for T3 Code hooks or custom scripts
keepawake-cli start --id agent-job-42 --label "T3 Code Build"
# ... run work ...
keepawake-cli finish --id agent-job-42

# Inspect live status and tracked tasks
keepawake-cli status
keepawake-cli status --json
keepawake-cli list

# Safe Restore sleep settings if a previous override was interrupted
keepawake-cli recover
```

---

## Project Structure

```text
Package.swift                         SwiftPM manifest (Swift 6, macOS 14+)
KeepAwake.xcodeproj/                  Xcode project (aligned with Package.swift)
Resources/
  Info.plist                          Menu bar app metadata (LSUIElement = true)
  AppIcon.icns                        Generated macOS app icon
Scripts/
  build-app.sh                        Builds, assembles, signs, and verifies dist/KeepAwake.app
  generate-icon.swift                 CoreGraphics AppIcon.icns generator
Sources/
  KeepAwakeCore/                      Models, protocols, SessionManager, IOKit power, monitors, persistence, IPC
  KeepAwakeApp/                       Native SwiftUI + AppKit Menu Bar UI, Settings, Logs, Consent & Picker sheets
  keepawake-cli/                      Local CLI for AI agents, builds, and recovery
  KeepAwakeWatchdog/                  Standalone privileged watchdog for pmset disablesleep lifetime & rollback
Tests/
  KeepAwakeCoreTests/                 Deterministic Swift Testing suite with injected fakes
docs/
  ARCHITECTURE.md                     Module contracts, state machine, IPC & privilege architecture
  DESIGN_SYSTEM.md                    Visual tokens, typography, popover/window specs, accessibility
  CLOSED_LID_TEST_PLAN.md             Manual MacBook hardware verification protocol
  SECURITY_AND_RECOVERY.md            Security boundaries, watchdog lifecycle & emergency recovery
```

---

## Documentation

- [Architecture & Contracts](docs/ARCHITECTURE.md)
- [Design System](docs/DESIGN_SYSTEM.md)
- [Manual Closed-Lid Hardware Test Plan](docs/CLOSED_LID_TEST_PLAN.md)
- [Security & Recovery Guide](docs/SECURITY_AND_RECOVERY.md)
- [MIT License](LICENSE)
