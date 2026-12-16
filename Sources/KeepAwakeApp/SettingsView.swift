import KeepAwakeCore
import SwiftUI
import UserNotifications

@MainActor func copyText(_ text: String) -> Bool {
  NSPasteboard.general.clearContents()
  return NSPasteboard.general.setString(text, forType: .string)
}
struct SettingsView: View {
  @Bindable var model: KeepAwakeViewModel
  var primary = true
  @Environment(\.openWindow) private var open
  private var t = Theme()
  @LocalState private var auth = UNAuthorizationStatus.notDetermined
  @LocalState private var warning = 25
  @LocalState private var release = 20
  private let panes = [
    "General", "Closed-Lid & Safety", "Smart Awake & AI Agents", "Session History",
  ]
  private let symbols = ["gearshape", "laptopcomputer", "terminal", "clock.arrow.circlepath"]
  var body: some View {
    NavigationSplitView {
      List(selection: $model.pane) {
        ForEach(panes.indices, id: \.self) { i in
          Label {
            Text(panes[i])
          } icon: {
            Image(systemName: symbols[i]).foregroundStyle(t.secondary)
          }.lineLimit(2).frame(minHeight: 32).tag(panes[i])
        }
      }.navigationSplitViewColumnWidth(min: 192, ideal: 212, max: 236)
    } detail: {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(model.pane).font(.system(size: 20, weight: .semibold))
          if let error = model.failure { Text(error).foregroundStyle(t.error) }
          switch model.pane {
          case panes[1]: safety
          case panes[2]: smart
          case panes[3]: history
          default: general
          }
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
      }.background(t.backdrop)
    }.frame(minWidth: 680, minHeight: 440).foregroundStyle(t.ink)
      .onChange(of: model.settings, initial: true) { _, s in
        warning = s.warningPercent
        release = s.releasePercent
      }
      .sheet(item: primary ? $model.dialog : .constant(nil)) { dialog in
        SheetsView(model: model, dialog: dialog)
      }
      .task { await notifications() }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      ) { _ in Task { await notifications() } }
  }
  func present(_ dialog: Dialog) {
    model.failure = nil
    model.dialog = dialog
    if !primary { open.raise("settings") }
  }
  func notifications() async {
    guard model.manager != nil, Bundle.main.bundleIdentifier != nil else { return }
    auth = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
  }
  func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 10, content: content).frame(
      maxWidth: .infinity, alignment: .leading
    ).padding(12).card(t)
  }
  var general: some View {
    Group {
      LoginRow(model: model).card(t)
      group {
        Picker("Default Duration", selection: $model.defaultPreset) {
          ForEach(Preset.allCases, id: \.self) { Text($0.title).tag($0) }
        }.frame(maxWidth: 300)
        t.line
        Text("Menu Bar Icon Style").font(.headline)
        Picker("Menu Bar Icon Style", selection: $model.solid) {
          Text("Outline").tag(false)
          Text("Solid").tag(true)
        }.pickerStyle(.radioGroup).labelsHidden().overlay(alignment: .leading) {
          VStack(spacing: 2) {
            IconStrip(solid: false)
            IconStrip(solid: true)
          }.offset(x: 100).fixedSize().allowsHitTesting(false)
        }
      }
      group {
        LabeledContent(
          "Notifications",
          value: auth == .denied ? "Denied" : auth == .notDetermined ? "Not requested" : "Allowed")
        if auth == .denied {
          Button("Open System Settings") {
            if let url = URL(
              string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
            {
              NSWorkspace.shared.open(url)
            }
          }
        } else if auth == .notDetermined {
          Button("Allow Notifications") {
            Task {
              do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [
                  .alert, .sound,
                ])
                await notifications()
              } catch { model.failure = error.localizedDescription }
            }
          }.disabled(Bundle.main.bundleIdentifier == nil)
        }
      }
    }
  }
  func pair(_ a: String, _ b: String) -> some View {
    HStack(spacing: 8) {
      Text(a).frame(maxWidth: .infinity, alignment: .leading)
      Text(b).frame(maxWidth: .infinity, alignment: .leading)
    }.foregroundStyle(t.secondary).font(.system(size: 12))
  }
  var safety: some View {
    let c = model.cap
    return Group {
      group {
        HStack {
          Label(model.badge, systemImage: "laptopcomputer").font(.headline)
          Spacer()
          refresh
        }
        pair("Mac  " + c.model, "Lid available  " + yes(c.internalBattery))
        pair("External display  " + yes(c.externalDisplay), "External power  " + yes(c.onAC))
        pair("SleepDisabled  " + yes(c.sleepDisabled), "Watchdog  " + model.watchdog)
        Text("Input readiness unknown • " + c.sampledAt.formatted()).font(.caption).foregroundStyle(
          t.detail)
      }
      group {
        Picker("Closed-Lid Authorization", selection: $model.nativeOnly) {
          Text("Native Only").tag(true)
          Text("Ask Before Override").tag(false)
        }
        t.line
        if model.desktop {
          Text("Battery controls unavailable. This Mac has no battery.").foregroundStyle(t.detail)
        }
        threshold("Warning Level", $warning, \.warningPercent)
        threshold("Auto-Release Level", $release, \.releasePercent)
        if release < 0 || release >= warning || warning > 100 {
          Text("Auto-release must be below the warning level.").foregroundStyle(t.error)
        }
        t.line
        preference("Thermal Auto-Release", \.releaseOnCritical)
        Text("Serious heat always triggers a warning. When enabled, Critical stops the session.")
          .font(.caption).foregroundStyle(t.detail)
      }
      group {
        HStack {
          if model.recovery {
            Button("Safe Restore Sleep Settings") { present(.restore) }.buttonStyle(
              .borderedProminent)
          } else {
            Button("Safe Restore Sleep Settings") {}.disabled(true)
          }
          Spacer()
          Text(
            c.sleepDisabled == false && !model.recovery ? "Sleep settings verified" : model.reason
          ).font(.caption).foregroundStyle(t.detail)
        }
        Text("pmset -a disablesleep 0").well(t)
      }
    }
  }
  @ViewBuilder var refresh: some View {
    if model.pending == "Refresh" {
      Busy()
    } else {
      Button("Refresh") { model.refresh() }.controlSize(.small).disabled(model.pending != nil)
    }
  }
  func threshold(
    _ name: String, _ binding: Binding<Int>, _ path: WritableKeyPath<KeepAwakeSettings, Int>
  ) -> some View {
    HStack {
      Text(name)
      Spacer()
      TextField(name, value: binding, format: .number).labelsHidden().multilineTextAlignment(
        .trailing
      ).frame(width: 48)
      Text("%")
      if model.pending == name {
        Busy()
      } else {
        Stepper(name, value: binding, in: 0...100).labelsHidden()
      }
    }.disabled(model.desktop || model.pending != nil)
      .onChange(of: binding.wrappedValue) { _, v in
        guard release >= 0, release < warning, warning <= 100, model.pending == nil,
          model.settings[keyPath: path] != v
        else { return }
        var next = model.settings
        next.warningPercent = warning
        next.releasePercent = release
        model.perform(name) { m in try await m.updateSettings(next) }
      }
  }
  @ViewBuilder func preference(_ title: String, _ path: WritableKeyPath<KeepAwakeSettings, Bool>)
    -> some View
  {
    if model.pending == title {
      LabeledContent(title) { Busy() }
    } else {
      Toggle(
        title,
        isOn: Binding(get: { model.settings[keyPath: path] }, set: { model.set(title, path, $0) })
      ).toggleStyle(.switch).tint(t.active).controlSize(.small).disabled(model.pending != nil)
    }
  }
  var smart: some View {
    Group {
      group {
        LabeledContent("Smart Awake") { SmartSwitch(model: model) { present(.processes) } }
        Picker(
          "Auto-Release Delay",
          selection: Binding(
            get: { model.settings.graceSeconds }, set: { model.set("Delay", \.graceSeconds, $0) })
        ) {
          ForEach([30, 60, 120, 300], id: \.self) { v in
            Text(v == 30 ? "30s" : "\(v/60)m").tag(UInt64(v))
          }
        }.disabled(model.pending != nil)
        preference("Track Child Processes", \.includeChildren)
        Text(
          "Tracked children can extend protection after the parent exits. Changes apply to new tasks."
        ).foregroundStyle(t.detail).font(.caption)
        TimelineView(.periodic(from: .now, by: 1)) { tick in
          ForEach(model.snapshot.tasks, id: \.id) {
            TaskRow(model: model, task: $0, now: tick.date)
          }
        }
        Button("Track Process", systemImage: "plus") { present(.processes) }
      }
      group {
        Text("Run a command with KeepAwake").font(.headline)
        Text("keepawake-cli run -- …").well(t)
        ForEach(["codex", "swift build"], id: \.self) {
          CommandRow(command: "keepawake-cli run -- " + $0)
        }
        Text("The session follows the command until it exits.").foregroundStyle(t.secondary)
        if !["/usr/local/bin", "/opt/homebrew/bin"].contains(where: {
          FileManager.default.isExecutableFile(atPath: $0 + "/keepawake-cli")
        }) {
          Text(
            "If the command is unavailable, add the folder containing keepawake-cli to your shell PATH."
          ).font(.caption).foregroundStyle(t.detail)
        }
      }
    }
  }
  var history: some View {
    let days = Dictionary(grouping: model.history) {
      Calendar.current.startOfDay(for: $0.record.startedAt)
    }
    return Group {
      if days.isEmpty { Text("Completed sessions will appear here.").foregroundStyle(t.detail) }
      ForEach(days.keys.sorted(by: >), id: \.self) { day in
        Text(day.formatted(date: .long, time: .omitted)).font(.headline)
        group {
          ForEach(days[day] ?? [], id: \.record.id) { entry in
            VStack(spacing: 4) {
              LabeledContent(
                entry.record.mode.rawValue.capitalized, value: elapsed(entry.elapsedSeconds)
              ).monospacedDigit()
              LabeledContent(
                (entry.record.mode == .smart ? "Tracked task" : "Manual") + " • "
                  + entry.reason.rawValue.capitalized,
                value: entry.record.startedAt.formatted(date: .omitted, time: .standard)
              ).foregroundStyle(t.detail)
            }.frame(minHeight: 56).help(
              entry.record.startedAt.formatted() + " – " + entry.endedAt.formatted() + " "
                + TimeZone.current.identifier)
          }
        }
      }
    }
  }
}
struct CommandRow: View {
  let command: String
  @LocalState private var copied = false
  private var t = Theme()
  var body: some View {
    HStack {
      ScrollView(.horizontal) {
        Text(command).fixedSize().textSelection(.enabled).font(
          .system(size: 12, design: .monospaced))
      }.padding(10).card(t, t.inset, radius: 10)
      Button(copied ? "Copied" : "Copy Command") { copied = copyText(command) }.frame(width: 120)
        .task(id: copied) {
          if copied {
            try? await Task.sleep(for: .milliseconds(1500))
            copied = false
          }
        }
    }
  }
}
extension KeepAwakeViewModel {
  var watchdog: String {
    record?.strategy == .privilegedOverride && effective
      ? "Armed" : helper ? "Available" : "Unavailable"
  }
}
