import KeepAwakeCore
import ServiceManagement
import SwiftUI
import UserNotifications

enum Preset: Int, CaseIterable {
  case hour = 1
  case four = 4
  case eight = 8
  case unlimited = 0
  var title: String {
    self == .unlimited ? "Unlimited" : "\(rawValue) hour" + (self == .hour ? "" : "s")
  }
  var duration: SessionDuration {
    self == .unlimited ? .indefinite : .timed(seconds: UInt64(rawValue) * 3600)
  }
}
enum Dialog: String, Identifiable {
  case consent, restore, processes, tasks
  var id: String { rawValue }
}
func elapsed(_ interval: Double, short: Bool = false) -> String {
  let n = max(0, Int(interval))
  return (short && n < 3600 ? "" : String(format: short ? "%d:" : "%02d:", n / 3600))
    + String(format: "%02d:%02d", n / 60 % 60, n % 60)
}
func yes(_ b: Bool?) -> String { b.map { $0 ? "Yes" : "No" } ?? "Unknown" }

@MainActor @Observable final class KeepAwakeViewModel {
  let manager: SessionManager?
  let logs: DiagnosticsLogStore?
  let server: LocalIPCServer?
  var snapshot = SessionSnapshot()
  var settings = KeepAwakeSettings()
  var entries: [DiagnosticLogEntry] = []
  var history: [SessionHistoryEntry] = []
  var processes: [RunningProcessInfo] = []
  var login: SMAppService.Status = .notRegistered
  var helper = false
  var ready = false
  var expanded = false
  var quitting = false
  var pending: String?
  var failure: String?
  var loginError: String?
  var ipcError: String?
  var dialog: Dialog?
  var pane = "General" { didSet { save(pane, "pane") } }
  var preset: Preset = .hour
  var defaultPreset: Preset = .hour {
    didSet {
      save(defaultPreset.rawValue, "duration")
      if record == nil { preset = defaultPreset }
    }
  }
  var solid = false { didSet { save(solid, "solid") } }
  var nativeOnly = false { didSet { save(nativeOnly, "nativeOnly") } }
  var frozen: Date?
  func save(_ value: Any, _ key: String) {
    if manager != nil { UserDefaults.standard.set(value, forKey: key) }
  }
  init(live: Bool = true) {
    if live {
      let store = DiagnosticsLogStore()
      logs = store
      manager = SessionManager(diagnostics: store)
      server = LocalIPCServer()
      let d = UserDefaults.standard
      pane = d.string(forKey: "pane") ?? "General"
      solid = d.bool(forKey: "solid")
      nativeOnly = d.bool(forKey: "nativeOnly")
      defaultPreset = Preset(rawValue: d.object(forKey: "duration") as? Int ?? 1) ?? .hour
      preset = defaultPreset
    } else {
      manager = nil
      logs = nil
      server = nil
    }
  }
  var record: SessionRecord? { snapshot.record }
  var cap: ClosedLidCapability { snapshot.capability }
  var battery: BatterySnapshot { snapshot.battery }
  var desktop: Bool { cap.internalBattery == false }
  var low: Bool {
    !desktop && battery.onAC == false && (battery.percent ?? 101) <= settings.warningPercent
  }
  var hot: Bool { [.serious, .critical].contains(snapshot.thermal.level) }
  var recovery: Bool {
    snapshot.status == .recoveryRequired
      || (ready && record == nil && cap.sleepDisabled == true && !keptExternal)
  }
  private var keptExternal = false
  var effective: Bool { [.active, .grace, .limited].contains(snapshot.status) && record != nil }
  var blocked: Bool {
    !ready || recovery || quitting
      || (!desktop
        && ((settings.onlyWhileCharging && battery.onAC != true)
          || (low && (battery.percent ?? 101) <= settings.releasePercent)))
      || (settings.releaseOnCritical && snapshot.thermal.level == .critical)
  }
  var native: Bool {
    cap.onAC == true && cap.externalDisplay == true && cap.internalBattery == true
      && cap.sleepDisabled == false
  }
  var ask: Bool {
    !native && !nativeOnly && cap.internalBattery == true && cap.sleepDisabled == false
  }
  var badge: String {
    if !ready { return "Checking…" }
    if desktop { return "Desktop N/A" }
    if record?.strategy == .assertionOnly { return "Limited" }
    if record?.strategy == .privilegedOverride { return "Admin Override" }
    if native { return "Native Clamshell" }
    if cap.internalBattery == nil { return "Unknown" }
    return ask && helper ? "Admin Override" : "Limited"
  }
  var icon: Eye {
    if !ready { return .inactive }
    if recovery || snapshot.error != nil || snapshot.thermal.level == .critical
      || snapshot.status == .failed
    {
      return .error
    }
    if low || hot || snapshot.status == .limited || record?.strategy == .assertionOnly
      || (cap.sleepDisabled == true && record?.strategy != .privilegedOverride)
    {
      return .limited
    }
    guard effective else { return .inactive }
    return record?.strategy == nil ? .active : .closedLid
  }
  var status: String { ready ? icon.title : "Checking…" }
  var reason: String {
    if !ready { return "Reading sleep settings" }
    if recovery {
      return cap.sleepDisabled == nil ? "Unable to verify sleep settings" : "Recovery needed"
    }
    if snapshot.thermal.level == .critical { return "Critical thermal state" }
    if let error = snapshot.error { return error }
    if snapshot.status == .stopping || quitting {
      return record?.strategy == .privilegedOverride ? "Restoring sleep settings…" : "Stopping…"
    }
    if snapshot.status == .preparing { return "Starting…" }
    if effective {
      switch record?.strategy {
      case .assertionOnly: return "Idle sleep only • Lid may sleep"
      case .nativeClamshell: return "Native clamshell in use"
      case .privilegedOverride: return "Closed-Lid Override Active"
      case nil:
        return record?.mode == .smart
          ? "Smart Awake • Idle sleep prevented" : "Idle sleep prevented"
      }
    }
    if cap.sleepDisabled == true { return "External sleep override enabled" }
    return settings.onlyWhileCharging && !desktop && battery.onAC != true
      ? "Stopped • Connect power" : "System sleep allowed"
  }
  var source: String {
    guard let ac = battery.onAC else { return "Unavailable" }
    if desktop { return ac ? "AC Power" : "Unavailable" }
    guard let p = battery.percent else { return "Unavailable" }
    return "\(p)% • "
      + (!ac
        ? "On Battery" : battery.charging == true ? "Charging" : p == 100 ? "Charged" : "On AC")
  }
  var assertions: Int { effective ? (record?.networkActive == true ? 2 : 1) : 0 }
  var delay: String {
    settings.graceSeconds % 60 == 0
      ? "\(settings.graceSeconds/60) min" : "\(settings.graceSeconds) sec"
  }
  func launch() async {
    guard let manager, let logs else { return }
    snapshot = await manager.launch()
    settings = await manager.currentSettings()
    checkServices()
    ready = true
    if !quitting { await connect() }
    Task { for await list in await logs.entries() { entries = list } }
    for await value in await manager.snapshots() {
      let update = !loadedHistory || record?.id != value.record?.id
      let previous = icon
      let wasDirty = recovery
      snapshot = value
      if cap.sleepDisabled == false { keptExternal = false }
      if icon == .error && (previous != .error || (recovery && !wasDirty)) { announce(reason) }
      if update && record == nil {
        history = (try? await manager.history()) ?? []
        loadedHistory = true
      }
    }
  }
  private var loadedHistory = false
  private func announce(_ message: String) {
    NSAccessibility.post(
      element: NSApp as Any, notification: .announcementRequested,
      userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    guard Bundle.main.bundleIdentifier != nil else { return }
    Task {
      let center = UNUserNotificationCenter.current()
      guard await center.notificationSettings().authorizationStatus == .authorized else { return }
      let content = UNMutableNotificationContent()
      content.title = "KeepAwake"
      content.body = message
      try? await center.add(
        UNNotificationRequest(identifier: "KeepAwake.safety", content: content, trigger: nil))
    }
  }
  func connect() async {
    guard let manager, let server else { return }
    do {
      try await server.start { try await manager.handle($0) }
      ipcError = nil
    } catch { ipcError = "Agent connection unavailable. \(error.localizedDescription)" }
  }
  func checkServices() {
    guard manager != nil else { return }
    login = SMAppService.mainApp.status
    helper = SystemAuthorizationRunner.isTrustedHelperAvailable()
  }
  func perform(_ key: String, _ action: @escaping @MainActor (SessionManager) async throws -> Void)
  {
    guard let manager, pending == nil, !quitting else { return }
    pending = key
    failure = nil
    Task {
      defer { pending = nil }
      do { try await action(manager) } catch {
        if key == "Launch at Login" {
          loginError = error.localizedDescription
        } else {
          failure = error.localizedDescription
        }
      }
      settings = await manager.currentSettings()
      login = SMAppService.mainApp.status
    }
  }
  func refresh() {
    perform("Refresh") { m in
      self.snapshot = await m.refreshEnvironment()
      self.checkServices()
      if self.recovery && self.cap.sleepDisabled == false { try await m.recover() }
    }
  }
  func set<T>(_ key: String, _ path: WritableKeyPath<KeepAwakeSettings, T>, _ value: T) {
    var next = settings
    next[keyPath: path] = value
    if key == "Launch at Login" { loginError = nil }
    perform(key) { m in
      if key == "Launch at Login", next.launchAtLogin == self.settings.launchAtLogin {
        try await SystemLoginItem().set(enabled: next.launchAtLogin)
      }
      try await m.updateSettings(next)
    }
  }
  func start(_ mode: AwakeMode, consent: Bool = false) {
    guard record == nil, !blocked, !consent || (helper && ask) else { return }
    let duration = preset.duration
    perform(mode == .standard ? "Prevent System Sleep" : "Closed-Lid Mode") { m in
      try await m.start(mode: mode, duration: duration, allowPrivilegedOverride: consent)
      self.dialog = nil
    }
  }
  func stop(_ key: String = "End Session") { perform(key) { m in await m.stop() } }
  func finish(_ task: TrackedTask) { perform(task.id) { m in await m.finish(id: task.id) } }
  func track(_ process: RunningProcessInfo) {
    perform("Track") { m in
      guard
        (try? await DarwinProcessMonitor().identify(pid: process.identity.pid)) == process.identity
      else {
        self.failure = "Process ended. Select another process."
        return
      }
      try await m.register(
        .init(id: "ui-" + UUID().uuidString, label: process.name, root: process.identity))
      self.dialog = nil
      self.expanded = true
    }
  }
  func restore(keep: Bool) {
    perform("Restore") { m in
      let result =
        try await
        (keep ? m.acknowledgeExternalSleepDisabled() : m.recover(forceExternalReset: true))
      guard result.status == .idle else { throw KeepAwakeError.recoveryRequired }
      self.keptExternal = keep
      self.dialog = nil
    }
  }
}
