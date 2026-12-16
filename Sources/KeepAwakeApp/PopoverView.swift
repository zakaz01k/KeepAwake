import KeepAwakeCore
import ServiceManagement
import SwiftUI

struct PopoverView: View {
  @Bindable var model: KeepAwakeViewModel
  @Environment(\.openWindow) var open
  @LocalState private var height: CGFloat = 760
  @LocalState private var measured: CGFloat = 510
  @LocalState private var headerHeight: CGFloat = 44
  private var t = Theme()
  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { tick in
      let now = model.frozen ?? tick.date
      VStack(spacing: 10) {
        if height >= 238 + headerHeight {
          header.background(
            GeometryReader { g in
              Color.clear.onChange(of: g.size.height, initial: true) { _, h in headerHeight = h }
            })
        }
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 10) {
              if height < 238 + headerHeight { header }
              if model.recovery || model.hot || model.low { banner.id("safety") }
              if model.recovery && model.cap.sleepDisabled == nil {
                Button("Retry") { model.refresh() }.disabled(model.pending != nil)
              }
              if let error = model.failure ?? model.ipcError {
                Text(error).foregroundStyle(t.error)
              }
              controls
              duration(now)
              monitoring(now, proxy)
              smart(now).id("smart")
            }.frame(width: 324).background(
              GeometryReader { g in
                Color.clear.onChange(of: g.size.height, initial: true) { _, h in measured = h }
              })
          }.frame(
            height: min(
              measured,
              max(
                60,
                (model.frozen == nil ? height : 1100)
                  - (height >= 238 + headerHeight ? 78 + headerHeight : 68)))
          )
          .onChange(of: model.icon) { _, v in
            if v == .error || v == .limited { proxy.scrollTo("safety", anchor: .top) }
          }
        }
        footer
      }.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
    }.frame(width: 352).foregroundStyle(t.ink).background(t.backdrop)
      .onAppear {
        if model.frozen == nil {
          height = min(
            760,
            (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.visibleFrame
              .height ?? 784) - 24)
          model.checkServices()
        }
      }
  }
  func show(_ dialog: Dialog) {
    model.failure = nil
    model.pane =
      dialog == .restore || dialog == .consent ? "Closed-Lid & Safety" : "Smart Awake & AI Agents"
    model.dialog = dialog
    open.raise("settings")
  }
  var header: some View {
    let color = t.tint(model.icon)
    return HStack(spacing: 10) {
      KeepAwakeLogoMark()
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          Text("KeepAwake").font(.system(size: 16, weight: .semibold))
          Spacer(minLength: 0)
          HStack(spacing: 4) {
            Image(systemName: model.icon.symbol).font(.system(size: 10))
            Text(model.status).font(.system(size: 11, weight: .medium))
          }
          .padding(.horizontal, 7).frame(height: 21).foregroundStyle(color).background(
            color.opacity(0.1), in: Capsule()
          ).background(t.card, in: Capsule())
        }
        Text(model.reason).font(.system(size: 12)).foregroundStyle(t.secondary).monospacedDigit()
          .fixedSize(horizontal: false, vertical: true)
      }
    }.frame(minHeight: 44)
  }
  var banner: some View {
    let color = t.tint(model.icon)
    return HStack(alignment: .top, spacing: 8) {
      Image(systemName: model.icon.symbol).foregroundStyle(color).frame(width: 16)
      VStack(alignment: .leading, spacing: 6) {
        if model.recovery {
          Text("Recovery needed").font(.headline).foregroundStyle(color)
          Text(
            model.cap.sleepDisabled == nil
              ? "Unable to verify sleep settings" : "System sleep may still be disabled.")
        }
        if model.hot {
          Text(
            model.snapshot.thermal.level == .critical
              ? "Critical thermal state" : "Mac is running hot"
          ).font(.headline).foregroundStyle(color)
          Text(
            model.snapshot.status == .stopping
              ? "Releasing sleep prevention…"
              : model.effective ? "Sleep prevention is still active" : "No active session")
        }
        if model.low {
          Text("Low battery").font(.headline).foregroundStyle(t.limited)
          Text(
            "\(model.battery.percent ?? 0)% remaining • Auto-release at \(model.settings.releasePercent)%"
          )
        }
        HStack {
          if model.recovery {
            Button("Safe Restore Sleep Settings") { show(.restore) }
          } else if model.record != nil {
            Button("End Session") { model.stop() }.disabled(model.pending != nil)
          }
          if model.icon == .error { Button("View Logs") { open.raise("logs") } }
        }.controlSize(.small)
      }.frame(maxWidth: .infinity, alignment: .leading)
    }.font(.system(size: 12)).padding(10).frame(minHeight: 76).background(
      color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10)
    ).card(t, radius: 10)
  }
  var controls: some View {
    let mode = model.record?.mode
    let limited = model.badge == "Limited"
    return VStack(spacing: 0) {
      PowerRow(
        model: model, title: "Prevent System Sleep", symbol: "moon.zzz",
        value: mode == .standard && model.effective,
        disabled: mode != nil ? mode != .standard : model.blocked,
        hint: "The display can still sleep."
      ) { on in
        if on { model.start(.standard) } else { model.stop("Prevent System Sleep") }
      }
      PowerRow(
        model: model, title: "Closed-Lid Mode", symbol: "laptopcomputer",
        value: mode == .closedLid && model.effective,
        disabled: mode != nil ? mode != .closedLid : model.desktop || model.blocked,
        badge: model.badge,
        detail: model.desktop
          ? "This Mac has no lid."
          : limited ? "Closing the lid may still put this Mac to sleep." : nil
      ) { on in
        if !on {
          model.stop("Closed-Lid Mode")
        } else if model.ask && model.helper {
          show(.consent)
        } else {
          model.start(.closedLid)
        }
      }
      PowerRow(
        model: model, title: "Keep Network Active", symbol: "network",
        value: model.record?.networkActive ?? model.settings.networkActive, disabled: mode != nil,
        hint:
          "Requests NetworkClientActive for connected clients. On battery it may only prevent idle sleep. Connectivity can still drop.",
        detail: "For network clients • Best on AC"
      ) { model.set("Keep Network Active", \.networkActive, $0) }
      PowerRow(
        model: model, title: "Only While Charging", symbol: "powerplug",
        value: model.settings.onlyWhileCharging, disabled: model.desktop,
        hint: "Requires external power, including when fully charged.",
        detail: model.desktop ? "This Mac has no battery." : nil
      ) { model.set("Only While Charging", \.onlyWhileCharging, $0) }
      LoginRow(model: model)
      if mode != nil && !model.low && !model.hot {
        HStack {
          Text("End the current session first").foregroundStyle(t.detail)
          Spacer()
          Button("End Session") { model.stop() }.controlSize(.small).disabled(model.pending != nil)
        }.font(.caption).padding(.horizontal, 12).padding(.bottom, 8)
      }
    }.card(t)
  }
  func title(_ label: String) -> some View {
    Text(label).font(.system(size: 12, weight: .semibold)).frame(minHeight: 16)
  }
  func duration(_ now: Date) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      title("Session Duration")
      Picker(
        "Session Duration",
        selection: Binding<Preset?>(
          get: {
            guard let record = model.record else { return model.preset }
            return Preset.allCases.first { $0.duration == record.duration }
          }, set: { if let v = $0 { model.preset = v } })
      ) {
        ForEach(Preset.allCases, id: \.self) { v in
          Text(v == .unlimited ? "∞" : "\(v.rawValue)h").accessibilityLabel(v.title).tag(
            Optional(v))
        }
      }.labelsHidden().pickerStyle(.segmented).frame(height: 28).disabled(model.record != nil).help(
        "End the current session to change its duration.")
      if let record = model.record, let end = record.deadline {
        let left = end.timeIntervalSince(now)
        HStack(spacing: 8) {
          GeometryReader { g in
            Capsule().fill(t.inset).overlay(alignment: .leading) {
              Capsule().fill(t.tint(model.icon)).frame(
                width: g.size.width
                  * max(0, min(1, left / max(1, end.timeIntervalSince(record.startedAt)))))
            }
          }.frame(height: 3)
          Text(left <= 0 ? "Ending…" : elapsed(ceil(left), short: true) + " remaining")
            .monospacedDigit().font(.caption)
        }.frame(height: 16).padding(.top, 2)
      }
    }
  }
  func cell(_ label: String, _ icon: String, _ value: String, _ color: Color? = nil) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 5) {
        Image(systemName: icon).accessibilityHidden(true)
        Text(label)
      }.font(.system(size: 11)).foregroundStyle(t.detail)
      HStack {
        Text(value).font(
          .system(
            size: label == "Battery Percentage" ? 12 : 14, weight: .medium,
            design: label == "Session Uptime" ? .monospaced : .default)
        ).monospacedDigit().foregroundStyle(color ?? t.ink)
        if label == "Active Processes" {
          Spacer()
          Image(systemName: "chevron.right").font(.caption).foregroundStyle(t.detail)
        }
      }
    }.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
      .contentShape(Rectangle()).accessibilityElement(children: .combine)
  }
  func monitoring(_ now: Date, _ proxy: ScrollViewProxy) -> some View {
    let thermal = model.snapshot.thermal.level
    let battery = model.battery
    let symbol =
      model.desktop
      ? "powerplug"
      : battery.charging == true
        ? "battery.100percent.bolt"
        : "battery.\(max(0,min(4,((battery.percent ?? 0)+12)/25))*25)percent"
    return VStack(alignment: .leading, spacing: 6) {
      title("System Monitoring")
      VStack(spacing: 0) {
        HStack(spacing: 0) {
          cell(
            model.desktop ? "Power Source" : "Battery Percentage", symbol, model.source,
            model.low ? t.limited : nil
          ).help(battery.sampledAt.formatted())
          cell(
            "Thermal State", "thermometer.medium",
            thermal == .unknown ? "Unavailable" : thermal.rawValue.capitalized,
            model.hot ? t.tint(model.icon) : nil)
        }
        HStack(spacing: 0) {
          cell(
            "Session Uptime", "clock",
            model.record.map { elapsed(now.timeIntervalSince($0.startedAt)) } ?? "Idle")
          Button {
            model.expanded = true
            Task { @MainActor in
              await Task.yield()
              proxy.scrollTo("smart", anchor: .bottom)
            }
          } label: {
            cell("Active Processes", "list.bullet", "\(model.snapshot.tasks.count) tracked")
          }.buttonStyle(.plain).help("\(model.assertions) KeepAwake assertions")
        }
      }.overlay {
        t.line.padding(.horizontal, 10)
        t.rule.frame(width: t.pixel).padding(.vertical, 8)
      }.card(t)
    }
  }
  func smart(_ now: Date) -> some View {
    let tasks = model.snapshot.tasks
    return VStack(spacing: 0) {
      HStack {
        Button {
          withAnimation(t.reduced ? nil : .spring(duration: 0.22, bounce: 0)) {
            model.expanded.toggle()
          }
        } label: {
          HStack(spacing: 8) {
            Image(systemName: model.expanded ? "chevron.down" : "chevron.right").font(.caption)
              .frame(width: 12)
            VStack(alignment: .leading, spacing: 3) {
              Text("Smart Awake").fontWeight(.medium)
              Text(
                tasks.isEmpty
                  ? "No tracked processes" : "\(tasks.count) tracked • \(model.delay) grace"
              ).font(.caption).foregroundStyle(t.detail)
            }
            Spacer()
          }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(model.expanded ? "Expanded" : "Collapsed")
        SmartSwitch(model: model) { show(.processes) }
      }.padding(.horizontal, 12).frame(minHeight: 54)
      if model.expanded {
        t.line
        VStack(alignment: .leading, spacing: 6) {
          Text("\(tasks.count) tracked tasks • \(model.assertions) assertions").fontWeight(.medium)
          if let grace = model.record?.graceUntil {
            Text("Releasing in " + elapsed(ceil(grace.timeIntervalSince(now)), short: true))
              .monospacedDigit()
          } else {
            Text(
              tasks.isEmpty
                ? "Track a process to keep your Mac awake while it runs."
                : "Releases \(graceDescription(model.settings.graceSeconds)) after the last task ends."
            ).foregroundStyle(t.detail)
          }
          ForEach(tasks.prefix(3), id: \.id) { task in TaskRow(model: model, task: task, now: now) }
          HStack {
            if tasks.count > 3 { Button("Show All (\(tasks.count))") { show(.tasks) } }
            Spacer()
            Button("Track Process", systemImage: "plus") { show(.processes) }.disabled(
              model.blocked || (model.record != nil && model.record?.mode != .smart))
          }
        }.font(.system(size: 12)).padding(10)
      }
    }.card(t)
  }
  var footer: some View {
    HStack(spacing: 2) {
      footerButton("Open Settings", "gearshape", 110) { open.raise("settings") }.keyboardShortcut(
        ",")
      footerButton("View Logs", "doc.text.magnifyingglass", 88) { open.raise("logs") }
        .keyboardShortcut("l")
      footerButton("Quit KeepAwake", "power", 122) { NSApp.terminate(nil) }.keyboardShortcut("q")
        .help("Release KeepAwake assertions and restore any active override before quitting.")
    }.padding(.top, 6).overlay(alignment: .top) { t.line }
  }
  func footerButton(
    _ label: String, _ symbol: String, _ width: CGFloat, _ action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: symbol)
        Text(label)
      }.font(.system(size: 12)).frame(width: width, height: 30).contentShape(Rectangle())
    }.buttonStyle(.borderless)
  }
}
struct PowerRow: View {
  let model: KeepAwakeViewModel, title: String, symbol: String, value: Bool
  var disabled = false, hint = ""
  var badge: String?, detail: String?
  let change: @MainActor @Sendable (Bool) -> Void
  private var t = Theme()
  var body: some View {
    Group {
      if model.pending == title {
        HStack(spacing: 8) {
          rowLabel
          Busy()
        }
      } else {
        Toggle(isOn: Binding(get: { value }, set: change)) { rowLabel }
          .toggleStyle(.switch).tint(badge == "Limited" ? t.limited : t.active).controlSize(.small)
          .disabled(
            disabled || model.pending != nil || !model.ready
          ).accessibilityHint(hint)
      }
    }.padding(.horizontal, 12).frame(minHeight: badge != nil || detail != nil ? 50 : 38)
      .contentShape(Rectangle()).help(hint)
      .overlay(alignment: .top) {
        if title != "Prevent System Sleep" { t.line.padding(.leading, 44).padding(.trailing, 12) }
      }
  }
  @ViewBuilder private var rowLabel: some View {
    HStack(spacing: 8) {
      Image(systemName: symbol).frame(width: 24, height: 24).background(
        t.raised, in: RoundedRectangle(cornerRadius: 6)
      ).foregroundStyle(t.secondary).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 13, weight: .medium))
        if let badge {
          HStack(spacing: 4) {
            if badge == "Admin Override" { Image(systemName: "lock") }
            Text(badge)
          }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 2)
            .background(t.inset, in: Capsule()).foregroundStyle(
              badge == "Limited" ? t.limited : t.detail)
        }
        if let detail {
          Text(detail).font(.system(size: 11)).foregroundStyle(t.detail).fixedSize(
            horizontal: false, vertical: true)
        }
      }.padding(.vertical, 5)
      Spacer(minLength: 0)
    }.contentShape(Rectangle())
  }

}
struct LoginRow: View {
  let model: KeepAwakeViewModel
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      PowerRow(
        model: model, title: "Launch at Login", symbol: "arrow.clockwise",
        value: model.login == .enabled,
        detail: model.login == .requiresApproval ? "Approval required" : model.loginError
      ) { model.set("Launch at Login", \.launchAtLogin, $0) }
      if model.login == .requiresApproval {
        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }.padding(
          .leading, 44
        ).padding(.bottom, 8)
      }
    }
  }
}
struct SmartSwitch: View {
  let model: KeepAwakeViewModel
  let add: () -> Void
  private var t = Theme()
  var body: some View {
    if model.pending == "Smart Awake" {
      Busy()
    } else {
      Toggle(
        "Smart Awake",
        isOn: Binding(
          get: { model.record?.mode == .smart && model.effective },
          set: { if $0 { add() } else { model.stop("Smart Awake") } })
      ).labelsHidden().toggleStyle(.switch).tint(t.active).controlSize(.small).disabled(
        model.pending != nil || (model.record == nil ? model.blocked : model.record?.mode != .smart)
      )
    }
  }
}
struct TaskRow: View {
  let model: KeepAwakeViewModel, task: TrackedTask, now: Date
  @LocalState private var confirm = false
  private var t = Theme()
  var body: some View {
    HStack {
      VStack(alignment: .leading, spacing: 3) {
        Text(task.label).lineLimit(1).truncationMode(.middle).help(task.label).padding(
          .horizontal, 6
        ).background(t.raised, in: Capsule())
        Text(
          (task.root.map { "PID \($0.pid)" } ?? "Manual") + " · "
            + elapsed(now.timeIntervalSince(task.startedAt))
        ).font(.system(size: 11, design: .monospaced)).foregroundStyle(t.detail)
      }
      Spacer()
      if model.pending == task.id {
        Busy()
      } else {
        Button("Finish") { confirm = true }.controlSize(.small).disabled(model.pending != nil).help(
          "Stop tracking without quitting the process."
        ).accessibilityLabel("Finish tracking " + task.label)
      }
    }.padding(.horizontal, 8).frame(minHeight: 44).card(t, t.inset, radius: 8)
      .alert("Stop tracking \(task.label)?", isPresented: $confirm) {
        Button("Cancel", role: .cancel) {}
        Button("Finish") { model.finish(task) }
      } message: {
        Text("The process will keep running without protection from this task.")
      }
  }
}
private func graceDescription(_ seconds: UInt64) -> String {
  if seconds == 60 { return "1 minute" }
  if seconds >= 60 && seconds % 60 == 0 { return "\(seconds / 60) minutes" }
  return seconds == 1 ? "1 second" : "\(seconds) seconds"
}
