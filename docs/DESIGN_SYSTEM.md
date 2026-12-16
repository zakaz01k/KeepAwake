# KeepAwake design system

Native SwiftUI for macOS 14 and later. All interface copy is English. The menu bar answers three questions at a glance. Is sleep prevention working? What is keeping the Mac awake? When will it stop?

## Visual language

Use a single graphite panel with an open header, inset controls, a compact instrument readout and a quiet action bar. The eye in the header shares its silhouette with the menu bar item. Reserve the brightest emerald for confirmed protection. A preference being enabled is insufficient evidence of protection. Avoid decorative gradients, colored tile collections, pulsing lights and shadows on individual rows.

### Color and materials

Use sRGB. Hex values are opaque unless an alpha is specified. Start in dark appearance for app-owned content. Support light appearance with the same geometry and semantic roles. Keep the system menu bar, system authorization dialog and native window chrome under macOS control.

| Role | Dark | Light | Use |
| --- | --- | --- | --- |
| Panel | `#14171B` | `#F5F7F9` | Material backing and opaque fallback |
| Card | `#21252B` | `#FFFFFF` | Controls and monitoring |
| Inset | `#191D22` | `#EDF1F5` | Code samples, progress track, process list |
| Raised | `#2B3037` | `#E9EDF2` | Hover, selected neutral segments |
| Pressed | `#343941` | `#E1E6EB` | Deepest interaction change |
| Ink | `#F4F6F8` | `#171C21` | Titles, labels, numerical values |
| Secondary | `#C1C9D2` | `#404C58` | Descriptions, inactive symbols |
| Detail | `#AEB9C6` | `#4A5865` | Metadata, time units, PIDs |
| Active | `#54E5AE` | `#006343` | Confirmed awake |
| Limited | `#FFD080` | `#7C4800` | Partial protection, warning |
| Error | `#FF9397` | `#A02134` | Failure, recovery, critical thermal state |
| Inactive | `#BEC9D7` | `#44505D` | Idle, intentionally paused |
| On active fill | `#10261F` | `#FFFFFF` | Text on a solid active action |
| Rule | `rgba(255,255,255,0.09)` | `rgba(23,28,33,0.12)` | Decorative boundaries |
| Top highlight | `rgba(255,255,255,0.15)` | `rgba(255,255,255,0.80)` | Upper card edge only |
| Control outline | `#929EAB` | `#62707F` | Required control boundary in custom widgets |

- Layer `.ultraThinMaterial`, then `rgba(20,23,27,0.94)` in dark or `rgba(245,247,249,0.96)` in light. Apply once at the root. Use opaque card fills above it. Under Reduce Transparency, replace both layers with Panel. Under Increase Contrast, use opaque fills, Ink for Detail and Control outline for meaningful separators.
- Use continuous 12 pt corner radii for cards, 10 for banners and code wells, 6 for icon badges, capsule ends for status. Draw the rule with `strokeBorder` at `1 / displayScale` pt, 0.5 pt at 2× and 1 pt at 1×. Clip the highlight to the top edge and replace the corresponding rule there. Align rectangular edges to device pixels. Keep the native popover shadow. Only floating in-panel surfaces may add black at 14% alpha, 6 pt blur, y offset 2 pt.
- A state pill uses the opaque state color for glyph and text over Card mixed with 10% of that color in sRGB. A banner uses an 8% mix, Ink body and a state-colored icon and title. Keep these backgrounds fixed on hover. Never attenuate the entire text group for disabled controls. Give the unavailable reason in Detail.
- Target at least 4.5:1 for text including small metadata, 3:1 for functional graphics and focus outlines. On the Pressed surface, the minimum computed text contrast across Ink, Secondary, Detail and the four states is 5.46:1 dark and 5.82:1 light. Recheck actual composited controls, focus rings and vibrancy against white and black desktops.

### Metrics and type

All dimensions below are points at the standard text size. Heights are minima unless explicitly fixed. Use a 2 pt fine increment and spacing steps of 4, 6, 8, 10, 12, 14, 16, 20, 24 and 32. Use 4 within text groups, 8 between related controls, 10 between popover blocks, 12 inside cards and 24 around window content. Follow SF Pro optical sizing via the system font. Use default tracking and natural line heights with the following minimum line boxes.

