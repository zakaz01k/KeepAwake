import KeepAwakeCore
import SwiftUI

extension KeepAwakeViewModel {
  static func preview(_ status: KeepAwakeStatus = .active) -> KeepAwakeViewModel {
    let m = KeepAwakeViewModel(live: false)
    let now = Date(timeIntervalSince1970: 1_797_508_800)
    m.ready = true
    m.frozen = now
    m.helper = true
    m.expanded = status == .active
    m.pane = "Closed-Lid & Safety"
    m.settings.graceSeconds = 60
    let limited = status == .limited
    let tasks = ["Codex", "swift build"].enumerated().map { i, name in
      TrackedTask(
        id: String(i), label: name,
        root: .init(
          pid: Int32(4821 + i * 146), executablePath: name, startSeconds: 1, startMicroseconds: 0),
        startedAt: now.addingTimeInterval(i == 0 ? -728 : -164))
    }
    let record = SessionRecord(
      mode: limited ? .closedLid : .standard, duration: .timed(seconds: 3600),
      startedAt: now.addingTimeInterval(-1392), deadline: now.addingTimeInterval(2208),
      strategy: limited ? .assertionOnly : nil, networkActive: true)
    m.snapshot = SessionSnapshot(
      status: status, record: limited || status == .active ? record : nil,
      tasks: m.expanded ? tasks : [],
      battery: .init(
        internalBattery: true, percent: limited ? 23 : 89, onAC: !limited, charging: !limited,
        sampledAt: now), thermal: .init(level: .nominal, sampledAt: now),
      capability: .init(
        model: "MacBookPro18,3", architecture: .arm64, internalBattery: true, lidClosed: false,
        lidCausesSleep: true, sleepDisabled: status == .recoveryRequired, externalDisplay: false,
        onAC: !limited, sampledAt: now))
    m.entries = [
      ("monitor", "Battery monitor connected"), ("recovery", "Sleep settings verified"),
      ("ipc", "Local agent connection ready"), ("session", "Preparing timed session"),
      ("power", "Idle sleep assertion acquired"), ("power", "Network client assertion acquired"),
      ("session", "Standard session active"), ("monitor", "External display disconnected"),
      ("power", "External power connected"),
    ].enumerated().map { i, item in
      DiagnosticLogEntry(
        timestamp: now.addingTimeInterval(Double(i - 9) * 43.25), level: i == 7 ? .warning : .info,
        subsystem: item.0, event: "active", message: item.1)
    }
    return m
  }
}
@MainActor enum PreviewRenderer {
  static func run(_ directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for (name, status) in [
      ("active", KeepAwakeStatus.active), ("limited", .limited), ("recovery", .recoveryRequired),
    ] {
      try render(PopoverView(model: .preview(status)), directory, "popover-" + name, 352)
    }
    let model = KeepAwakeViewModel.preview()
    try render(SettingsView(model: model), directory, "settings-closed-lid", 780, 536)
    try render(LogsWindowView(model: model), directory, "logs-diagnostics", 880, 560)
    try render(
      SheetsView(model: .preview(.idle), dialog: .consent), directory, "consent-sheet", 480)
    try render(strips, directory, "menubar-icons", 360, 168)
  }
  static var strips: some View {
    VStack(spacing: 0) {
      ForEach([true, false], id: \.self) { dark in
        ForEach([false, true], id: \.self) { solid in
          HStack {
            Text(solid ? "Solid" : "Outline")
            Spacer()
            IconStrip(solid: solid)
          }.padding(.horizontal, 24).frame(height: 42).foregroundStyle(dark ? Color.white : .black)
            .background(dark ? Color(hex: 0x21252B) : Color(hex: 0xEDF1F5))
        }
      }
    }
  }
  static func render<V: View>(
    _ view: V, _ directory: URL, _ name: String, _ width: CGFloat, _ height: CGFloat? = nil
  ) throws {
    let host = NSHostingView(
      rootView: view.frame(width: width, height: height).environment(\.colorScheme, .dark)
        .environment(\.displayScale, 2))
    let window = NSWindow(
      contentRect: .init(x: 0, y: 0, width: width, height: height ?? 760), styleMask: .borderless,
      backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    window.makeFirstResponder(host)
    for _ in 0..<4 {
      host.layoutSubtreeIfNeeded()
      if height == nil {
        window.setContentSize(.init(width: width, height: ceil(host.fittingSize.height)))
      }
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    host.layoutSubtreeIfNeeded()
    let bounds = host.bounds
    guard
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(width * 2), pixelsHigh: Int(bounds.height * 2),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { throw CocoaError(.fileWriteUnknown) }
    bitmap.size = bounds.size
    host.cacheDisplay(in: bounds, to: bitmap)
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
      throw CocoaError(.fileWriteUnknown)
    }
    try png.write(to: directory.appendingPathComponent(name + ".png"))
  }
}
struct KeepAwakePreviews: PreviewProvider {
  static var previews: some View { PopoverView(model: .preview()).preferredColorScheme(.dark) }
}
