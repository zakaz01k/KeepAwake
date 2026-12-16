import Foundation

public actor SessionManager: SessionManaging, AgentSessionTracking {
  private let assertions: any PowerAssertionControlling, override: any PrivilegedSleepOverriding
  private let capability: any ClosedLidCapabilityProviding, battery: any BatteryMonitoring,
    thermal: any ThermalMonitoring
  private let processes: any ProcessMonitoring, store: any SettingsStoring,
    recovery: any RecoveryManaging
  private let diagnostics: any DiagnosticsLogging, archive: any SessionHistoryStoring,
    clock: any ClockControlling
  private let uuid: @Sendable () -> UUID
  private var state = SessionSnapshot(), settings = KeepAwakeSettings()
  private var listeners: [UUID: AsyncStream<SessionSnapshot>.Continuation] = [:]
  private var initialized = false, external = false
  private var generation: UInt64 = 0
  private var starting = false, acquired = false
  private var held = false, queue: [CheckedContinuation<Void, Never>] = []
  private var intent: RecoveryState?, armed = false
  private var startTime = 0.0, deadline: Double?, grace: Double?
  private var monitors: [Task<Void, Never>] = [], passiveMonitors: [Task<Void, Never>] = [],
    timer: Task<Void, Never>?
  private var tracked: [String: Task<Void, Never>] = [:], tokens: [String: UUID] = [:],
    times: [String: Double] = [:]
  private var requested: StopReason?, authorization: Task<Int32, Error>?
  public init(
    assertions: any PowerAssertionControlling = IOKitPowerAssertionService(),
    override: any PrivilegedSleepOverriding = PrivilegedSleepOverrideService(),
    capability: any ClosedLidCapabilityProviding = SystemClosedLidCapabilityService(),
    battery: any BatteryMonitoring = SystemBatteryMonitor(),
    thermal: any ThermalMonitoring = SystemThermalMonitor(),
    processes: any ProcessMonitoring = DarwinProcessMonitor(),
    settings: any SettingsStoring = UserDefaultsSettingsStore(),
    recovery: any RecoveryManaging = FileRecoveryManager(),
    diagnostics: any DiagnosticsLogging = DiagnosticsLogStore(),
    history: any SessionHistoryStoring = SessionHistoryStore(),
    clock: any ClockControlling = SystemClock(),
    uuid: @escaping @Sendable () -> UUID = { UUID() }
  ) {
    self.assertions = assertions
    self.override = override
    self.capability = capability
    self.battery = battery
    self.thermal = thermal
    self.processes = processes
    store = settings
    self.recovery = recovery
    self.diagnostics = diagnostics
    archive = history
    self.clock = clock
    self.uuid = uuid
  }
  // Serialize effects across suspension points. Safety and stop requests can still
  // invalidate preparation while the owning operation awaits authorization.
  private func enter() async {
    if !held {
      held = true
      return
    }
    await withCheckedContinuation { queue.append($0) }
  }
  private func leave() { if queue.isEmpty { held = false } else { queue.removeFirst().resume() } }
  private func publish(_ status: KeepAwakeStatus? = nil) {
    if let status {
      state.status = status
      let entry = DiagnosticLogEntry(
        timestamp: clock.now(), level: state.error == nil ? .info : .error, event: status.rawValue,
        sessionID: state.record?.id)
      Task { await diagnostics.record(entry) }
    }
    let ids = state.tasks.map(\.id)
    state.record?.taskIDs = ids
    listeners.values.forEach { $0.yield(state) }
  }
  public func snapshots() async -> AsyncStream<SessionSnapshot> {
    _ = await launch()
    let id = UUID()
    let (s, c) = AsyncStream<SessionSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
    listeners[id] = c
    c.yield(state)
    c.onTermination = { [weak self] _ in Task { await self?.remove(id) } }
    return s
  }
  private func remove(_ id: UUID) { listeners[id] = nil }
  public func history() async throws -> [SessionHistoryEntry] { try await archive.history() }
  public func liveCapability() async -> ClosedLidCapability { await capability.sample() }
  public func tasks() -> [TrackedTask] { state.tasks }
  public func currentSettings() async -> KeepAwakeSettings {
    _ = await launch()
    return settings
  }
  @discardableResult public func launch() async -> SessionSnapshot {
    await enter()
    defer { leave() }
    if !initialized { await inspect() }
    return state
  }
  private func ownerAlive(_ s: RecoveryState) async throws -> Bool {
    if intent?.sessionID == s.sessionID { return false }
    do { return try await processes.identify(pid: s.owner.pid) == s.owner } catch KeepAwakeError
      .unavailable
    { return false }
  }
  // Explicit acknowledgement permits assertions while retaining unreadable
  // evidence. Never treat a malformed journal as permission to mutate power.
  private func reviewedJournal(allowUnreadable: Bool) async throws -> RecoveryState? {
    do { return try await recovery.inspect() }
    catch is DecodingError where allowUnreadable { return nil }
    catch KeepAwakeError.unsafe where allowUnreadable { return nil }
  }
  private func startPassiveMonitors() async {
    guard passiveMonitors.isEmpty else { return }
    let bs = await battery.snapshots()
    let ts = await thermal.snapshots()
    let cs = await capability.changes()
    var bi = bs.makeAsyncIterator()
    var ti = ts.makeAsyncIterator()
    if let b = await bi.next() { state.battery = b }
    if let t = await ti.next() { state.thermal = t }
    passiveMonitors = [
      Task { [weak self] in
        for await b in bs { await self?.passiveUpdate(battery: b) }
      },
      Task { [weak self] in
        for await t in ts { await self?.passiveUpdate(thermal: t) }
      },
      Task { [weak self] in
        for await _ in cs { await self?.passiveUpdate(refreshCapability: true) }
      },
    ]
  }
  private func passiveUpdate(
    battery b: BatterySnapshot? = nil, thermal t: ThermalSnapshot? = nil,
    refreshCapability: Bool = false
  ) async {
    guard state.record == nil else { return }
    if let b { state.battery = b }
    if let t { state.thermal = t }
    if refreshCapability { state.capability = await capability.sample() }
    publish()
  }
  public func refreshEnvironment() async -> SessionSnapshot {
    await enter()
    defer { leave() }
    state.capability = await capability.sample()
    if !initialized {
      await inspect()
    } else if state.record == nil {
      publish()
    }
    return state
  }
  private func inspect() async {
    initialized = true
    await startPassiveMonitors()
    state.capability = await capability.sample()
    do {
      settings = try await store.load()
      try settings.validate()
      guard let disabled = state.capability.sleepDisabled else {
        throw KeepAwakeError.recoveryRequired
      }
      if let old = try await reviewedJournal(allowUnreadable: disabled && external) {
        guard !old.originalDisabled, try await !ownerAlive(old), !disabled else {
          throw KeepAwakeError.recoveryRequired
        }
        try await recovery.clear(session: old.sessionID)
        intent = nil
        armed = false
      }
      if !disabled {
        external = false
        if state.record == nil { armed = false }
      }
      guard !disabled || external else { throw KeepAwakeError.recoveryRequired }
      state.error = nil
      publish(.idle)
    } catch { block() }
  }
  private func block() {
    state.error = "Review the existing sleep setting and recovery journal."
    publish(.recoveryRequired)
  }
  @discardableResult public func acknowledgeExternalSleepDisabled() async throws -> SessionSnapshot
  {
    await enter()
    defer { leave() }
    guard state.record == nil, await capability.sample().sleepDisabled == true else {
      throw KeepAwakeError.unsafe
    }
    if let s = try await reviewedJournal(allowUnreadable: true) {
      guard s.phase == .intent, try await !ownerAlive(s) else { throw KeepAwakeError.busy }
      try await recovery.clear(session: s.sessionID)
    }
    external = true
    await inspect()
    return state
  }
  @discardableResult public func recover(forceExternalReset: Bool = false) async throws
    -> SessionSnapshot
  {
    await enter()
    defer { leave() }
    guard state.record == nil else { throw KeepAwakeError.busy }
    do {
      let old = try await reviewedJournal(allowUnreadable: forceExternalReset)
      if let old, try await ownerAlive(old) { throw KeepAwakeError.busy }
      guard let flag = await capability.sample().sleepDisabled else {
        throw KeepAwakeError.recoveryRequired
      }
      if flag {
        guard
          forceExternalReset
            || (old != nil && old?.phase != .intent && old?.originalDisabled == false)
        else { throw KeepAwakeError.recoveryRequired }
        try await override.restore(session: old?.sessionID ?? uuid())
        guard await capability.sample().sleepDisabled == false else {
          throw KeepAwakeError.recoveryRequired
        }
      }
      if let old { try await recovery.clear(session: old.sessionID) }
      intent = nil
      armed = false
      external = false
      await inspect()
      guard state.status == .idle else { throw KeepAwakeError.recoveryRequired }
      return state
    } catch {
      block()
      throw error
    }
  }
  private func safety() -> StopReason? {
    let b = state.battery
    if b.internalBattery != false {
      if b.onAC == false, let p = b.percent, p <= settings.releasePercent { return .battery }
      if settings.onlyWhileCharging && b.onAC != true { return .charging }
    }
    if settings.releaseOnCritical && state.thermal.level == .critical { return .thermal }
    return nil
  }
  private func reason() -> StopReason? {
    if let r = safety() ?? requested { return r }
    let now = clock.elapsed()
    if let deadline, now >= deadline { return .deadline }
    if let grace, now >= grace { return .drained }
    return nil
  }
  private func check() throws {
    if let r = reason() {
      requested = r
      throw KeepAwakeError.unsafe
    }
    try Task.checkCancellation()
  }
  private func show() {
    var warnings: [String] = []
    let limited = state.record?.strategy == .assertionOnly
    if limited {
      warnings.append("Closing the lid can put this Mac to sleep without an external display.")
    }
    if external { warnings.append("An external sleep override is enabled.") }
    if state.battery.onAC == false, let p = state.battery.percent, p <= settings.warningPercent {
      warnings.append("Low battery.")
    }
    if [.serious, .critical].contains(state.thermal.level) {
      warnings.append("High thermal pressure.")
    }
    state.warning = warnings.isEmpty ? nil : warnings.joined(separator: " ")
    publish(grace != nil ? .grace : limited ? .limited : .active)
  }
  private func valid(_ id: UUID, _ g: UInt64) -> Bool { state.record?.id == id && generation == g }
  private func watch(_ id: UUID, _ g: UInt64) async {
    let bs = await battery.snapshots()
    let ts = await thermal.snapshots()
    let cs = await capability.changes()
    var bi = bs.makeAsyncIterator()
    var ti = ts.makeAsyncIterator()
    state.battery = await bi.next() ?? .init()
    state.thermal = await ti.next() ?? .init()
    monitors = [
      Task { [weak self] in for await b in bs { await self?.event(id, g, b: b) } },
      Task { [weak self] in for await t in ts { await self?.event(id, g, t: t) } },
      Task { [weak self] in for await _ in cs { await self?.event(id, g, refresh: true) } },
    ]
  }
  private func schedule() {
    timer?.cancel()
    guard let id = state.record?.id, let limit = [deadline, grace].compactMap({ $0 }).min() else {
      return
    }
    let g = generation
    let clock = clock
    timer = Task { [weak self] in
      do {
        try await clock.sleep(seconds: limit - clock.elapsed())
        try Task.checkCancellation()
        await self?.event(id, g)
      } catch {}
    }
  }
  private func event(
    _ id: UUID, _ g: UInt64, b: BatterySnapshot? = nil, t: ThermalSnapshot? = nil,
    refresh: Bool = false
  ) async {
    guard valid(id, g) else { return }
    if let b { state.battery = b }
    if let t { state.thermal = t }
    if let r = reason(), r != .drained {
      requested = r
      authorization?.cancel()
      if state.status != .stopping { publish(.stopping) }
    }
    await enter()
    defer { leave() }
    guard valid(id, g) else { return }
    if let r = reason() {
      await end(r)
      return
    }
    if refresh || b != nil {
      state.capability = await capability.sample()
      do { try await selectStrategy(consent: false) } catch {
        await end(reason() ?? .failure)
        return
      }
    }
    if let r = reason() {
      await end(r)
    } else {
      show()
      schedule()
    }
  }
  @discardableResult public func start(
    mode: AwakeMode, duration: SessionDuration = .indefinite, allowPrivilegedOverride: Bool = false
  ) async throws -> SessionSnapshot {
    await enter()
    defer { leave() }
    try await begin(mode, duration, allowPrivilegedOverride, nil)
    return state
  }
  private func begin(
    _ mode: AwakeMode, _ duration: SessionDuration, _ consent: Bool, _ task: TrackedTask?
  ) async throws {
    guard state.record == nil else { throw KeepAwakeError.busy }
    try duration.validate()
    starting = true
    requested = nil
    defer { starting = false }
    await inspect()
    guard requested == nil else { throw CancellationError() }
    guard state.status == .idle else { throw KeepAwakeError.recoveryRequired }
    let id = uuid()
    let now = clock.now()
    generation &+= 1
    startTime = clock.elapsed()
    requested = nil
    var until: Date?
    if case .timed(let seconds) = duration {
      deadline = startTime + Double(seconds)
      until = now.addingTimeInterval(Double(seconds))
    }
    state.record = .init(
      id: id, mode: mode, duration: duration, startedAt: now, deadline: until,
      networkActive: settings.networkActive)
    if let task {
      state.tasks = [task]
      times[task.id] = startTime
    }
    state.warning = nil
    publish(.preparing)
    schedule()
    do {
      await watch(id, generation)
      try check()
      try await assertions.acquire(session: id, network: settings.networkActive)
      acquired = true
      try check()
      state.capability = await capability.sample()
      try check()
      try await selectStrategy(consent: consent)
      try check()
      if let task { track(task) }
      show()
    } catch {
      let r = reason() ?? .failure
      await end(r)
      throw error
    }
  }
  private func selectStrategy(consent: Bool) async throws {
    guard let record = state.record else { return }
    let lid = record.mode == .closedLid || (record.mode == .smart && settings.smartClosedLid)
    let c = state.capability
    guard !lid || c.internalBattery != false else { throw KeepAwakeError.unsafe }
    let native = c.internalBattery == true && c.onAC == true && c.externalDisplay == true
    if armed {
      if !lid || native || c.internalBattery != true || c.sleepDisabled != true {
        try await restore()
      } else {
        return
      }
    }
    if !lid {
      state.record?.strategy = nil
      return
    }
    if native && !external {
      state.record?.strategy = .nativeClamshell
      return
    }
    state.record?.strategy = .assertionOnly
    guard consent, !external, c.internalBattery == true, c.sleepDisabled == false else { return }
    var journal = RecoveryState(
      sessionID: record.id, owner: try await processes.identify(pid: getpid()),
      createdAt: clock.now(), deadline: record.deadline)
    try check()
    try await recovery.write(journal)
    intent = journal
    try check()
    let service = override
    let initial = journal
    let auth = Task { try await service.arm(initial) }
    authorization = auth
    defer { authorization = nil }
    do {
      journal.watchdogPID = try await auth.value
      armed = true
    } catch {
      if await capability.sample().sleepDisabled == false {
        try await recovery.clear(session: record.id)
        intent = nil
        if let e = error as? KeepAwakeError,
          [.authorizationDenied, .untrustedHelper, .unavailable].contains(e)
        {
          return
        }
      }
      throw error
    }
    journal.phase = .armed
    intent = journal
    try check()
    try await recovery.write(journal)
    state.capability = await capability.sample()
    guard state.capability.sleepDisabled == true else { throw KeepAwakeError.recoveryRequired }
    state.record?.strategy = .privilegedOverride
  }
  private func restore() async throws {
    guard var journal = intent else { return }
    if armed {
      journal.phase = .restoring
      do { try await recovery.write(journal) } catch {
        let log = DiagnosticLogEntry(
          level: .error, event: "restoreFailed", sessionID: journal.sessionID)
        Task { await diagnostics.record(log) }
      }
      try await override.restore(session: journal.sessionID)
      armed = false
    }
    state.capability = await capability.sample()
    guard state.capability.sleepDisabled == false else { throw KeepAwakeError.recoveryRequired }
    try await recovery.clear(session: journal.sessionID)
    intent = nil
    Task { await diagnostics.record(.init(event: "restored", sessionID: journal.sessionID)) }
  }
  @discardableResult public func stop(reason: StopReason = .user) async -> SessionSnapshot {
    if state.record != nil || starting {
      requested = safety() ?? reason
      authorization?.cancel()
      if state.record != nil && state.status != .stopping { publish(.stopping) }
    }
    await enter()
    defer { leave() }
    if state.record != nil { await end(self.reason() ?? reason) }
    return state
  }
  private func end(_ r: StopReason) async {
    guard var record = state.record else { return }
    generation &+= 1
    record.stopReason = r.rawValue
    state.record = record
    publish(.stopping)
    timer?.cancel()
    timer = nil
    monitors.forEach { $0.cancel() }
    monitors = []
    tracked.values.forEach { $0.cancel() }
    tracked = [:]
    tokens = [:]
    times = [:]
    var unresolved = false
    do { try await restore() } catch { unresolved = true }
    if acquired {
      await assertions.release(session: record.id)
      acquired = false
    }
    let entry = SessionHistoryEntry(
      record: record, endedAt: clock.now(), elapsedSeconds: max(0, clock.elapsed() - startTime),
      reason: r)
    try? await archive.append(entry)
    state.record = nil
    state.tasks = []
    state.warning = nil
    deadline = nil
    grace = nil
    requested = nil
    if unresolved {
      block()
    } else {
      state.error = r == .failure ? "Session failed." : nil
      publish(r == .failure ? .failed : .idle)
    }
  }
  @discardableResult public func updateSettings(_ value: KeepAwakeSettings) async throws
    -> SessionSnapshot
  {
    try value.validate()
    await enter()
    defer { leave() }
    if !initialized { await inspect() }
    if settings.launchAtLogin != value.launchAtLogin {
      try await store.setLoginItem(enabled: value.launchAtLogin)
    }
    try await store.save(value)
    settings = value
    if state.record != nil {
      if let r = reason() {
        await end(r)
        return state
      }
      state.capability = await capability.sample()
      do {
        try await selectStrategy(consent: false)
        if let r = reason() { await end(r) } else { show() }
      } catch {
        await end(.failure)
        throw error
      }
    }
    return state
  }
  private func track(_ task: TrackedTask) {
    guard task.root != nil, let id = state.record?.id else { return }
    let token = UUID()
    let g = generation
    let processes = processes
    tokens[task.id] = token
    tracked[task.id] = Task { [weak self] in
      for await update in await processes.observe(task) {
        guard !Task.isCancelled else { return }
        await self?.processUpdate(id, g, token, update)
        if update.finishedAt != nil { return }
      }
      if !Task.isCancelled { await self?.lost(id, g, task.id, token) }
    }
  }
  private func lost(_ id: UUID, _ g: UInt64, _ key: String, _ token: UUID) async {
    await enter()
    defer { leave() }
    guard valid(id, g), tokens[key] == token else { return }
    state.error = "Process monitoring failed. Finish the task manually."
    publish()
  }
  private func processUpdate(_ id: UUID, _ g: UInt64, _ token: UUID, _ task: TrackedTask) async {
    await enter()
    defer { leave() }
    guard valid(id, g), tokens[task.id] == token,
      let i = state.tasks.firstIndex(where: { $0.id == task.id })
    else { return }
    if task.finishedAt != nil {
      await finishLocked(task.id)
    } else if state.tasks[i] != task {
      state.tasks[i] = task
      publish()
    }
  }
  private func finishLocked(_ id: String) async {
    guard let i = state.tasks.firstIndex(where: { $0.id == id }) else { return }
    state.tasks.remove(at: i)
    tokens[id] = nil
    times[id] = nil
    tracked.removeValue(forKey: id)?.cancel()
    if let r = reason() {
      await end(r)
      return
    }
    if state.tasks.isEmpty {
      if settings.graceSeconds == 0 {
        await end(.drained)
        return
      }
      let delay = min(Double(settings.graceSeconds), (deadline ?? .infinity) - clock.elapsed())
      grace = clock.elapsed() + delay
      state.record?.graceUntil = clock.now().addingTimeInterval(delay)
      schedule()
    }
    show()
  }
  public func finish(id: String, result: Int32? = nil) async {
    await enter()
    defer { leave() }
    await finishLocked(id)
  }
  public func register(_ task: TrackedTask) async throws { _ = try await agent(.start(task)) }
  @discardableResult public func agent(_ request: AgentRequest) async throws -> SessionSnapshot {
    if case .recover = request { return try await recover() }
    await enter()
    defer { leave() }
    if !initialized { await inspect() }
    if state.record != nil, let r = reason() {
      await end(r)
      if case .start = request { throw KeepAwakeError.unsafe }
    }
    switch request {
    case .start(let input):
      try IPCProtocol.validate(id: input.id, label: input.label)
      var root: ProcessIdentity?
      if let p = input.root {
        root = try await processes.identify(pid: p.pid)
        guard root == p else { throw KeepAwakeError.invalidRequest }
        if state.record != nil, let r = reason() {
          await end(r)
          throw KeepAwakeError.unsafe
        }
      }
      if let old = state.tasks.first(where: { $0.id == input.id }) {
        guard old.root == root, old.label == input.label else { throw KeepAwakeError.conflict }
        return state
      }
      let task = TrackedTask(
        id: input.id, label: input.label, root: root,
        includeChildren: settings.includeChildren && input.includeChildren, startedAt: clock.now())
      if let record = state.record {
        guard record.mode == .smart else { throw KeepAwakeError.busy }
        if let r = reason() {
          await end(r)
          throw KeepAwakeError.unsafe
        }
        grace = nil
        state.record?.graceUntil = nil
        state.tasks.append(task)
        times[task.id] = clock.elapsed()
        track(task)
        schedule()
        show()
      } else {
        try await begin(.smart, .indefinite, false, task)
      }
    case .finish(let id, _):
      try IPCProtocol.validate(id: id)
      await finishLocked(id)
    case .list, .status:
      if let monitor = processes as? DarwinProcessMonitor {
        for task in state.tasks where task.root != nil {
          if let current = try? monitor.reconcile(task), current.finishedAt != nil {
            await finishLocked(task.id)
          }
        }
      }
    case .recover: break
    }
    return state
  }
  public func submit(_ command: SessionCommand) async throws -> SessionSnapshot {
    switch command {
    case .start(let mode, let duration): try await start(mode: mode, duration: duration)
    case .stop: await stop()
    case .recover: try await recover()
    case .agent(let r): try await agent(r)
    }
  }
  public func handle(_ request: IPCRequest) async throws -> IPCResult {
    try IPCProtocol.validate(request)
    switch request.op {
    case .start:
      var root: ProcessIdentity?
      if let pid = request.pid { root = try await processes.identify(pid: pid) }
      try await register(.init(id: request.id!, label: request.label!, root: root))
      return .init(id: request.id)
    case .finish:
      await finish(id: request.id!, result: request.result)
      return .init(id: request.id, finished: true)
    case .list:
      let tasks = try await agent(.list).tasks
      let offset = request.offset ?? 0
      guard offset <= tasks.count else { throw KeepAwakeError.invalidRequest }
      var page: [TrackedTask] = []
      var durations: [String: Double] = [:]
      var size = 0
      for var task in tasks.dropFirst(offset) {
        task.descendants = []
        size += try PrivateFile.encode(task).count + task.id.utf8.count + 50
        if size > 64000 { break }
        page.append(task)
        durations[task.id] = max(0, clock.elapsed() - (times[task.id] ?? clock.elapsed()))
      }
      let next = offset + page.count
      return .init(tasks: page, nextOffset: next < tasks.count ? next : nil, durations: durations)
    case .status, .recover:
      var snapshot = try await agent(request.op == .status ? .status : .recover)
      snapshot.tasks = []
      snapshot.record?.taskIDs = []
      return .init(snapshot: snapshot)
    }
  }
}