| Role | Size / line box | Weight and treatment |
| --- | --- | --- |
| Window section title | 20 / 26 | Semibold |
| KeepAwake wordmark, sheet title | 16 / 21 | Semibold |
| Primary readout | 14 / 18 | Medium, tabular digits |
| Control label and body | 13 / 17 | Medium for labels, regular for prose |
| Section label, action, sub-status | 12 / 16 | Semibold for section labels, regular otherwise |
| Badge, metadata, hint | 11 / 14 | Medium for badges, regular otherwise |
| Timer, command, PID | 13 / 17 or 11 / 14 | SF Mono regular, tabular digits |

Use title case for settings and buttons, sentence case for explanations. Render SF Symbols at 13 pt medium in a 16 pt optical box, hierarchical for neutral icons and monochrome for state glyphs. Use palette rendering only when the secondary layer is decorative. Supply a plain equivalent for unavailable symbols. Hide purely decorative symbols from VoiceOver.

## Status model

Follow the [session and recovery contracts](ARCHITECTURE.md). SessionManager owns a single session. A smart session can contain many tracked tasks. For incompatible switches show “End the current session first” and offer **End Session**. Never switch modes or extend a hard deadline implicitly.

Resolve one presentation snapshot for the menu item, header, controls, monitoring and diagnostics. Keep requested preferences, confirmed assertions, confirmed override, task references and safety signals separate. A refreshed timestamp belongs to the same snapshot as its values. Do not infer sleep prevention from a tracked PID, a checked switch or a successful authorization prompt.

| Priority | Header pill and glyph | Condition and example sub-status |
| --- | --- | --- |
| 1 | Error · `exclamationmark.octagon.fill` | Unrestored override, failed restoration, critical thermal state or failed core operation. “Recovery needed” or “Critical thermal state” |
| 2 | Limited · `exclamationmark.triangle.fill` | Low battery, serious thermal state, partial assertion coverage or requested lid protection without confirmed support. “Idle sleep only • Lid may sleep” |
| 3 | Active · `checkmark.circle.fill` | A confirmed effective session. “Closed-Lid Override Active”, “Native clamshell in use” or “Idle sleep prevented • 01:24 remaining” |
| 4 | Inactive · `circle` | No effective session. “System sleep allowed”, “Stopped • Connect power” or “Waiting for a tracked process” |

During initial inspection use a neutral “Checking…” label and “Reading sleep settings”. Show no green state until the read completes. If verification fails, surface “Unable to verify sleep settings” and a retry action. While changing a setting, retain the last confirmed value and replace its trailing control with a small progress indicator in the same slot. Never mask a failure with a success timer. A secondary failure such as login registration stays inline with the affected setting.

## Menu bar popover

Use `MenuBarExtra` with `.menuBarExtraStyle(.window)` and a custom template image. Content width is **352**, with 14 pt side insets and a **324** pt content column. Use 12 pt top and 10 pt bottom insets. The native container owns its outer shape. Arrange these blocks vertically with 10 pt gaps.

| Block | Standard height | Alignment |
| --- | ---: | --- |
| Header | 44 | Mark left, two text lines, pill top right |
| Safety banner | 0 when absent, 76 minimum when visible | Omit its gap when absent |
| Power controls | 214 | Five rows measuring 38, 50, 50, 38, 38 |
| Session Duration | 50 or 74 | Caption, segmented picker, optional timer |
| System Monitoring | 142 | Caption, two rows of cells |
| Smart Awake | 54 collapsed | Disclosure, description and switch |
| Footer | 36 | Top hairline and three buttons |

The collapsed, banner-free panel measures 612 pt, or 636 with a timer. Cap height at the lesser of 760 pt and the current screen’s visible height minus 24 pt. Measure against the screen hosting the menu item. Keep header and footer visible, scroll only the middle column when needed and reveal a newly focused row. Keep safety first in that column and scroll it into view on a new critical event. On a short screen or at large text sizes, allow the header to scroll too if less than 160 pt remains for content. No nested scrolling inside the panel.

### Header

