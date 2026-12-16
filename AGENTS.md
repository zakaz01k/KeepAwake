# KeepAwake contributor guide

Use English for code, comments and technical documentation. Communicate with the user in Russian. Read [the architecture](docs/ARCHITECTURE.md) before changing session policy, IPC or privilege boundaries.

## Project map

Target macOS 14+ with Swift 6 strict concurrency, SwiftUI, AppKit and Apple system frameworks. Keep the project free of external dependencies. Keep Package.swift and KeepAwake.xcodeproj aligned.

- `Sources/KeepAwakeCore/` contains models, protocols, session policy, monitors, power services, persistence and IPC.
- `Sources/KeepAwakeApp/` contains the menu bar UI and dependency composition.
- `Sources/keepawake-cli/` runs commands locally and submits agent requests.
- `Sources/KeepAwakeWatchdog/` contains only the standalone privileged override and restoration logic.
- `Tests/KeepAwakeCoreTests/` uses Swift Testing with injected fakes.
- `Scripts/build-app.sh` assembles and signs `dist/KeepAwake.app` using `Resources/Info.plist`.

## Verification

Run from the repository root once the corresponding build files exist.

```sh
swift build
swift test
swift build -c release
bash Scripts/build-app.sh
codesign --verify --deep --strict --verbose=2 dist/KeepAwake.app
git diff --check
```

Command Line Tools support SwiftPM. A full Xcode installation is required for `xcodebuild -project KeepAwake.xcodeproj -scheme KeepAwakeApp -configuration Debug build`. Report untested signing, hardware and Xcode behavior explicitly. Never run real privileged power mutations in automated tests.

## Engineering rules

- Keep UI and run-loop ownership on @MainActor. Use Sendable values, actor-isolated services and injected clocks. Guard every delayed completion against stale session IDs.
- SessionManager owns transitions. Safety and hard deadlines override Smart Awake grace. Release only owned resources. Never force sleep or use deprecated PreventSystemSleep assertions.
- Prefer native clamshell on AC with an external display. Assertions alone cannot guarantee closed-lid wake. Show limited status when elevation is declined. Never invent thermal readings.
- Require explicit consent and macOS authorization for global overrides. Journal before mutation, arm a trusted watchdog and verify restoration before clearing the journal. Preserve pre-existing settings. Never bypass SIP or interpolate user input into shell commands.
- Keep sockets and state private to the user. Validate peer UID, frames and process identity including start time. Redact secrets and command arguments from logs.
- Add deterministic tests for policy transitions, failure paths and recovery. Inspect rendered output before claiming visual verification.
