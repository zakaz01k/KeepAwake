import Foundation
import Testing

@testable import KeepAwakeCore

final class FakeClock: ClockControlling, @unchecked Sendable {
  private let lock = NSLock()
  private var time = 0.0, wall = Date(timeIntervalSince1970: 1_700_000_000)
  private var sleepers: [UUID: (Double, AsyncStream<Void>.Continuation)] = [:]
  let scheduled = AsyncStream<Double>.makeStream()

  func now() -> Date { lock.withLock { wall } }
  func elapsed() -> Double { lock.withLock { time } }
  func advance(_ seconds: Double, wallDelta: Double? = nil) {
    lock.withLock {
      time += seconds
      wall.addTimeInterval(wallDelta ?? seconds)
      for (id, (limit, continuation)) in sleepers where limit <= time {
        sleepers[id] = nil
        continuation.finish()
      }
    }
  }
  func sleep(seconds: Double) async throws {
    try Task.checkCancellation()
    guard seconds > 0 else { return }
    let id = UUID()
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    lock.withLock {
      sleepers[id] = (time + seconds, continuation)
      scheduled.continuation.yield(time + seconds)
    }
    defer { lock.withLock { sleepers[id] = nil } }
    for await _ in stream {}
    try Task.checkCancellation()
  }
}

final class FakeAssertionAdapter: IOPMAssertionAdapter, @unchecked Sendable {
  private let lock = NSLock()
  private var requests: [Bool] = [], releases: [UInt32] = []
  private let failAt: Int?
  init(failAt: Int? = nil) { self.failAt = failAt }
  var created: [Bool] { lock.withLock { requests } }
  var released: [UInt32] { lock.withLock { releases } }
  func create(network: Bool) throws -> UInt32 {
    try lock.withLock {
      requests.append(network)
      if requests.count == failAt { throw KeepAwakeError.unavailable }
      return UInt32(requests.count)
    }
  }
  func release(_ id: UInt32) { lock.withLock { releases.append(id) } }
}

actor FakeAssertions: PowerAssertionControlling {
  var acquired: [UUID] = [], released: [UUID] = []
  var fail = false
  func failNext() { fail = true }
  func acquire(session: UUID, network: Bool) throws {
    if fail {
      fail = false
      throw KeepAwakeError.unavailable
    }
    acquired.append(session)
  }
  func release(session: UUID) { released.append(session) }
}

actor FakeCapabilityService: ClosedLidCapabilityProviding {
  private var value = ClosedLidCapability(
    internalBattery: true, sleepDisabled: false, externalDisplay: false, onAC: true)
  private var listeners: [AsyncStream<Void>.Continuation] = []
  func sample() -> ClosedLidCapability { value }
  func changes() -> AsyncStream<Void> {
    let pair = AsyncStream<Void>.makeStream()
    listeners.append(pair.continuation)
    return pair.stream
  }
  func setFlag(_ flag: Bool?) { value.sleepDisabled = flag }
  func hardware(laptop: Bool? = true, display: Bool = false, ac: Bool = true) {
    value.internalBattery = laptop
    value.externalDisplay = display
    value.onAC = ac
    for listener in listeners { listener.yield() }
  }
}

actor FakeRecoveryManager: RecoveryManaging {
  var state: RecoveryState?
  var phases: [RecoveryPhase] = []
  private var failure: RecoveryPhase?
  func fail(on phase: RecoveryPhase) { failure = phase }
  func inspect() -> RecoveryState? { state }
  func write(_ value: RecoveryState) throws {
    if failure == value.phase { throw KeepAwakeError.unavailable }
    phases.append(value.phase)
    state = value
  }
  func clear(session: UUID) throws {
    guard state?.sessionID == session else { throw KeepAwakeError.unsafe }
    state = nil
  }
}