Place a 32 × 32 graphite eye mark at x 14, centered vertically. Start the text stack at x 56. Line one contains **KeepAwake**, at least 8 pt of flexible space, then a 21 pt high status capsule with 7 pt horizontal padding, a 10 pt glyph and 4 pt gap. The second line spans the full 282 pt text column, 3 pt below the first. Use Secondary and tabular digits. Keep the pill in place as time changes. Wrap explanations before shortening a warning. If necessary move the pill beside the mark on a separate line.

### Safety and recovery

One conditional banner occupies the full column. Use 10 pt padding, a 16 pt leading symbol, 8 pt gap, a 13 pt semibold heading, a 12 pt explanation and a leading action below it with 6 pt separation. Permit all text to wrap. Render only these causes. If several apply, display recovery first, then critical heat, serious heat and low battery, with each additional cause on a separate line in the same banner.

| Trigger | Copy and action |
| --- | --- |
| Dirty `SleepDisabled` outside a valid override session | **Recovery needed** · “System sleep may still be disabled.” Show **Safe Restore Sleep Settings**. Block new overrides until a fresh read confirms restoration. |
| Serious thermal state | **Mac is running hot** · Show “Awake session released” only after release succeeds. Otherwise show “Sleep prevention is still active” and **End Session** when applicable. |
| Critical thermal state | **Critical thermal state** · Show “Releasing sleep prevention…” during an actual release, then its result. Expose **View Logs** on failure and the restore action if dirty. |
| Battery at or below warning threshold on battery power | **Low battery** · “23% remaining • Auto-release at 20%” using live values. Offer **End Session** while active. At the release threshold, show the confirmed outcome. |

On restore, show the current setting, explain that this changes system-wide sleep policy and display `pmset -a disablesleep 0` in a selectable code well. For an ambiguous KeepAwake intent, require deliberate confirmation. For a live owner, block takeover. For a foreign or missing journal, explain that another tool may own the setting and offer **Keep Existing Setting** for acknowledged assertion-only use. Never reset a pre-existing override automatically. Keep **Cancel** available before execution. During restoration use “Restoring…” and prevent duplicate actions. Clear recovery only after readback confirms `SleepDisabled = 0`. On denial, timeout or mismatch keep **Retry** and **View Logs** accessible. A valid, owned override alone never triggers recovery.

### Power controls

A single Card has 12 pt side padding. Each row contains a 24 × 24 neutral Raised symbol badge, 8 pt gap, flexible text stack, 8 pt gap and a 40 pt trailing slot for a native small switch. This leaves 220 pt for text. Inset dividers start at the label edge, 44 pt from the card’s leading edge, and end 12 pt from its trailing edge. Overlay dividers inside row bounds. Use one native `Toggle` per row with a full-row hit area. Avoid a second tap handler. Increase height to fit a secondary line when needed.

| Label | Symbol | Behavior and detail |
| --- | --- | --- |
| Prevent System Sleep | `moon.zzz` | Mode A. Request idle system sleep prevention. Help reads “The display can still sleep.” Show this switch on for a confirmed standard session. Show the owning mode for closed-lid or Smart Awake sessions. |
| Closed-Lid Mode | `laptopcomputer` | Mode B. Show a capability badge on line two. Open consent before any privileged change. |
| Keep Network Active | `network` | Detail “For network clients • Best on AC”. Help and accessibility hint read “Requests NetworkClientActive for connected clients. On battery it may only prevent idle sleep. Connectivity can still drop.” |
| Only While Charging | `powerplug` | Explain “Requires external power, including when fully charged.” On unplug, show the actual release result. Block new starts on battery or unknown laptop power. Require a fresh start after reconnection. |
| Launch at Login | `arrow.clockwise` | Reflect `SMAppService` registration. For pending approval show “Approval required” with **Open Login Items**. Recheck on return. |

Closed-lid badges use 11 pt medium type, 6 pt horizontal and 2 pt vertical padding. **Native Clamshell** indicates a verified compatible external setup. **Admin Override** indicates an available privileged route, with a lock until verified active. **Limited** means assertion-only coverage and requires the visible hint “Closing the lid may still put this Mac to sleep.” **Desktop N/A** disables the switch with “This Mac has no lid.” Use **Checking…** or **Unknown** for missing evidence. Re-evaluate on display, power or hardware changes. Never upgrade from native operation to a privileged override automatically.

