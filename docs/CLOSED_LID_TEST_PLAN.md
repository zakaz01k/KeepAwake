# KeepAwake — Manual Closed-Lid Hardware Test Plan

> **Important:** Physical closed-lid power behavior **cannot** be verified in automated unit tests or headless CI. Never mark these checks as passed unless each scenario has been executed directly on a physical MacBook with recorded before/after system telemetry.

## Scope & Target Hardware

Execute this plan on each supported hardware class before shipping a release:
- **Apple Silicon MacBook** (M1 / M2 / M3 / M4 series, macOS 14.0+)
- **Intel MacBook** (if targeting Intel laptops, macOS 14.0+)
- **Desktop Mac** (Mac mini / Mac Studio / iMac) for desktop N/A verification (TC-10)

## Pre-Test Preparation & Safety

1. Place the MacBook on a hard, flat, **well-ventilated surface**. Never test inside a sleeve, bag, or backpack.
2. For privileged override test cases (TC-3, TC-4, TC-7, TC-8, TC-9), install a **Developer ID signed** `KeepAwake.app` in `/Applications/KeepAwake.app` owned by `root:wheel` (`chmod -R go-w /Applications/KeepAwake.app`).
3. Record the clean baseline before starting:

```sh
sw_vers
uname -m
sysctl -n hw.model
pmset -g
pmset -g assertions
ioreg -r -k AppleClamshellState -d 4 | grep -E "AppleClamshellState|AppleClamshellCausesSleep|SleepDisabled"
```

Confirm that `SleepDisabled` is `No` / `0` (or absent) before beginning TC-1 through TC-8.

---

## Test Cases

### TC-1: Standard Awake (Mode A) — Idle Sleep Prevention (Lid Open)
- **Setup:** MacBook on AC or battery, lid open, macOS display sleep timer set short (e.g., 2 minutes) or idle sleep active.
- **Steps:**
  1. Open KeepAwake menu bar popover.
  2. Set duration to `1h` and toggle **Prevent System Sleep** ON.
  3. Run `pmset -g assertions` in Terminal.
  4. Leave the Mac idle for 5 minutes (longer than normal display/idle sleep).
  5. Toggle **Prevent System Sleep** OFF.
- **Expected:**
  - Header pill displays `Active` (`Idle sleep prevented • ... remaining`).
  - `pmset -g assertions` shows `KeepAwakeApp` holding `PreventUserIdleSystemSleep` (and `NetworkClientActive` if **Keep Network Active** is ON).
  - System stays awake (SSH / background timer ticks continuously); display may sleep normally.
  - After toggling OFF, `pmset -g assertions` no longer lists any `KeepAwakeApp` assertions.

### TC-2: Native Clamshell Mode (AC + External Display — Zero Privileges)
- **Setup:** MacBook connected to **AC power** and an **external display** (plus external keyboard/mouse if needed by macOS).
- **Steps:**
  1. Open KeepAwake popover and inspect the **Closed-Lid Mode** capability badge.
  2. Toggle **Closed-Lid Mode** ON.
  3. Start a timestamp logger: `while true; do date; sleep 5; done > /tmp/ka-clamshell.log &`.
  4. Close the MacBook lid for 3 minutes.
  5. Open the lid and stop the session.
- **Expected:**
  - Capability badge displays **Native Clamshell**.
  - **No** administrator consent sheet or password prompt appears.
  - `pmset -g` shows `SleepDisabled` remains `0`/absent.
  - `/tmp/ka-clamshell.log` shows uninterrupted 5-second entries throughout the 3-minute closed-lid interval.

### TC-3: Privileged Closed-Lid Override Without External Display (AC Power)
- **Setup:** MacBook on **AC power**, **no** external display attached, signed `/Applications/KeepAwake.app` installed.
- **Steps:**
  1. Verify Closed-Lid capability badge displays **Admin Override** (locked).
  2. Toggle **Closed-Lid Mode** ON.
  3. Inspect the **Enable Closed-Lid Override?** consent sheet (exact `pmset -a disablesleep 1` / `0` commands, ventilation warning, watchdog note).
  4. Click **Authorize & Enable** and complete the native macOS admin authentication prompt.
  5. Run `pmset -g | grep -i SleepDisabled` and verify `KeepAwakeWatchdog` is running (`pgrep -fl KeepAwakeWatchdog`).
  6. Start a continuous background job: `keepawake-cli run --name "Lid Test" -- sh -c 'for i in $(seq 1 36); do date >> /tmp/ka-lid-ac.log; sleep 5; done'` (or standalone timer loop).
  7. Close the MacBook lid for 3 minutes.
  8. Open the lid, verify continuous timestamps in `/tmp/ka-lid-ac.log`, then turn **Closed-Lid Mode** OFF.
  9. Re-run `pmset -g | grep -i SleepDisabled`.
- **Expected:**
  - While active: Header shows `Active` (`Closed-Lid Override Active`), menu bar shows the Closed-Lid eye-with-bar silhouette, `SleepDisabled` is `1`.
  - Background workload runs continuously while lid is closed with zero 3-minute gap.
  - After stopping: `SleepDisabled` is verified back to `0`/absent, `KeepAwakeWatchdog` has exited, and `~/Library/Application Support/KeepAwake/recovery-state.json` is removed.

