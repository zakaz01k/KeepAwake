import Foundation
import Testing

@testable import KeepAwakeCore

@Suite(.timeLimit(.minutes(1)))
struct SessionPolicyTests {
  @Test func standard() async throws {
    let f = Fixture()
    let m = f.manager
    #expect(await m.launch().status == .idle)
    let state = try await m.start(mode: .standard)
    let id = try #require(state.record?.id)
    #expect(state.status == .active)
    #expect(await f.assertions.acquired == [id])
    await #expect(throws: KeepAwakeError.busy) { try await m.start(mode: .closedLid) }
    await #expect(throws: KeepAwakeError.busy) { try await m.register(.init(id: "a", label: "A")) }
    f.clock.advance(7, wallDelta: -100)
    async let first = m.stop()
    async let second = m.stop()
    let results = await [first, second]
    #expect(results.allSatisfy { $0.status == .idle && $0.record == nil })
    #expect(await f.assertions.released == [id])
    let history = try await m.history()
    #expect(history.count == 1)
    #expect(history.first?.record.id == id)
    #expect(history.first?.reason == .user)
    #expect(history.first?.elapsedSeconds == 7)
  }

  @Test func failedStartRollsBack() async throws {
    let f = Fixture()
    await f.assertions.failNext()
    let task = TrackedTask(id: "a", label: "A")
    await #expect(throws: KeepAwakeError.unavailable) { try await f.manager.register(task) }
    #expect(await f.manager.launch().status == .failed)
    #expect(await f.manager.tasks().isEmpty)
    #expect(await f.assertions.released.isEmpty)
    try await f.manager.register(task)
    #expect(await f.manager.launch().status == .active)
    await f.manager.stop(reason: .quit)
    #expect(await f.history.items.map(\.reason) == [.quit, .failure])
  }