### Session Duration

Use a 16 pt section label, 6 pt gap and 28 pt native segmented `Picker` with four equal 81 pt segments. Display **1h**, **4h**, **8h**, **∞** with spoken values “1 hour”, “4 hours”, “8 hours”, “Unlimited”. Keep selection neutral so it cannot imply that a session has started. Selecting a preset while idle prepares the next manual session. Lock the picker during a live session and explain “End the current session to change its duration.” For custom CLI deadlines, display the actual remaining time without selecting an inaccurate preset. Settings owns the initial default.

For a timed manual session add 8 pt space and a 16 pt line with a 3 pt high rounded progress track, 8 pt gap and trailing “01:24 remaining”. Fill from leading edge by the remaining fraction clamped to 0…1. Use `H:MM:SS` for an hour or more and `MM:SS` below it. Reserve the widest formatted value. Derive time from the session deadline on each refresh and after wake. At zero show “Ending…” until release is confirmed. For Unlimited or idle, remove the whole timer line. Avoid duplicate VoiceOver announcements from the header and timer.

### System Monitoring

Use 16 pt title, 6 pt gap, then a 324 × 120 Card split by inset rules into four 162 × 60 cells. Each cell has 10 pt horizontal padding. Center a 14 pt Detail caption and 18 pt value line vertically with a 4 pt gap. Place a 13 pt symbol and 5 pt gap on the caption line. Keep 142 pt available for the value. Switch to a vertical list if the widest value or label no longer fits.

| Cell | Presentation |
| --- | --- |
| Battery Percentage | Dynamic `battery.0percent` through `battery.100percent` in supported quarter steps or a charging bolt. Show “89% • Charging”, “64% • On Battery”, “100% • Charged” or “82% • On AC”. Use 12 pt tabular type for this combined value. Preserve actual 0% and 100%. Never substitute 0% for unavailable data. On desktop show **Power Source** and “AC Power” when confirmed. |
| Thermal State | `thermometer.medium` and the reported `ProcessInfo.ThermalState` translated to “Nominal”, “Fair”, “Serious” or “Critical”. Keep Nominal and Fair neutral. Pair Serious with amber and Critical with coral. Never synthesize a temperature. |
| Session Uptime | `clock` and SF Mono “01:07:42” or “Idle”. Use elapsed session time, keep hours above 99 and never wrap at midnight. |
| Active Processes | `list.bullet` and “2 tracked” with a trailing disclosure chevron. The whole cell is one button. Its help reports a separate count such as “3 KeepAwake assertions”. Activate to expand Smart Awake and focus its list or picker. |

Display “Unavailable” for a missing sample and report the last successful check in help. On a desktop without a battery, disable charging policy and battery thresholds with a hardware explanation. Keep thermal monitoring available.

### Smart Awake and active processes

The 324 pt card header uses 12 pt side insets, a leading 12 pt disclosure chevron, an 8 pt gap, a two-line label and an independent small switch. Title **Smart Awake**. Supporting text “2 tracked • 1 min grace” or “No tracked processes”. The switch controls automatic protection. Disclosure controls visibility only. Both entry points share one expansion state.

- In the expanded area, add a rule, 10 pt padding, and a summary such as “2 tracked tasks • 3 assertions”. Explain “Releases 1 minute after the last task ends.” During grace, use “Releasing in 00:37” with a reserved digit width. A new qualifying task cancels the visible countdown. Keep any Limited warning visible. A hard deadline or safety trip takes precedence over grace.
- Stack 44 pt minimum rows with 6 pt gaps. Use a compact neutral name capsule such as **Codex**, **T3 Code** or **swift build**, then a second line such as `PID 4821 · 00:12:08`. Place **Finish** at the trailing edge with a 52 pt minimum slot. A manual token without a PID shows “Manual” and elapsed time. Use stable task IDs. Middle-truncate long names, expose the full name in help and VoiceOver, and exclude command arguments and environment variables.
- **Finish** ends tracking of that task only. Its help reads “Stop tracking without quitting the process.” If it is a CLI-owned task, explain the resulting loss of protection before detaching. Return focus to the next row or the add button. Do not conflate process termination with releasing an assertion.
- Show up to three rows initially. **Show All (N)** opens the complete list in the process sheet. Keep **+ Track Process** visible at the end using the `plus` symbol. With zero tasks show “Track a process to keep your Mac awake while it runs.” Omit empty chips and placeholder PIDs.