### TC-4: Closed-Lid Override on Battery + Low Battery Auto-Release
- **Setup:** MacBook unplugged (on battery power), no external display, Battery Protection set to Warning `current + 2%` and Auto-Release `current - 1%` (or test at actual low battery).
- **Steps:**
  1. Enable **Closed-Lid Mode** with admin authorization.
  2. Verify warning banner appears when charge crosses Warning %.
  3. Allow battery to discharge to Auto-Release %.
- **Expected:**
  - At Warning %: banner displays `Low battery`, session remains active.
  - At Auto-Release %: KeepAwake automatically terminates the session (`StopReason.battery`), restores `SleepDisabled = 0`, releases IOKit assertions, and does NOT auto-restart.

### TC-5: Authorization Denied / Ad-Hoc Build Fallback (`Limited`)
- **Setup:** MacBook without external display. Run either:
  - Case A: Signed app, click **Cancel** in consent sheet or macOS auth prompt.
  - Case B: Local ad-hoc `dist/KeepAwake.app` build.
- **Steps:** Attempt to enable **Closed-Lid Mode**.
- **Expected:**
  - `SleepDisabled` remains `0`/absent.
  - In Case A (Cancel in consent sheet): prior state is preserved cleanly.
  - When falling back to assertion-only (`authorizationDenied` / `untrustedHelper`): header displays `Limited`, Closed-Lid badge displays `Limited`, visible warning states `"Closing the lid may still put this Mac to sleep."`, and `recovery-state.json` is clean.

### TC-6: Mid-Session External Display / AC Disconnect
- **Setup:** Active Native Clamshell session (TC-2) or active Privileged Override session (TC-3).
- **Steps:**
  1. While in Native Clamshell, unplug external display (keep AC connected). Verify KeepAwake downgrades to `Limited` (`assertionOnly`) and **never** silently prompts or elevates.
  2. While in Privileged Override, connect external display + AC. Verify KeepAwake cleanly restores `SleepDisabled = 0` before switching to `Native Clamshell`.

### TC-7: Crash Recovery (`SIGKILL` Watchdog Verification)
- **Setup:** Active Privileged Closed-Lid Override session (TC-3) with `SleepDisabled = 1` and `KeepAwakeWatchdog` running.
- **Steps:**
  1. Verify `recovery-state.json` exists in `~/Library/Application Support/KeepAwake/`.
  2. Terminate KeepAwake abruptly: `kill -9 $(pgrep -x KeepAwakeApp)`.
  3. Wait 3 seconds and inspect `pmset -g | grep -i SleepDisabled` and `pgrep -fl KeepAwakeWatchdog`.
  4. Relaunch `KeepAwake.app`.
- **Expected:**
  - `KeepAwakeWatchdog` detects app exit via `kqueue`, automatically runs `/usr/bin/pmset -a disablesleep 0`, verifies restoration, and exits cleanly.
  - On relaunch, KeepAwake detects the stale `recovery-state.json` with confirmed `SleepDisabled = 0` and dead owner, cleans up the journal, and enters `Inactive` (`idle`).

### TC-8: Manual Safe Restore (UI & CLI)
- **Setup:** Simulate an orphaned override (or verify Recovery UI when `SleepDisabled = 1` with matching orphaned journal).
- **Steps:**
  1. Launch KeepAwake -> confirm `Error` (`Recovery needed`) banner appears with **Safe Restore Sleep Settings**.
  2. Trigger restoration via either the UI button or `keepawake-cli recover`.
  3. Authorize the fixed restore operation.
- **Expected:**
  - `SleepDisabled` returns to `0`, journal clears, and status returns to `Inactive`.

### TC-9: Pre-Existing External `SleepDisabled = 1`
- **Setup:** KeepAwake quit; manually run `sudo pmset -a disablesleep 1` in Terminal (no KeepAwake journal present).
- **Steps:**
  1. Launch KeepAwake.
  2. Observe status and recovery options.
  3. Test **Keep Existing Setting** (explicit acknowledgment) -> start Standard Awake -> stop Standard Awake -> verify `SleepDisabled` is STILL `1` (not silently reset!).
  4. Clean up manually with `sudo pmset -a disablesleep 0` (or explicit **Safe Restore Sleep Settings**).
- **Expected:**
  - KeepAwake never silently mutates an externally owned `SleepDisabled = 1` setting.

### TC-10: Desktop Mac Hardware Check
- **Setup:** Mac mini / Mac Studio / iMac (no internal battery / clamshell sensor).
- **Steps:** Launch KeepAwake and open popover + Settings.
- **Expected:**
  - **Closed-Lid Mode** is disabled with badge `Desktop N/A` (`This Mac has no lid.`).
  - **Power Source** reads `AC Power`; **Only While Charging** and battery thresholds are disabled with hardware explanation.
  - Standard Awake, Smart Awake, Thermal Monitoring, and Safe Restore remain fully functional.

---

## Mandatory Post-Test Cleanup

After finishing all manual hardware tests, always verify normal sleep behavior is restored:

```sh
pmset -g | grep -iE "sleep|SleepDisabled"
ls -la ~/Library/Application\ Support/KeepAwake/
```

If `SleepDisabled` still reads `1`, immediately run:

```sh
sudo pmset -a disablesleep 0
```
