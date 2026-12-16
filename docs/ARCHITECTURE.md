# KeepAwake architecture

KeepAwake is a per-user menu bar app for macOS 14 or later. The app owns all sessions. The CLI submits requests and runs user commands locally. A short-lived privileged watchdog owns the lifetime of a machine-wide sleep override. Ordinary sessions require no administrator rights.

## Build graph and distribution

Use Swift 6 language mode with complete concurrency checking and Apple frameworks only. Both build systems use the same files and deployment target. This is the intended repository layout.

```text
Package.swift
KeepAwake.xcodeproj/project.pbxproj
Resources/Info.plist
assets/icon.svg
Scripts/build-app.sh
Sources/
  KeepAwakeCore/
    Models/          Codable values and wire types
    Contracts/       service protocols
    Sessions/        SessionManager, policy, clock and task registry
    Power/           assertions, capability probe, privileged adapter
    Monitoring/      battery, thermal and process sources
    Persistence/     settings, recovery journal and diagnostics
    IPC/             socket server, client and framing
  KeepAwakeApp/      app entry point, composition root, menu, settings, logs
  keepawake-cli/     argument parser, command runner and IPC client
  KeepAwakeWatchdog/ privileged entry point and fixed restore loop
Tests/KeepAwakeCoreTests/
docs/ARCHITECTURE.md
AGENTS.md
```

| SwiftPM target | Kind | Target dependencies |
| --- | --- | --- |
| KeepAwakeCore | library | none |
| KeepAwakeApp | executable | KeepAwakeCore |
| keepawake-cli | executable | KeepAwakeCore |
| KeepAwakeWatchdog | executable | none |
| KeepAwakeCoreTests | Swift Testing test target | KeepAwakeCore |

Keep product names identical to target names for the library and executables. Xcode builds KeepAwakeApp as KeepAwake.app and links Core statically. Link IOKit, CoreGraphics and ServiceManagement where used. SwiftUI and AppKit stay in the app. The standalone watchdog imports only system modules and shares no app startup code.

Run `swift build` and `swift test` with Command Line Tools. The release script runs `swift build -c release`, obtains `--show-bin-path` with the same configuration and assembles `dist/KeepAwake.app`. Set LSUIElement and CFBundleExecutable=KeepAwakeApp in Contents/Info.plist. Put the app executable in Contents/MacOS and both tools in Contents/Helpers. Sign nested executables first, then the bundle, and verify with codesign. Mirror copy phases, identifiers and signing in Xcode with a shared KeepAwakeApp scheme. Ad hoc signing supports local development. Distribution requires a trusted signing identity and separate notarization checks. Validate the project with xcodebuild on a full Xcode host.

## Data contracts

Public values below are immutable Sendable structs or enums with Codable conformance. Use stable string tags, UTC timestamps, seconds for intervals and UUIDs for session identity. A missing measurement means unknown. Persist no assertion handles, activity tokens or monotonic clock instants.

| Value | Fields or cases |
| --- | --- |
| AwakeMode | standard, closedLid, smart |
| KeepAwakeStatus | idle, preparing, active, limited, grace, stopping, recoveryRequired, failed |
| SessionDuration | indefinite or timed(seconds: UInt64), positive and checked for overflow |
| ClosedLidCapability | model String, architecture arm64/x86_64/unknown, internalBattery Bool?, lidClosed Bool?, lidCausesSleep Bool?, sleepDisabled Bool?, externalDisplay Bool?, onAC Bool?, sampledAt Date |
| ClosedLidStrategy | nativeClamshell, privilegedOverride, assertionOnly |
| ProcessIdentity | pid Int32, executablePath String, startSeconds Int64, startMicroseconds Int32, parentPID Int32. Parent PID is metadata excluded from identity comparisons |
| TrackedTask | id String, label String, root ProcessIdentity?, descendants [ProcessIdentity], includeChildren Bool, startedAt Date, finishedAt Date?, result Int32? |
| SessionRecord | id UUID, mode AwakeMode, duration SessionDuration, startedAt Date, deadline Date?, strategy ClosedLidStrategy?, networkActive Bool, taskIDs [String], graceUntil Date?, stopReason String? |
| BatterySnapshot | internalBattery Bool?, percent Int?, onAC Bool?, charging Bool?, sampledAt Date |
| ThermalSnapshot | level nominal/fair/serious/critical/unknown, sampledAt Date |
| RecoveryState | version Int, sessionID UUID, owner ProcessIdentity, originalDisabled Bool, phase intent/armed/restoring, createdAt Date, deadline Date?, watchdogPID Int32? |
| KeepAwakeSettings | version Int, networkActive Bool, onlyWhileCharging Bool, warningPercent Int (25), releasePercent Int (20), releaseOnCritical Bool (true), graceSeconds UInt64, includeChildren Bool, launchAtLogin Bool, smartClosedLid Bool |
| DiagnosticLogEntry | timestamp Date, level debug/info/warning/error, subsystem String, event String, sessionID UUID?, message String, fields [String:String] |