### Footer

Use a full-width top rule, 6 pt top padding and 30 pt high controls. Fit three borderless buttons in widths 110, 88 and 122 with 2 pt gaps. Pair 12 pt symbols with 12 pt titles and 4 pt spacing. Use `gearshape` **Open Settings** (⌘,), `doc.text.magnifyingglass` **View Logs** (⌘L) and `power` **Quit KeepAwake** (⌘Q). Apply a neutral hover fill. When labels no longer fit, stack full-width labeled buttons.

Quit help reads “Release KeepAwake assertions and restore any active override before quitting.” During shutdown show “Restoring sleep settings…” when applicable. On failed verification present **Retry Restore**, **Cancel Quit** and a separately confirmed **Quit Anyway** with the unresolved setting plainly identified. Preserve the recovery record on unresolved exit.

## Secondary windows

Use a SwiftUI `Settings` scene and a single `Window("Logs & Diagnostics", id: "logs")`. Raise existing windows, remember their frames within the visible screen and restore the last selected pane. Use `SettingsLink` and `openWindow(id:)` from the popover. Present authorization and process selection in a stable window hierarchy so the menu bar panel can dismiss without abandoning the operation. Return keyboard focus to the initiator when it still exists.

### Settings

Default content size 780 × 536, minimum 680 × 440. Use a native `NavigationSplitView` with 212 pt preferred sidebar, 192 pt minimum, 236 pt maximum. Allow two-line sidebar labels. Use a 16 pt icon, 8 pt gap and 32 pt minimum row height. Keep the title bar native. Give the scrollable detail pane 24 pt margins, a 20 pt heading, 16 pt between groups and 12 pt card padding. Use `Form` with grouped styling or `LabeledContent` with aligned trailing controls. Let macOS draw the form background when using native groups. Avoid double card borders.

| Pane and symbol | Content in reading order |
| --- | --- |
| General · `gearshape` | **Launch at Login** mirrors the popover. **Default Duration** uses the four full preset names. **Menu Bar Icon Style** offers “Outline” and “Solid” with actual 18 pt previews of all states. **Notifications** shows authorization state, a user-initiated request and **Open System Settings** when denied. Never hide in-app safety messages. |
| Closed-Lid & Safety · `laptopcomputer` | Lead with a capability card showing Mac type, lid availability, external display, external power, input readiness if observable, effective route, last verified sleep setting and watchdog state. Unknown values stay explicit. **Closed-Lid Authorization** offers “Native Only” or “Ask Before Override”. Choosing a policy grants no privilege. Follow with battery and thermal controls and a dedicated recovery group. |
| Smart Awake & AI Agents · `terminal` | **Smart Awake**, **Auto-Release Delay** (30s default / 1m / 2m / 5m), **Track Child Processes**, tracked list, **+ Track Process** and CLI setup. Explain whether children can extend a session after the parent exits. Show the configured delay in the popover using the same source of truth. |
| Session History · `clock.arrow.circlepath` | Newest completed session first, grouped by local day. Show mode, tabular duration, trigger, end reason and local start timestamp. Empty copy reads “Completed sessions will appear here.” |

**Safety controls.** Start with a 25% warning, a 20% release threshold and thermal release enabled at Critical. Serious triggers a warning. Use paired integer fields with a percent suffix and steppers for **Warning Level** and **Auto-Release Level**. Require `0 ≤ auto-release < warning ≤ 100`. Keep the last valid pair active during editing. Show “Auto-release must be below the warning level.” beside invalid input. Explain the actual cutoff behavior of **Thermal Auto-Release**, including any mandatory critical protection enforced by the engine. Keep the recovery group visible even on desktops. Place **Safe Restore Sleep Settings** above the exact rollback command and last verification result. Use a prominent native button only while recovery is needed. Disable it with “Sleep settings verified” when already restored. Allow a fresh check via **Refresh**.

