import Foundation

public protocol PowerAssertionControlling: Sendable {
  func acquire(session: UUID, network: Bool) async throws
  func release(session: UUID) async
}
public protocol PrivilegedSleepOverriding: Sendable {
  func arm(_ intent: RecoveryState) async throws -> Int32
  func restore(session: UUID) async throws
}
public protocol ClosedLidCapabilityProviding: Sendable {
  func sample() async -> ClosedLidCapability
  func changes() async -> AsyncStream<Void>
}
public protocol BatteryMonitoring: Sendable {
  func snapshots() async -> AsyncStream<BatterySnapshot>
}
public protocol ThermalMonitoring: Sendable {
  func snapshots() async -> AsyncStream<ThermalSnapshot>
}
public protocol ProcessMonitoring: Sendable {
  func identify(pid: Int32) async throws -> ProcessIdentity
  func observe(_ task: TrackedTask) async -> AsyncStream<TrackedTask>
}
public protocol AgentSessionTracking: Sendable {
  func register(_ task: TrackedTask) async throws
  func finish(id: String, result: Int32?) async
  func tasks() async -> [TrackedTask]
}
public protocol SettingsStoring: Sendable {
  func load() async throws -> KeepAwakeSettings
  func save(_ value: KeepAwakeSettings) async throws
  func setLoginItem(enabled: Bool) async throws
}
public protocol RecoveryManaging: Sendable {
  func inspect() async throws -> RecoveryState?
  func write(_ state: RecoveryState) async throws
  func clear(session: UUID) async throws
}
public protocol DiagnosticsLogging: Sendable {
  func record(_ entry: DiagnosticLogEntry) async
  func entries() async -> AsyncStream<[DiagnosticLogEntry]>
}
public protocol SessionManaging: Sendable {
  func submit(_ command: SessionCommand) async throws -> SessionSnapshot
  func snapshots() async -> AsyncStream<SessionSnapshot>
}
public protocol ClockControlling: Sendable {
  func now() -> Date
  func elapsed() -> TimeInterval
  func sleep(seconds: TimeInterval) async throws
}
public struct SystemClock: ClockControlling {
  private let origin = ContinuousClock.now
  public init() {}
  public func now() -> Date { Date() }
  public func elapsed() -> Double {
    let c = origin.duration(to: .now).components
    return Double(c.seconds) + Double(c.attoseconds) / 1e18
  }
  public func sleep(seconds: Double) async throws {
    try await Task.sleep(for: .seconds(max(0, seconds)))
  }
}
public protocol SessionHistoryStoring: Sendable {
  func append(_ entry: SessionHistoryEntry) async throws
  func history() async throws -> [SessionHistoryEntry]
}
public protocol ProcessListing: Sendable { func processes() async -> [RunningProcessInfo] }
public protocol ProcessSampling: Sendable {
  func identify(pid: Int32) throws -> ProcessIdentity
  func all() throws -> [ProcessIdentity]
}
public protocol CapabilityProbing: Sendable { func sample() -> ClosedLidCapability }
public protocol LoginItemManaging: Sendable { func set(enabled: Bool) async throws }
public protocol IOPMAssertionAdapter: Sendable {
  func create(network: Bool) throws -> UInt32
  func release(_ id: UInt32)
}
public protocol PrivilegedAuthorizationRunning: Sendable {
  func run(arguments: [String]) async throws
}