SessionSnapshot contains status, optional record, current tasks, battery, thermal, capability and optional warning/error text. SessionCommand carries start(mode, duration), stop, recover or agent(AgentRequest). AgentRequest carries start(TrackedTask), finish(id, result), list, status or recover. Validate all externally supplied fields and assign internal timestamps in the app. StopReason is a string enum covering user, quit, deadline, drained, battery, charging, thermal and failure.

## Isolation and injection

The app composition root constructs one SessionManager actor and injects protocol existentials, a monotonic scheduler, a wall clock and a UUID factory. The following Swift signatures define the service boundary. Implementations can use actors or isolated adapters. Observation streams deliver the current value first, buffer the latest snapshot and detach on termination. Task mutations go through ordered commands.

```swift
protocol PowerAssertionControlling: Sendable {
    func acquire(session: UUID, network: Bool) async throws
    func release(session: UUID) async
}
protocol PrivilegedSleepOverriding: Sendable {
    func arm(_ intent: RecoveryState) async throws -> Int32
    func restore(session: UUID) async throws
}
protocol ClosedLidCapabilityProviding: Sendable {
    func sample() async -> ClosedLidCapability
    func changes() async -> AsyncStream<Void>
}
protocol BatteryMonitoring: Sendable {
    func snapshots() async -> AsyncStream<BatterySnapshot>
}
protocol ThermalMonitoring: Sendable {
    func snapshots() async -> AsyncStream<ThermalSnapshot>
}
protocol ProcessMonitoring: Sendable {
    func identify(pid: Int32) async throws -> ProcessIdentity
    func observe(_ task: TrackedTask) async -> AsyncStream<TrackedTask>
}
protocol AgentSessionTracking: Sendable {
    func register(_ task: TrackedTask) async throws
    func finish(id: String, result: Int32?) async
    func tasks() async -> [TrackedTask]
}
protocol SettingsStoring: Sendable {
    func load() async throws -> KeepAwakeSettings
    func save(_ value: KeepAwakeSettings) async throws
    func setLoginItem(enabled: Bool) async throws
}
protocol RecoveryManaging: Sendable {
    func inspect() async throws -> RecoveryState?
    func write(_ state: RecoveryState) async throws
    func clear(session: UUID) async throws
}
protocol DiagnosticsLogging: Sendable {
    func record(_ entry: DiagnosticLogEntry) async
    func entries() async -> AsyncStream<[DiagnosticLogEntry]>
}
protocol SessionManaging: Sendable {
    func submit(_ command: SessionCommand) async throws -> SessionSnapshot
    func snapshots() async -> AsyncStream<SessionSnapshot>
}
```

Make cross-target declarations public. Keep SwiftUI observable state, NSApplication lifecycle, login-item UI and run-loop registration on @MainActor. Convert IOKit and notification callbacks to values on their owning executor. Keep CF objects, file descriptors and ProcessInfo activity tokens isolated. Run blocking socket, process and authorization waits off the main actor and cooperative pool using Dispatch sources or dedicated queues. Inject low-level assertion calls, filesystem, process enumeration, authorization runner and socket transports for deterministic tests.

## Session transitions

A single reducer serializes events. Each start gets a fresh generation and session UUID. Side effects report completion with both identifiers. Actor isolation alone allows reentrancy across await. Mark pending effects before dispatch, invalidate on stop and compensate late successes before accepting another start. Never overlap arm and restore. Queue a stop during authorization and recheck cancellation before mutation.

| State and event | Action and next state |
| --- | --- |
| Launch | Inspect journal and live SleepDisabled first. Enter idle when clean or recoveryRequired on unresolved ownership or probe failure |
| idle + manual start | Check safety and duration, capture deadline, enter preparing |
| idle + first task | Validate and register task, enter preparing for smart. Roll back registration on failure |
| preparing | Acquire standard resources, then select any requested lid strategy. Publish active or limited only after effects succeed |
| active/limited + incompatible start | Reject as busy. Explicitly stop before changing modes. Additional smart tasks join the current smart session |
| active/limited smart + last task ends | Enter grace with resources held, or stop immediately for zero delay. Keep any limited warning visible |
| grace + task starts | Cancel grace, retain original hard deadline and return to active/limited |
| grace expires with no tasks | Enter stopping with reason drained |
| Any live state + hard deadline, safety trip, stop or quit | Enter stopping immediately, cancel timers and observers, end tracking without killing commands |
| stopping | Restore owned override, verify and clear journal, release assertions and activity even on restore failure. Return idle on success or recoveryRequired on uncertainty |
| Preparation fails | Unwind all acquired resources as above. Publish failed if clean, otherwise recoveryRequired |
| failed + retry | Recheck recovery and safety before preparing |
| recoveryRequired + Safe Restore | Reinspect ownership, authorize if necessary, restore and verify. Remain blocked on refusal or failure |