**CLI setup.** Label a selectable, horizontally scrollable code well “Run a command with KeepAwake”. Show the syntax `keepawake-cli run -- …` separately from the copyable examples. Use `keepawake-cli run -- codex` for Codex and `keepawake-cli run -- swift build` for Terminal or the T3 Code integrated terminal. Add **Copy Command** with a 1.5 s “Copied” confirmation in the same slot. Explain “The session follows the command until it exits.” Identify missing CLI availability with setup guidance. Never execute a command on copy.

**Process picker.** Use a 520 × 440 sheet with 20 pt margins. Place **Track Process** above a search field for name or PID, then a native single-selection table with 32 pt rows and columns Name, PID and Status. Include already tracked items with a disabled “Tracked” state and a clearly labeled current-tasks view for **Show All**. Keep selection stable during refresh. Revalidate process identity on submit to handle exits and PID reuse. Show “Process ended. Select another process.” on a stale selection and “No matching processes” for empty search. Use **Cancel** and **Track** at bottom right. Enable Track only for a valid, accessible selection.

**History rows.** Use 56 pt minimum rows. Align mode left and duration right on line one. Put trigger and end reason on line two, e.g. “Codex • Process exited”, with the timestamp trailing. Wrap into a third line on narrow widths. Expose absolute start and end dates with time zone in row details. Keep history separate from diagnostic log clearing.

### Logs & Diagnostics

Default 880 × 560, minimum 640 × 420. Use a native unified toolbar and 16 pt content margins. Keep **Copy Diagnostics**, **Export Logs…** and **Clear Logs…** distinct. Move the last two into a labeled overflow menu when space runs out.

1. Pin a compact snapshot card above the log list. Use two columns, 12 pt padding, 8 pt row gaps and a **Refresh** button. Include the last successful update, IOKit assertion types and counts owned by KeepAwake, `pmset` sleep status, lid capability, power source, thermal state and watchdog availability. Mark stale or permission-denied values. Refresh when the window opens, on relevant changes and on explicit request.
2. Place an **All / Info / Warning / Error** segmented control beside a search field with ⌘F and a **Subsystem** menu. Wrap the field to the next line under compression. Combine filters with AND. Match visible messages and subsystem names case-insensitively. Provide **Reset Filters** when nothing matches.
3. Use a native `Table` with 30 pt rows. Align `HH:MM:SS.SSS` in a 104 pt column, severity glyph and word in 84 pt, neutral subsystem tags in 108 pt and message in the flexible remainder. A selected row reveals selectable, wrapped detail with an absolute timestamp. Follow live entries only while already at the newest edge. Otherwise offer **Show New Entries** without moving the selection.
4. Copy a redacted capability snapshot. Export filtered entries through a save panel showing the entry count. Omit secrets, raw command arguments, environment values, task labels and executable paths from both actions. Report success or failure inline. **Clear Logs…** explicitly confirms deletion of all local diagnostics, even when filtered. Preserve history and recovery state. Distinguish “No log entries” from an unavailable log store.

### Closed-Lid authorization

Use an app-owned 480 pt wide sheet with 24 pt margins, 16 pt section gaps and a 32 pt lock badge beside the title. When initiated from the menu bar, use a persistent host window such as Closed-Lid & Safety. If the sheet would exceed the visible frame, scroll its body and pin its buttons. Present this explicit consent before the macOS authentication dialog.

| Element | English copy |
| --- | --- |
| Title | **Enable Closed-Lid Override?** |
| Scope | “Without a compatible external display setup, idle sleep prevention alone may not keep this Mac awake when you close the lid. This override changes a system-wide power setting and requires an administrator.” |
| Selectable command | `pmset -a disablesleep 1` |
| Amber warning | **Keep your Mac ventilated.** “An awake Mac can heat up and drain its battery. Never put it in a bag or backpack while this override is active.” |
| Rollback | “When the session ends, KeepAwake requests restoration and checks the result.” Show `pmset -a disablesleep 0` on its own line. |
| Watchdog | “The watchdog attempts to restore sleep if KeepAwake stops unexpectedly. If restoration cannot be verified, use Safe Restore Sleep Settings.” |
| Buttons | **Cancel** on the left of **Authorize & Enable**, 8 pt gap, trailing alignment |