actor FakePrivilegedOverride: PrivilegedSleepOverriding {
  let capability: FakeCapabilityService
  let recovery: FakeRecoveryManager
  let entered = AsyncStream<Void>.makeStream()
  private var gate: CheckedContinuation<Void, Never>?
  private var paused = false, armChangesFlag = true, restoreChangesFlag = true
  private var failure: KeepAwakeError?
  var arms: [UUID] = [], restores: [UUID] = []
  init(_ capability: FakeCapabilityService, _ recovery: FakeRecoveryManager) {
    self.capability = capability
    self.recovery = recovery
  }
  func configure(
    error: KeepAwakeError? = nil, pause: Bool = false,
    arm: Bool = true, restore: Bool = true
  ) {
    failure = error
    paused = pause
    armChangesFlag = arm
    restoreChangesFlag = restore
  }
  func resume() {
    gate?.resume()
    gate = nil
  }
  func arm(_ intent: RecoveryState) async throws -> Int32 {
    #expect(await recovery.inspect() == intent)
    #expect(intent.phase == .intent)
    arms.append(intent.sessionID)
    if paused {
      await withCheckedContinuation {
        gate = $0
        entered.continuation.yield()
      }
    }
    if let failure { throw failure }
    if armChangesFlag { await capability.setFlag(true) }
    return 123
  }
  func restore(session: UUID) async {
    if arms.contains(session) { #expect(await recovery.inspect()?.phase == .restoring) }
    restores.append(session)
    if restoreChangesFlag { await capability.setFlag(false) }
  }
}

actor FakeMonitor<Value: Sendable> {
  private var value: Value
  private var listeners: [AsyncStream<Value>.Continuation] = []
  init(_ value: Value) { self.value = value }
  func snapshots() -> AsyncStream<Value> {
    let pair = AsyncStream<Value>.makeStream()
    listeners.append(pair.continuation)
    pair.continuation.yield(value)
    return pair.stream
  }
  func send(_ next: Value) {
    value = next
    for listener in listeners { listener.yield(next) }
  }
}
extension FakeMonitor: BatteryMonitoring where Value == BatterySnapshot {}
extension FakeMonitor: ThermalMonitoring where Value == ThermalSnapshot {}
typealias FakeBatteryMonitor = FakeMonitor<BatterySnapshot>
typealias FakeThermalMonitor = FakeMonitor<ThermalSnapshot>

func process(_ pid: Int32, parent: Int32 = 1, start: Int64 = 10) -> ProcessIdentity {
  .init(
    pid: pid, executablePath: "/test/tool", startSeconds: start,
    startMicroseconds: 0, parentPID: parent)
}

struct FakeProcessSampler: ProcessSampling {
  var values: [ProcessIdentity] = []
  var failure: KeepAwakeError?
  func identify(pid: Int32) throws -> ProcessIdentity {
    if let failure { throw failure }
    guard let p = values.first(where: { $0.pid == pid }) else { throw KeepAwakeError.unavailable }
    return p
  }
  func all() throws -> [ProcessIdentity] {
    if let failure { throw failure }
    return values
  }
}

actor FakeLoginItemManager: LoginItemManaging {
  var enabled = false
  func set(enabled: Bool) { self.enabled = enabled }
}
actor FakeSettingsStore: SettingsStoring {
  let login = FakeLoginItemManager()
  var value: KeepAwakeSettings
  init(_ value: KeepAwakeSettings) { self.value = value }
  func load() -> KeepAwakeSettings { value }
  func save(_ value: KeepAwakeSettings) { self.value = value }
  func setLoginItem(enabled: Bool) async { await login.set(enabled: enabled) }
}
actor FakeHistoryStore: SessionHistoryStoring {
  var items: [SessionHistoryEntry] = []
  func append(_ entry: SessionHistoryEntry) { items.insert(entry, at: 0) }
  func history() -> [SessionHistoryEntry] { items }
}
actor FakeDiagnosticsLogger: DiagnosticsLogging {
  var items: [DiagnosticLogEntry] = []
  func record(_ entry: DiagnosticLogEntry) { items.append(entry) }
  func entries() -> AsyncStream<[DiagnosticLogEntry]> {
    let snapshot = items
    return AsyncStream {
      $0.yield(snapshot)
      $0.finish()
    }
  }
}

struct Fixture: Sendable {
  let clock = FakeClock(), assertions = FakeAssertions(), capability = FakeCapabilityService()
  let battery = FakeBatteryMonitor(.init(internalBattery: true, percent: 80, onAC: true))
  let thermal = FakeThermalMonitor(.init(level: .nominal))
  let recovery = FakeRecoveryManager(), history = FakeHistoryStore()
  let power: FakePrivilegedOverride
  let manager: SessionManager
  init(_ settings: KeepAwakeSettings = .init(), processes: [ProcessIdentity] = [process(getpid())])
  {
    power = FakePrivilegedOverride(capability, recovery)
    manager = SessionManager(
      assertions: assertions, override: power, capability: capability, battery: battery,
      thermal: thermal,
      processes: DarwinProcessMonitor(
        sampler: FakeProcessSampler(values: processes), clock: clock),
      settings: FakeSettingsStore(settings), recovery: recovery,
      diagnostics: FakeDiagnosticsLogger(),
      history: history, clock: clock)
  }
  func wait(for status: KeepAwakeStatus) async throws -> SessionSnapshot {
    let stream = await manager.snapshots()
    let result = await stream.first { $0.status == status }
    return try #require(result)
  }
}