Safety takes precedence over manual stop, hard deadline, grace expiry and task admission in that order. Coalesce simultaneous stops. Recheck safety on every start, settings change, wake and power event. No automatic restart after a trip. Use ContinuousClock for elapsed time including sleep, derive display dates separately and check overdue timers on wake. A hard deadline always caps grace. Never request forced sleep.

### Resource policy

- **Standard** acquires kIOPMAssertPreventUserIdleSystemSleep via IOPMAssertionCreateWithName and optionally kIOPMAssertNetworkClientActive. Add ProcessInfo.beginActivity with idleSystemSleepDisabled. Pair each successful acquisition with exactly one release or endActivity, including partial failures. Network assertions support connectivity during dark/full wake on AC and inhibit idle sleep during network activity on battery. They cannot guarantee connectivity. Leave display sleep unchanged. Never use deprecated kIOPMAssertionTypePreventSystemSleep.
- **Closed lid** adds a capability decision to Standard. Read AppleClamshellState, AppleClamshellCausesSleep and SleepDisabled from IOPMrootDomain. Sample hardware model, native architecture, internal battery and online external displays via CGGetOnlineDisplayList and CGDisplayIsBuiltin. Reject desktop lid requests. Prefer nativeClamshell on AC with an external display. Otherwise offer privilegedOverride only for a confirmed laptop, known baseline and explicit consent. On refusal or unsupported capability use assertionOnly with limited status and warn that closing the lid without an external display can put the Mac to sleep. Reevaluate on power/display changes. Downgrade on lost eligibility and require fresh consent before elevation. Restore an owned override before switching to native.
- **Smart** holds Standard while tasks remain, optionally applying the same closed-lid policy through smartClosedLid. ProcessMonitor enumerates with proc_listallpids and reads proc_pidpath and PROC_PIDTBSDINFO for start time and parent. Sample immediately and periodically. Validate identity before attaching descendants, retain observed children after reparenting and finish when the tracked set empties. PID reuse ends the old identity. Treat permission errors as indeterminate and surface persistent failures. Polling can miss short-lived descendants. Measure elapsed duration with the monotonic clock.
- **BatteryMonitor** reads IOPSCopyPowerSourcesInfo and installs IOPSNotificationCreateRunLoopSource. On battery warn at or below 25% and stop at or below 20% by default. Validate 0 ≤ release < warning ≤ 100. Only While Charging requires confirmed AC for laptops, including a full battery. Block that option on unknown power and exempt confirmed desktops.
- **ThermalMonitor** reads ProcessInfo.thermalState and observes thermalStateDidChangeNotification. Warn at serious and critical. Stop at critical by default. Display only reported categories.

## Privilege and recovery

SleepDisabled is machine-wide and survives app failure. Never assume ownership from a true value alone. Serialize participating watchdogs across users with a root-owned exclusive lock. Recheck the baseline under lock and refuse an already-disabled or unreadable baseline. External administrators can change the setting independently. No API attributes those changes to an owner.

1. RecoveryManager writes `~/Library/Application Support/KeepAwake/recovery-state.json` with intent and originalDisabled=false before elevation. For each write create an exclusive sibling temporary file, write fully, sync, rename atomically and sync the directory. Use private directories (0700) and files (0600), check owner/type and reject symlinks. Abort on journal failure.
2. Explain the global change and obtain explicit consent followed by standard macOS administrator authorization. Use /usr/bin/osascript with a constant script and validated positional parameters. Only a trusted, integrity-verified watchdog may run as root. Authenticate the helper against a pinned signing requirement in a protected location before execution. Disable elevation for untrusted development builds. Never elevate an arbitrary user-writable path or use a user-supplied program, shell fragment, environment or journal as privileged instructions.
3. The watchdog validates the app PID and start time, installs exit monitoring and an optional monotonic deadline, then applies `/usr/bin/pmset -a disablesleep 1` using fixed argv. Verify SleepDisabled and acknowledge readiness with the session UUID. Save armed state. On lost acknowledgment or journal update failure initiate rollback. Watchdog rollback must work even if the app dies during setup.
4. A private per-session control channel carries a stop signal and acknowledgment. Bind it to the initiating UID and a random, single-use secret distinct from the public session UUID. On normal stop journal restoring first, signal the watchdog and await verification. On app exit (including SIGKILL), channel loss or deadline, the watchdog independently runs `/usr/bin/pmset -a disablesleep 0`, verifies the result and exits. Retry transient failures with bounded backoff and log failures. The app clears only its matching journal after verified restoration. A watchdog never edits a user-controlled file as root.
5. On startup, a confirmed false flag with no live owner allows stale journal cleanup. A live owner blocks takeover. A true flag with matching orphaned intent, armed or restoring state triggers a persistent Safe Restore banner and CLI recovery action. Confirm before resetting an ambiguous intent. A missing, malformed or foreign journal with a true flag requires explicit review of the existing system setting. Allow the user to acknowledge an external baseline and continue with assertions only. Never silently reset it. Unknown readings retain the journal and prompt retry. Recovery without a live watchdog uses the same authorized, fixed restore operation under lock.