  @Test(arguments: [true, false]) func nativeLosesEligibility(loseAC: Bool) async throws {
    let f = Fixture()
    await f.capability.hardware(display: true)
    let state = try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: true)
    #expect(state.status == .active)
    #expect(state.record?.strategy == .nativeClamshell)
    await f.capability.hardware(display: loseAC, ac: !loseAC)
    let limited = try await f.wait(for: .limited)
    #expect(limited.record?.strategy == .assertionOnly)
    #expect(await f.power.arms.isEmpty)
    await f.manager.stop()
  }

  @Test(arguments: [false, true]) func overrideLifecycle(switchToNative: Bool) async throws {
    let f = Fixture()
    let state = try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: true)
    let id = try #require(state.record?.id)
    #expect(state.status == .active)
    #expect(state.record?.strategy == .privilegedOverride)
    #expect(state.capability.sleepDisabled == true)
    #expect(await f.recovery.phases == [.intent, .armed])
    #expect(await f.recovery.state?.watchdogPID == 123)
    if switchToNative {
      let stream = await f.manager.snapshots()
      await f.capability.hardware(display: true)
      let native = await stream.first { $0.record?.strategy == .nativeClamshell }
      #expect(native?.capability.sleepDisabled == false)
      #expect(await f.recovery.state == nil)
    }
    #expect(await f.manager.stop().status == .idle)
    #expect(await f.recovery.phases == [.intent, .armed, .restoring])
    #expect(await f.power.restores == [id])
    #expect(await f.capability.sample().sleepDisabled == false)
    #expect(await f.recovery.state == nil)
  }

  @Test(
    arguments: [nil, .authorizationDenied, .untrustedHelper, .unavailable] as [KeepAwakeError?])
  func limited(error: KeepAwakeError?) async throws {
    let f = Fixture()
    await f.power.configure(error: error)
    let state = try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: error != nil)
    #expect(state.status == .limited)
    #expect(state.warning != nil)
    #expect(state.record?.strategy == .assertionOnly)
    #expect(await f.recovery.state == nil)
    #expect(await f.recovery.phases == (error == nil ? [] : [.intent]))
    #expect(await f.power.arms.count == (error == nil ? 0 : 1))
    await f.manager.stop()
    #expect(await f.power.restores.isEmpty)
  }

  @Test func desktop() async {
    let f = Fixture()
    await f.capability.hardware(laptop: false)
    await #expect(throws: KeepAwakeError.unsafe) {
      try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: true)
    }
    #expect(await f.power.arms.isEmpty)
    #expect(await f.assertions.released.count == 1)
  }

  @Test(arguments: [RecoveryPhase.intent, .armed]) func journalFailure(phase: RecoveryPhase) async {
    let f = Fixture()
    await f.recovery.fail(on: phase)
    await #expect(throws: KeepAwakeError.unavailable) {
      try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: true)
    }
    #expect(await f.power.arms.count == (phase == .intent ? 0 : 1))
    #expect(await f.capability.sample().sleepDisabled == false)
    #expect(await f.recovery.state == nil)
    #expect(await f.assertions.released.count == 1)
  }

  @Test func armVerification() async {
    let f = Fixture()
    await f.power.configure(arm: false)
    await #expect(throws: KeepAwakeError.recoveryRequired) {
      try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: true)
    }
    #expect(await f.power.restores.count == 1)
    #expect(await f.recovery.state == nil)
    #expect(await f.manager.launch().status == .failed)
  }

  @Test func lateAuthorization() async throws {
    let f = Fixture()
    await f.power.configure(pause: true)
    let events = await f.manager.snapshots()
    let start = Task { try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: true) }
    for await _ in f.power.entered.stream { break }
    let stop = Task { await f.manager.stop() }
    for await state in events where state.status == .stopping { break }
    await f.power.resume()
    await #expect(throws: KeepAwakeError.unsafe) { try await start.value }
    #expect(await stop.value.status == .idle)
    #expect(await f.assertions.released.count == 1)
    #expect(await f.power.restores.count == 1)
    #expect(await f.recovery.state == nil)
    #expect(await f.capability.sample().sleepDisabled == false)
  }

  @Test func timed() async throws {
    let f = Fixture()
    try await f.manager.start(mode: .standard, duration: .timed(seconds: 10))
    for await _ in f.clock.scheduled.stream { break }
    f.clock.advance(9, wallDelta: 200)
    #expect(try await f.manager.agent(.status).status == .active)
    f.clock.advance(1)
    _ = try await f.wait(for: .idle)
    #expect(await f.history.items.first?.reason == .deadline)
  }

  @Test(arguments: [0, 10] as [UInt64]) func smart(grace: UInt64) async throws {
    let f = Fixture(.init(graceSeconds: grace))
    let m = f.manager
    let a = TrackedTask(id: "a", label: "A")
    let first = try await m.agent(.start(a))
    #expect(first.record?.mode == .smart)
    try await m.register(.init(id: "b", label: "B"))
    #expect(await m.tasks().map(\.id) == ["a", "b"])
    await m.finish(id: "a")
    #expect(await m.launch().status == .active)
    await m.finish(id: "b")
    if grace > 0 {
      #expect(await m.launch().status == .grace)
      #expect(await m.launch().record?.graceUntil == f.clock.now().addingTimeInterval(10))
      for await _ in f.clock.scheduled.stream { break }
      f.clock.advance(10)
      _ = try await f.wait(for: .idle)
    }
    #expect(await m.launch().status == .idle)
    #expect(await f.history.items.first?.reason == .drained)
    #expect(await f.assertions.acquired.count == 1)
  }

  @Test func deadlineCapsGrace() async throws {
    let f = Fixture(.init(graceSeconds: 10))
    let m = f.manager
    let initial = try await m.start(mode: .smart, duration: .timed(seconds: 15))
    let task = TrackedTask(id: "a", label: "A")
    try await m.register(task)
    await m.finish(id: "a")
    for await limit in f.clock.scheduled.stream where limit == 10 { break }
    f.clock.advance(6)
    let resumed = try await m.agent(.start(task))
    #expect(resumed.status == .active)
    #expect(resumed.record?.id == initial.record?.id)
    #expect(resumed.record?.deadline == initial.record?.deadline)
    #expect(resumed.record?.graceUntil == nil)
    await m.finish(id: "a")
    #expect(await m.launch().record?.graceUntil == initial.record?.deadline)
    f.clock.advance(9)
    #expect(try await m.agent(.status).status == .idle)
    #expect(await f.history.items.first?.reason == .deadline)
  }

  @Test func cancelledCallerDuringAuthorization() async {
    let f = Fixture()
    await f.power.configure(pause: true)
    let start = Task { try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: true) }
    for await _ in f.power.entered.stream { break }
    start.cancel()
    await f.power.resume()
    await #expect(throws: CancellationError.self) { try await start.value }
    #expect(await f.power.restores.count == 1)
    #expect(await f.assertions.released.count == 1)
    #expect(await f.recovery.state == nil)
    #expect(await f.capability.sample().sleepDisabled == false)
  }

  @Test func safetyDuringAuthorization() async {
    let f = Fixture()
    await f.power.configure(pause: true)
    let events = await f.manager.snapshots()
    let start = Task { try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: true) }
    for await _ in f.power.entered.stream { break }
    await f.thermal.send(.init(level: .critical))
    for await state in events where state.status == .stopping { break }
    await f.power.resume()
    await #expect(throws: KeepAwakeError.unsafe) { try await start.value }
    #expect(await f.history.items.first?.reason == .thermal)
    #expect(await f.recovery.state == nil)
    #expect(await f.capability.sample().sleepDisabled == false)
  }

  @Test func staleIdentityRejectedBeforeAdmission() async {
    let f = Fixture(processes: [process(17, start: 12)])
    await #expect(throws: KeepAwakeError.invalidRequest) {
      try await f.manager.register(.init(id: "a", label: "A", root: process(17)))
    }
    #expect(await f.manager.tasks().isEmpty)
    #expect(await f.assertions.acquired.isEmpty)
  }

  @Test func unknownHardwareNeverElevates() async throws {
    let f = Fixture()
    await f.capability.hardware(laptop: nil, display: true)
    let state = try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: true)
    #expect(state.status == .limited)
    #expect(await f.power.arms.isEmpty)
    await f.manager.stop()
  }
}
