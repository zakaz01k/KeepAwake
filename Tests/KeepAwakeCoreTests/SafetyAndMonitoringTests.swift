import Foundation
import Testing

@testable import KeepAwakeCore

@Suite(.timeLimit(.minutes(1)))
struct SafetyAndMonitoringTests {
  @Test func batteryBoundaries() async throws {
    let f = Fixture()
    await f.battery.send(.init(internalBattery: true, percent: 26, onAC: false))
    #expect(try await f.manager.start(mode: .standard).warning == nil)
    let events = await f.manager.snapshots()
    await f.battery.send(.init(internalBattery: true, percent: 25, onAC: false))
    let warning = await events.first { $0.battery.percent == 25 }
    #expect(warning?.status == .active)
    #expect(warning?.warning != nil)
    await f.battery.send(.init(internalBattery: true, percent: 20, onAC: false))
    _ = try await f.wait(for: .idle)
    #expect(await f.history.items.first?.reason == .battery)
    await #expect(throws: KeepAwakeError.unsafe) { try await f.manager.start(mode: .standard) }
    #expect(await f.assertions.acquired.count == 1)
  }

  @Test(arguments: [false, nil] as [Bool?]) func requireAC(ac: Bool?) async {
    let f = Fixture(.init(onlyWhileCharging: true))
    await f.battery.send(.init(internalBattery: true, percent: 70, onAC: ac))
    await #expect(throws: KeepAwakeError.unsafe) { try await f.manager.start(mode: .standard) }
    #expect(await f.assertions.acquired.isEmpty)
  }

  @Test func desktopExempt() async throws {
    let f = Fixture(.init(onlyWhileCharging: true))
    await f.battery.send(.init(internalBattery: false))
    #expect(try await f.manager.start(mode: .standard).status == .active)
    await f.manager.stop()
  }

  @Test(arguments: [true, false]) func chargingPolicy(unplug: Bool) async throws {
    let f = Fixture(.init(onlyWhileCharging: unplug))
    await f.battery.send(.init(internalBattery: true, percent: 100, onAC: unplug, charging: false))
    try await f.manager.start(mode: .standard)
    if unplug {
      await f.battery.send(.init(internalBattery: true, percent: 100, onAC: false))
    } else {
      try await f.manager.updateSettings(.init(onlyWhileCharging: true))
    }
    _ = try await f.wait(for: .idle)
    #expect(await f.history.items.first?.reason == .charging)
  }

  @Test(arguments: [true, false]) func thermal(release: Bool) async throws {
    let f = Fixture(.init(releaseOnCritical: release))
    await f.thermal.send(.init(level: .serious))
    let state = try await f.manager.start(mode: .standard)
    #expect(state.warning != nil)
    #expect(state.status == .active)
    let events = await f.manager.snapshots()
    await f.thermal.send(.init(level: .critical))
    if release {
      _ = try await f.wait(for: .idle)
      #expect(await f.history.items.first?.reason == .thermal)
    } else {
      let hot = await events.first { $0.thermal.level == .critical }
      #expect(hot?.status == .active)
      #expect(hot?.warning != nil)
      await f.manager.stop()
    }
  }

  @Test func safetyDuringGrace() async throws {
    let f = Fixture(.init(smartClosedLid: true))
    try await f.manager.register(.init(id: "a", label: "A"))
    await f.manager.finish(id: "a")
    let grace = await f.manager.launch()
    #expect(grace.status == .grace)
    #expect(grace.warning != nil)
    await f.thermal.send(.init(level: .critical))
    _ = try await f.wait(for: .idle)
    #expect(await f.history.items.first?.reason == .thermal)
    #expect(await f.assertions.released.count == 1)
  }

  private func reconcile(_ task: TrackedTask, _ values: [ProcessIdentity]) throws -> TrackedTask {
    try DarwinProcessMonitor(sampler: FakeProcessSampler(values: values), clock: FakeClock())
      .reconcile(task)
  }

  @Test func pidReuse() throws {
    let root = process(2)
    let task = TrackedTask(id: "a", label: "A", root: root)
    var path = root
    var micro = root
    path.executablePath = "/other"
    micro.startMicroseconds += 1
    for reused in [path, micro, process(2, start: 11)] {
      #expect(try reconcile(task, [reused, process(3, parent: 2)]).finishedAt != nil)
    }
    #expect(Set([root, process(2, parent: 99)]).count == 1)
  }

  @Test func descendants() throws {
    let root = process(2)
    let child = process(3, parent: 2)
    let grandchild = process(4, parent: 3)
    let values = [grandchild, child, root, process(5, parent: 2, start: 9)]
    var task = TrackedTask(id: "a", label: "A", root: root)
    let tracked = try reconcile(task, values)
    #expect(tracked.descendants == [child, grandchild])
    let orphan = try reconcile(tracked, [process(4)])
    #expect(orphan.descendants == [grandchild])
    #expect(orphan.finishedAt == nil)
    #expect(try reconcile(orphan, []).finishedAt != nil)
    task.includeChildren = false
    #expect(try reconcile(task, values).descendants.isEmpty)
  }

  @Test func persistentSamplingError() async {
    let clock = FakeClock()
    let monitor = DarwinProcessMonitor(
      sampler: FakeProcessSampler(failure: .indeterminate), clock: clock)
    let stream = await monitor.observe(.init(id: "a", label: "A", root: process(2)))
    var sleeps = clock.scheduled.stream.makeAsyncIterator()
    for limit in [1.0, 2.0] {
      #expect(await sleeps.next() == limit)
      clock.advance(1)
    }
    var updates = stream.makeAsyncIterator()
    #expect(await updates.next() == nil)
  }
}