A simultaneous watchdog crash or power loss can leave the override enabled until recovery. No SIP changes, blanket sudoers entries, arbitrary privileged IPC or persistent root service are required.

## Local agent protocol

The app listens on an AF_UNIX stream socket at `~/Library/Application Support/KeepAwake/ipc.sock`. Hold an exclusive per-user lock for the server lifetime. Before unlinking a stale socket verify lock ownership, failed connection, type and UID. Check the UTF-8 path against sockaddr_un.sun_path including the terminator and report overflow. Use 0700 for the parent, 0600 for the socket and getpeereid to verify the same UID on both ends. Reject foreign peers. Same-user clients are trusted to manage tasks, never to grant consent.

One UTF-8 JSON line per connection in each direction, maximum 64 KiB including LF. Enforce a five-second framing timeout, bounded concurrent clients and a separate timeout for interactive recovery. Validate version, UUID request ID, operation and payload before dispatch. Echo request ID and return either result or error with stable code and message. Example exchange for a completion acknowledgment.

```json
{"version":1,"requestID":"25B84A98-FBE1-4874-834B-520A79B0077A","op":"finish","id":"build-7"}
{"version":1,"requestID":"25B84A98-FBE1-4874-834B-520A79B0077A","ok":true,"result":{"id":"build-7","finished":true}}
```

| CLI | Behavior |
| --- | --- |
| `keepawake-cli run --name <label> -- <cmd...>` | Register a generated ID bound to the wrapper PID before spawning. Execute argv locally without a shell, forward termination signals, wait, finish with result and propagate exit status. Finish on spawn failure too |
| `keepawake-cli start --id <id> --label <label> [--pid <pid>]` | Send start with id, label and optional pid. Resolve identity server-side for a positive, same-user PID. Unbound tasks require explicit finish or stop |
| `keepawake-cli finish --id <id>` | Idempotently finish the ID. Already absent is success |
| `keepawake-cli status` | Return SessionSnapshot summary including strategy, deadline, warnings and recovery status |
| `keepawake-cli list` | Return current tasks and durations, paginated to fit the frame |
| `keepawake-cli recover` | Invoke Safe Restore through the app. If absent, launch the installed app and reconnect. Report unavailable if startup fails |

Restrict IDs to 1–128 ASCII letters, digits, dots, underscores or hyphens. Bound labels to 256 UTF-8 bytes and reject control characters. Identical starts are idempotent. Conflicting active IDs return conflict. Return explicit invalidRequest, busy, unsafe, unavailable or recoveryRequired errors and nonzero CLI status. Never send command argv to the server. Reconcile PID-bound tasks periodically and before status/list to clean up missed finish requests. A disconnected client alone does not end a task. Registrations are in memory and clients must register again after app restart.

## Settings, diagnostics and tests

SettingsManager stores versioned Codable data in UserDefaults, migrates known versions and rejects invalid ranges. Read SMAppService.mainApp.status after register/unregister and show pending approval or failure. Login items require a properly installed app bundle.

Use Logger with privacy annotations plus a bounded in-memory ring and rotating JSONL files in `~/Library/Logs/KeepAwake/` (0700 directory, 0600 files). Keep 500 entries in memory and three 1 MiB files. View Logs reads snapshots. Record transitions, policy decisions, errors and restore results. Omit command arguments, environment, tokens, task labels and executable paths. Logging failure must never block cleanup.

Use Swift Testing with fake clocks and adapters. Cover partial acquisition, repeated stop, late authorization, graceful drain versus deadline, AC loss, thermal and battery boundaries, PID reuse, orphaned children, malformed frames, duplicate IDs, stale sockets and every journal/flag combination. Simulate death before and after mutation and lost acknowledgments. Test the watchdog with a fake runner. Reserve real lid closure, administrator prompts, signed bundle launch and SIGKILL recovery for supervised hardware checks with a recorded baseline and verified cleanup.
