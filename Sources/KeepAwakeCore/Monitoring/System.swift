import AppKit
import CoreGraphics
import Foundation
import IOKit.ps
import IOKit.pwr_mgt

public struct SystemBatteryMonitor: BatteryMonitoring {
  public init() {}
  public static func sample() -> BatterySnapshot {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
    else { return .init() }
    let power = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
    let ac = power.map { $0 == kIOPSACPowerValue }
    var unknown = false
    for source in sources {
      guard
        let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue()
          as? [String: Any], let kind = d[kIOPSTypeKey] as? String
      else {
        unknown = true
        continue
      }
      guard kind == kIOPSInternalBatteryType else { continue }
      var percent: Int?
      if let n = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int,
        max > 0, (0...max).contains(n)
      {
        percent = Int(Double(n) * 100 / Double(max))
      }
      return .init(
        internalBattery: true, percent: percent, onAC: ac, charging: d[kIOPSIsChargingKey] as? Bool)
    }
    return .init(internalBattery: unknown ? nil : false, onAC: ac)
  }
  public func snapshots() async -> AsyncStream<BatterySnapshot> {
    await Signals.stream(display: false, thermal: false) { Self.sample() }
  }
}
public struct SystemThermalMonitor: ThermalMonitoring {
  public init() {}
  public static func sample() -> ThermalSnapshot {
    let level: ThermalLevel =
      switch ProcessInfo.processInfo.thermalState {
      case .nominal: .nominal
      case .fair: .fair
      case .serious: .serious
      case .critical: .critical
      @unknown default: .unknown
      }
    return .init(level: level)
  }
  public func snapshots() async -> AsyncStream<ThermalSnapshot> {
    await Signals.stream(display: false, thermal: true) { Self.sample() }
  }
}
@MainActor private final class Signals {
  private var source: CFRunLoopSource?
  private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
  private var display = false
  private let emit: @Sendable () -> Void
  init(emit: @escaping @Sendable () -> Void) { self.emit = emit }
  nonisolated private static let displayEvent = Notification.Name("KeepAwakeDisplayChanged")
  static func stream<T: Sendable>(display: Bool, thermal: Bool, sample: @escaping @Sendable () -> T)
    -> AsyncStream<T>
  {
    let (stream, c) = AsyncStream<T>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let owner = Signals { c.yield(sample()) }
    owner.start(display: display, thermal: thermal)
    c.onTermination = { _ in Task { @MainActor in owner.close() } }
    owner.emit()
    return stream
  }
  func watch(_ center: NotificationCenter, _ name: Notification.Name) {
    tokens.append(
      (
        center,
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.emit()
        }
      ))
  }
  func start(display: Bool, thermal: Bool) {
    watch(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
    if thermal {
      watch(.default, ProcessInfo.thermalStateDidChangeNotification)
      return
    }
    if display {
      self.display = CGDisplayRegisterReconfigurationCallback(displayCallback, nil) == .success
      watch(.default, Self.displayEvent)
    }
    source = IOPSNotificationCreateRunLoopSource(
      { ptr in
        guard let ptr else { return }
        Unmanaged<Signals>.fromOpaque(ptr).takeUnretainedValue().emit()
      }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
    if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
  }
  func close() {
    if display { CGDisplayRemoveReconfigurationCallback(displayCallback, nil) }
    if let source { CFRunLoopSourceInvalidate(source) }
    for (center, token) in tokens { center.removeObserver(token) }
    tokens = []
  }
}
private func displayCallback(
  _: CGDirectDisplayID, _: CGDisplayChangeSummaryFlags, _: UnsafeMutableRawPointer?
) {
  DispatchQueue.main.async {
    NotificationCenter.default.post(name: .init("KeepAwakeDisplayChanged"), object: nil)
  }
}
public struct SystemCapabilityProbe: CapabilityProbing {
  public init() {}
  public func sample() -> ClosedLidCapability {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    defer { if root != 0 { IOObjectRelease(root) } }
    func flag(_ key: String) -> Bool? {
      guard root != 0 else { return nil }
      return
        (IORegistryEntryCreateCFProperty(root, key as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? NSNumber)?.boolValue
    }
    var model = [CChar](repeating: 0, count: 256)
    var size = model.count
    let name =
      sysctlbyname("hw.model", &model, &size, nil, 0) == 0
      ? String(decoding: model.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
      : "unknown"
    #if arch(arm64)
      let arch = Architecture.arm64
    #elseif arch(x86_64)
      let arch = Architecture.x86_64
    #else
      let arch = Architecture.unknown
    #endif
    var ids = [CGDirectDisplayID](repeating: 0, count: 64)
    var n: UInt32 = 0
    let external =
      CGGetOnlineDisplayList(64, &ids, &n) == .success
      ? ids.prefix(Int(n)).contains { CGDisplayIsBuiltin($0) == 0 } : nil
    let b = SystemBatteryMonitor.sample()
    return .init(
      model: name, architecture: arch, internalBattery: b.internalBattery,
      lidClosed: flag("AppleClamshellState"), lidCausesSleep: flag("AppleClamshellCausesSleep"),
      sleepDisabled: flag("SleepDisabled"), externalDisplay: external, onAC: b.onAC)
  }
}
public struct SystemClosedLidCapabilityService: ClosedLidCapabilityProviding {
  let probe: any CapabilityProbing
  public init(probe: any CapabilityProbing = SystemCapabilityProbe()) { self.probe = probe }
  public func sample() async -> ClosedLidCapability { probe.sample() }
  public func changes() async -> AsyncStream<Void> {
    await Signals.stream(display: true, thermal: false) { () }
  }
}