Show the watchdog explanation before authorization when a trusted helper is available. Report “Armed” only after a verified acknowledgment. Gate privileged activation on verified prerequisites, including a working recovery path. If unavailable, replace it with “Automatic recovery unavailable. Override cannot be enabled.” Offer **View Logs** and **Cancel**. Never promise recovery after every failure. Do not present this route as native clamshell support.

Escape cancels. Initial focus is on Cancel. Require explicit activation of **Authorize & Enable**. Do not bind a global Return shortcut to escalation. Hand credential entry to macOS. Cancel or denial leaves the global sleep setting unchanged. If the engine retains standard assertions, show Limited with the lid warning. If the whole start was canceled, return to the prior state. Recheck the setting after the operation. Show “Closed-Lid Override Active” only after successful verification. If the write may have succeeded but verification fails, enter recovery. Avoid repeating authentication prompts automatically.

## Icon construction

### AppIcon.icns

Use one geometric eye with a centered signal pupil. Draw the master in a 1024 × 1024 sRGB coordinate space with origin at the upper left. Flip the Core Graphics context once if it uses a bottom-left origin. Preserve the alpha outside the tile.

1. Draw an 824 × 824 continuous-corner square at (100, 100), radius 185. Use a vertical two-stop graphite fill from `#2B3139` to `#14181D`. Add a 4 px inset rim in white at 10% and a top arc at 18%. Use the macOS icon template shadow once at export, with no glow behind the square.
2. Draw the eye centerline using `M 214 512 C 300 376 407 322 512 322 C 617 322 724 376 810 512 C 724 648 617 702 512 702 C 407 702 300 648 214 512 Z`. Use a 52 px stroke, round joins and `#54E5AE`. Leave the interior graphite.
3. Fill a circle centered at (512, 512), radius 97, with `#54E5AE`. Inset a graphite circle of radius 39 at the same center. This creates a clear axis of symmetry, with 67 px of space above and below the pupil before the inner edge of the stroke.
4. Render directly at 16, 32, 128, 256 and 512 pt, each at 1× and 2×, then package the ten standard iconset entries with `iconutil -c icns`. At 16 and 32 physical pixels, omit the rim and pupil cutout, snap the eye stroke to 1 and 2 px respectively, and optically center the solid pupil. Inspect Finder, Spotlight and the 32 pt popover mark at actual size.

### Menu bar template

Use an 18 × 18 pt transparent square with a common 16 × 16 pt optical area. Draw alpha-only artwork and set `NSImage.isTemplate = true`. Never import the colored tile. Supply 18 and 36 px representations. In the same top-left coordinate system, use `M 1.5 9 Q 9 -1 16.5 9 Q 9 19 1.5 9 Z` with round joins, 1.5 pt at 2× and a pixel-aligned 1 pt variant at 1×. The quadratic extremes are y 4 and 14. Keep the same image size as states change.

| State | Monochrome drawing |
| --- | --- |
| Inactive | Hollow eye, no pupil, diagonal slash from (3, 15) to (15, 3) with a clear knockout on each side |
| Active | Eye outline with a filled pupil of radius 2.5 at (9, 9) |
| Closed-Lid | Active eye shifted 1 pt up, plus a 1.5 pt horizontal lid bar from (4, 16) to (14, 16) with round caps |
| Limited | Hollow eye with a central 2 pt dot and a detached 4 pt dash underneath at y 16 |
| Error | Hollow eye containing a centered exclamation stroke from y 6 to 9 and a separate dot at y 11.5, with no pupil |

For the Solid preference fill the eye and reverse interior details to transparency. Preserve the exterior lid bar, warning dash and inactive slash. Use the same state priority as the header, with Closed-Lid replacing Active only when that route is verified. Tooltips and accessibility labels include the state and actual reason, for example “KeepAwake, Limited, lid may sleep”. No animation or colored status dots in the menu bar.

## SwiftUI behavior and accessibility

