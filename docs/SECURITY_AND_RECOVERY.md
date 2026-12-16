# KeepAwake — Security & Recovery Architecture

KeepAwake is designed around strict privilege minimization, transparent user consent, and fail-safe restoration of macOS power settings.

## Security Boundaries

### 1. Zero SIP Bypass, Zero Persistent Root Services
- KeepAwake **never** asks users to disable System Integrity Protection (SIP), install kernel extensions, or add blanket `sudoers` rules.
- Ordinary operations (Standard Awake, Native Clamshell, Smart Awake, Process Monitoring, Battery/Thermal Monitoring, CLI IPC) run entirely as the unprivileged logged-in user.
- Privileged elevation is requested **only** when the user explicitly enables no-external-display Closed-Lid Override or invokes Safe Restore on a machine-wide `SleepDisabled` state.

### 2. Trusted Helper Verification (`SystemAuthorizationRunner`)
Before invoking macOS administrator authorization, `SystemAuthorizationRunner` strictly validates `KeepAwakeWatchdog`:
1. The running app must be a valid code-signed `.app` bundle (`SecStaticCodeCheckValidity`).
2. KeepAwake checks `/Library/PrivilegedHelperTools/com.keepawake.watchdog` first (where every path component up to `/` is `root:wheel` `0755`, free of symlinks, and non-writable by any non-root user including admin users).
3. For Developer ID builds, both the app and helper must match the pinned 10-character Apple Team ID and identifier `com.keepawake.watchdog`. For local root-installed builds installed via `sudo bash Scripts/install-app.sh`, the helper at `/Library/PrivilegedHelperTools/com.keepawake.watchdog` must pass `SecStaticCodeCheckValidity` with identifier `com.keepawake.watchdog` AND match the exact `CDHash` (`kSecCodeInfoUnique`) of the app's bundled `Contents/Helpers/KeepAwakeWatchdog`.
4. Unbundled development builds and user-writable `dist/KeepAwake.app` copies fail this trust check intentionally (`KeepAwakeError.untrustedHelper`) so untrusted or user-modifiable binaries are never elevated as root; the app gracefully falls back to assertion-only (`Limited`) mode.

### 3. Zero Shell Interpolation
- Authorization invokes `/usr/bin/osascript` with a **constant** AppleScript string and strictly validated positional arguments (UUID, control socket path matching `^/private/tmp/ka-[A-F0-9-]{36}/control$`, numeric UID/PID/timestamps/deadline, or the literal `"restore"`).
- `KeepAwakeWatchdog` executes `/usr/bin/pmset` directly with fixed argument vectors (`["-a", "disablesleep", "1"]` and `["-a", "disablesleep", "0"]`) — never via a shell.
- `keepawake-cli run` executes the target command directly via `Foundation.Process` without passing through `/bin/sh`, and never transmits command arguments or environment variables to `KeepAwakeApp`.

### 4. Private User State, IPC & Log Redaction
- Application support (`~/Library/Application Support/KeepAwake/`) and logs (`~/Library/Logs/KeepAwake/`) enforce `0700` directory permissions and `0600` file/socket permissions, with `O_NOFOLLOW`, owner UID verification, and symlink rejection.
- The local IPC socket (`ipc.sock`) verifies same-UID peers via `getpeereid`, validates `sockaddr_un.sun_path` length, bounds frames to 64 KiB UTF-8 JSON lines with a 5-second timeout, and rejects control characters or invalid task IDs.
- Diagnostic logs (`OSLog` + 3 × 1 MiB rotating JSONL files, 500-entry in-memory ring) omit secrets, command arguments, environment variables, task labels, and filesystem paths.

---

## Recovery & Watchdog Lifecycle

Because `pmset -a disablesleep 1` modifies a machine-wide flag that persists across crashes and reboots, KeepAwake applies defense-in-depth rollback:

1. **Atomic Journal Before Mutation (`FileRecoveryManager`):**
   - Before requesting admin authorization, KeepAwake writes `recovery-state.json` (`phase: "intent"`, `originalDisabled: false`, session UUID, owner PID + start time, optional deadline) via exclusive sibling temp file (`O_CREAT | O_EXCL | O_NOFOLLOW`, `0600`), `fsync`, atomic `rename`, and directory `fsync`.
   - If journaling fails, elevation aborts immediately.
2. **Serialized Root Watchdog (`KeepAwakeWatchdog`):**
   - Acquires an exclusive root-owned lock (`/var/run/keepawake-watchdog.lock`, `0600`, `flock`).
   - Rechecks live `IOPMrootDomain` `SleepDisabled` under lock and refuses to arm if already disabled or unreadable.
   - Connects back to the private per-session AF_UNIX control socket, verifies initiating UID, receives the single-use 32-byte random hex stop secret, applies `pmset -a disablesleep 1`, verifies `SleepDisabled == true`, and returns `WatchdogReady` with its PID.
3. **Automatic Rollback Triggers:**
   - **Normal Stop / Quit / Safety Trip / Deadline:** KeepAwake journals `phase: "restoring"`, sends the authenticated `WatchdogStop` frame (verified with constant-time secret comparison), waits for verified `SleepDisabled == false`, and clears the matching journal only after confirmation.
   - **Unexpected App Crash (`SIGKILL`) or Control Channel Loss:** `KeepAwakeWatchdog` monitors the app PID via `kqueue` (`EVFILT_PROC` `NOTE_EXIT`) + periodic `PROC_PIDTBSDINFO` start-time checks + monotonic deadline timer. On any exit, channel drop, deadline, or termination signal, it independently runs `/usr/bin/pmset -a disablesleep 0` with up to 5 bounded retries and verifies `SleepDisabled == false` before exiting.
4. **Startup Dirty-State Inspection & External Baseline Respect:**
   - **Clean (`SleepDisabled == false`, stale journal, dead owner):** Stale journal is cleaned automatically.
   - **Orphaned Override (`SleepDisabled == true`, matching journal, dead owner):** KeepAwake enters `Recovery needed` and blocks new overrides until **Safe Restore Sleep Settings** confirms `SleepDisabled == false`.
   - **Live Owner (`SleepDisabled == true`, live matching owner PID):** Blocks takeover.
   - **External Override (`SleepDisabled == true`, no journal or foreign journal):** KeepAwake **never** silently resets another tool's or admin's setting. Users may either **Keep Existing Setting** (continue with assertion-only protection) or explicitly confirm **Safe Restore Sleep Settings**.

---

## Manual Emergency Recovery

If a simultaneous watchdog crash or power loss leaves system sleep disabled, restore normal macOS sleep behavior immediately from Terminal:

```sh
sudo pmset -a disablesleep 0
pmset -g | grep -i SleepDisabled
```

You can also run `keepawake-cli recover` or use **Settings → Closed-Lid & Safety → Safe Restore Sleep Settings**.