- Maintain one observable presentation model on the main actor. Map capability and assertion events to stable semantic states. Use explicit bindings for async toggles so a requested write cannot appear as a confirmed result. Key task rows by persistent task ID and the window scenes by stable IDs.
- Use `@Environment(\.displayScale)` for hairlines, `@ScaledMetric` for symbol and spacing metrics, semantic text styles with the standard sizes above as references, and `.monospacedDigit()` or `.system(.body, design: .monospaced)` for changing values. Respect Dynamic Type where available and macOS text-size preferences. Test at default, 125%, 150% and 200%. Allow row growth with `.fixedSize(horizontal: false, vertical: true)`, and use `ViewThatFits` to switch dense rows to stacked labels and controls. Never shrink safety text to fit.
- Update visible timers with a shared one-second `TimelineView` schedule. Stop display-only ticks when hidden. Derive all readouts from the same clock sample. Use fixed numeral placeholders for maximum widths and a trailing alignment guide. Never animate digit changes, recalculate whole-window width or announce every tick.
- Respect Full Keyboard Access. Traverse actions in visual order with Tab and Shift-Tab, use Space for switches and buttons, arrow keys in pickers and lists, and Escape for the topmost sheet or popover. Preserve native focus rings with at least 3 pt clearance. Use a 28 × 28 minimum target for compact actions and the full row for toggles. Give disclosure buttons an expanded or collapsed value.
- Combine a monitoring caption and value into one accessible element. Keep buttons independently reachable. Use labels such as “Prevent System Sleep, on”, “Battery, 89 percent, charging”, “Active Processes, 2 tracked, expand” and “Finish tracking Codex, process 4821”. Let native controls supply role and checked state once. Provide accessible reasons for disabled options outside the disabled control. Read “Unlimited” for ∞. Speak timer units as words on request.
- Announce a new critical condition or failed restoration once. Keep focus on the current control unless it disappears or a modal decision is required. Under Differentiate Without Color, retain text and shaped status glyphs. Never rely on tint, hover or a tooltip alone for a safety decision.
- Use `.easeOut(duration: 0.18)` for hover and state fills and `.spring(duration: 0.22, bounce: 0)` for disclosure height. Crossfade the chevron in 0.18 s. Animate only the affected component. Keep native switch and sheet motion. Under Reduce Motion, remove custom movement and update immediately. Insert critical messages immediately in all modes.

## Acceptance checks

Validate on native macOS 14 and a newer supported release before sign-off. These are implementation checks, not a claim of rendered verification.

- At 1× and 2×, inspect both appearances, bright and dark wallpapers, Reduce Transparency, Increase Contrast and menu bar selection. Verify actual contrast, single-pixel rules and all five template silhouettes. Check the footer at 352 pt and large text sizes.
- Exercise idle, active, limited, error, native clamshell, verified override and unknown hardware. Disconnect an external display and power while active. Confirm that the header, badge, menu item and diagnostics agree and privilege changes require consent.
- Test a desktop Mac, battery readings of 0%, 100% and missing, a plugged-in full battery, all four thermal states, simultaneous low battery and dirty recovery, denied authorization, failed readback and a successful retry.
- Check no tasks, a very long process name, repeated process names with different PIDs, process exit during selection, multiple tasks in one session, grace cancellation and a CLI task without a PID. Verify **Finish** preserves the running process.
- Run the timer through 1:00:00, 59:59, 00:01, expiry, sleep and wake. Verify stable columns and no layout movement per tick. Test Unlimited and uptime beyond 99 hours. Confirm that safety stops require a fresh start.
- Complete the entire flow with keyboard and VoiceOver, including consent cancellation, recovery, history, filtered export, clearing diagnostics and shutdown with an unresolved override. Test with Reduce Motion and verify that critical text remains reachable on a short display.

### Platform references

Use Apple’s [IOPM assertion types](https://developer.apple.com/documentation/iokit/iopmlib_h/iopmassertiontypes) and the target SDK’s `IOPMLib.h` for assertion scope. Check [Apple’s closed-lid accessory guidance](https://support.apple.com/en-us/102282) when describing native readiness. Treat the privileged commands in this specification as KeepAwake implementation requirements subject to runtime capability checks.
