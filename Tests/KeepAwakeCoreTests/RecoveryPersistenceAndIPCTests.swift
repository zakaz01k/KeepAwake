import Darwin
import Foundation
import Testing

@testable import KeepAwakeCore

private func temporaryDirectory() -> URL {
  URL(fileURLWithPath: "/private/tmp/ka-ipc-test-" + UUID().uuidString)
}

private func journal(_ phase: RecoveryPhase = .intent) -> RecoveryState {
  .init(
    sessionID: UUID(), owner: process(71), phase: phase,
    createdAt: Date(timeIntervalSince1970: 1_700_000_000))
}

struct RecoveryTests {
  @Test func privateAtomicJournal() async throws {
    let dir = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("recovery-state.json")
    let store = FileRecoveryManager(directory: dir)
    var state = journal()
    try await store.write(state)
    #expect(try await store.inspect() == state)
    var before = stat()
    var after = stat()
    var directory = stat()
    try #require(lstat(file.path, &before) == 0)
    try #require(lstat(dir.path, &directory) == 0)
    #expect(before.st_mode & 0o777 == 0o600)
    #expect(directory.st_mode & 0o777 == 0o700)
    state.phase = .armed
    try await store.write(state)
    try #require(lstat(file.path, &after) == 0)
    #expect(before.st_ino != after.st_ino)
    await #expect(throws: KeepAwakeError.busy) { try await store.write(journal()) }
    await #expect(throws: KeepAwakeError.unsafe) { try await store.clear(session: UUID()) }
    #expect(try await store.inspect() == state)
    try await store.clear(session: state.sessionID)
    #expect(try await store.inspect() == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
  }

  @Test func corruptAndSymlink() async throws {
    let dir = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("recovery-state.json")
    let store = FileRecoveryManager(directory: dir)
    try await store.write(journal())
    try Data("{".utf8).write(to: file)
    await #expect(throws: DecodingError.self) { try await store.inspect() }
    try FileManager.default.removeItem(at: file)
    try FileManager.default.createSymbolicLink(
      at: file, withDestinationURL: dir.appendingPathComponent("other"))
    await #expect(throws: KeepAwakeError.unsafe) { try await store.inspect() }
    await #expect(throws: KeepAwakeError.unsafe) { try await store.write(journal()) }
  }

  @Test(arguments: RecoveryPhase.allCases, [true, false, nil] as [Bool?])
  func orphaned(phase: RecoveryPhase, flag: Bool?) async throws {
    let f = Fixture(processes: [])
    let state = journal(phase)
    try await f.recovery.write(state)
    await f.capability.setFlag(flag)
    let launch = await f.manager.launch()
    if flag == false {
      #expect(launch.status == .idle)
      #expect(await f.recovery.state == nil)
      #expect(await f.power.restores.isEmpty)
      return
    }
    #expect(launch.status == .recoveryRequired)
    #expect(await f.recovery.state == state)
    if flag == nil || phase == .intent {
      await #expect(throws: KeepAwakeError.recoveryRequired) { try await f.manager.recover() }
      #expect(await f.power.restores.isEmpty)
      #expect(await f.recovery.state == state)
      return
    }
    #expect(try await f.manager.recover().status == .idle)
    #expect(await f.power.restores == [state.sessionID])
    #expect(await f.recovery.state == nil)
    #expect(await f.capability.sample().sleepDisabled == false)
  }

  @Test(arguments: RecoveryPhase.allCases, [true, false, nil] as [Bool?])
  func liveOwner(phase: RecoveryPhase, flag: Bool?) async throws {
    let state = journal(phase)
    let f = Fixture(processes: [state.owner])
    try await f.recovery.write(state)
    await f.capability.setFlag(flag)
    #expect(await f.manager.launch().status == .recoveryRequired)
    await #expect(throws: KeepAwakeError.busy) {
      try await f.manager.recover(forceExternalReset: true)
    }
    #expect(await f.recovery.state == state)
    #expect(await f.power.restores.isEmpty)
  }

  @Test func reusedOwnerPID() async throws {
    let f = Fixture(processes: [process(71, start: 20)])
    try await f.recovery.write(journal(.armed))
    #expect(await f.manager.launch().status == .idle)
    #expect(await f.recovery.state == nil)
  }

  @Test func unknownFlag() async {
    let f = Fixture()
    await f.capability.setFlag(nil)
    #expect(await f.manager.launch().status == .recoveryRequired)
    await #expect(throws: KeepAwakeError.recoveryRequired) {
      try await f.manager.recover(forceExternalReset: true)
    }
    #expect(await f.power.restores.isEmpty)
  }

  @Test func externalOverride() async throws {
    let f = Fixture()
    await f.capability.setFlag(true)
    #expect(await f.manager.launch().status == .recoveryRequired)
    await #expect(throws: KeepAwakeError.recoveryRequired) {
      try await f.manager.start(mode: .standard)
    }
    await #expect(throws: KeepAwakeError.recoveryRequired) { try await f.manager.recover() }
    #expect(try await f.manager.acknowledgeExternalSleepDisabled().status == .idle)
    let state = try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: true)
    #expect(state.record?.strategy == .assertionOnly)
    await f.manager.stop()
    #expect(await f.capability.sample().sleepDisabled == true)
    #expect(await f.power.arms.isEmpty)
    #expect(await f.power.restores.isEmpty)
    #expect(try await f.manager.recover(forceExternalReset: true).status == .idle)
    #expect(await f.capability.sample().sleepDisabled == false)
    #expect(await f.power.restores.count == 1)
  }

  @Test func unverifiedRestore() async throws {
    let f = Fixture()
    await f.power.configure(restore: false)
    try await f.manager.start(mode: .closedLid, allowPrivilegedOverride: true)
    #expect(await f.manager.stop().status == .recoveryRequired)
    #expect(await f.assertions.released.count == 1)
    #expect(await f.recovery.state?.phase == .restoring)
    await #expect(throws: KeepAwakeError.recoveryRequired) { try await f.manager.recover() }
    #expect(await f.manager.launch().status == .recoveryRequired)
    #expect(await f.recovery.state?.phase == .restoring)
    await f.power.configure()
    #expect(try await f.manager.recover().status == .idle)
    #expect(await f.recovery.state == nil)
  }
}

struct PersistenceTests {
  @Test func settings() async throws {
    let dir = temporaryDirectory()
    try PrivateFile.directory(dir)
    defer { try? FileManager.default.removeItem(at: dir) }
    let suite = dir.appendingPathComponent("settings").path
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let login = FakeLoginItemManager()
    let store = UserDefaultsSettingsStore(suiteName: suite, login: login)
    defaults.set(Data(#"{"version":0,"networkActive":true}"#.utf8), forKey: "KeepAwake.settings")
    #expect(try await store.load() == KeepAwakeSettings(networkActive: true))
    let value = KeepAwakeSettings(onlyWhileCharging: true, graceSeconds: 17)
    try await store.save(value)
    #expect(try await store.load() == value)
    try await store.setLoginItem(enabled: true)
    #expect(await login.enabled)
    for invalid in [
      KeepAwakeSettings(warningPercent: 20), .init(releasePercent: 26),
      .init(releasePercent: -1), .init(warningPercent: 101), .init(version: 2),
    ] {
      await #expect(throws: KeepAwakeError.invalidRequest) { try await store.save(invalid) }
    }
    #expect(try await store.load() == value)
  }

  @Test func diagnostics() async throws {
    let dir = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let log = DiagnosticsLogStore(directory: dir)
    let file = dir.appendingPathComponent("events-0.jsonl")
    await log.record(.init(event: "launch"))
    for i in 1...500 { await log.record(.init(event: "active", message: String(i))) }
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: 1_048_576)
    try handle.close()
    await log.record(
      .init(
        subsystem: "/secret", event: "unknown", message: "/secret/path",
        fields: ["token": "secret"]))
    var entries = await log.entries().makeAsyncIterator()
    let ring = try #require(await entries.next())
    #expect(ring.count == 500)
    #expect(ring.first?.message == "2")
    #expect(ring.last?.event == "redacted")
    #expect(ring.last?.subsystem == "session")
    #expect(ring.last?.message == "[redacted]")
    #expect(ring.last?.fields.isEmpty == true)
    let data = try Data(contentsOf: file)
    #expect(data.last == 10)
    #expect(!String(decoding: data, as: UTF8.self).contains("secret"))
    #expect(
      FileManager.default.fileExists(atPath: dir.appendingPathComponent("events-1.jsonl").path))
    await log.clear()
    #expect(await entries.next() == [])
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
  }
}

@Suite(.timeLimit(.minutes(1)))
struct IPCTests {
  // stop() schedules asynchronous descriptor cleanup. The lock is released last.
  private func stop(_ server: LocalIPCServer, at url: URL) async throws {
    await server.stop()
    try await blocking {
      let fd = open(url.appendingPathExtension("lock").path, O_RDWR | O_NOFOLLOW)
      guard fd >= 0 else { throw KeepAwakeError.unavailable }
      defer { close(fd) }
      guard flock(fd, LOCK_EX) == 0 else { throw KeepAwakeError.unavailable }
    }
  }

  @Test func roundTrip() async throws {
    let dir = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("ipc.sock")
    let f = Fixture(.init(graceSeconds: 0))
    let server = LocalIPCServer(socketURL: url)
    let client = LocalIPCClient(socketURL: url)
    try await server.start { try await f.manager.handle($0) }
    do {
      let request = IPCRequest(op: .start, id: "build-7", label: "Build")
      let reply = try await client.send(request)
      #expect(reply.requestID == request.requestID)
      #expect(reply.result?.id == request.id)
      #expect(try await client.send(request).ok)
      #expect(await f.manager.tasks().count == 1)
      let conflict = try await client.send(.init(op: .start, id: request.id, label: "Other"))
      #expect(conflict.error?.code == "conflict")
      let status = try await client.send(.init(op: .status))
      #expect(status.result?.snapshot?.status == .active)
      #expect(status.result?.snapshot?.tasks.isEmpty == true)
      f.clock.advance(5)
      let page = try await client.send(.init(op: .list))
      #expect(page.result?.durations == ["build-7": 5])
      for _ in 0..<2 {
        let finish = try await client.send(.init(op: .finish, id: request.id))
        #expect(finish.result?.finished == true)
      }
      #expect(await f.manager.launch().status == .idle)

      let ids = (0..<200).map { "id-\($0)" }
      for id in ids {
        try await f.manager.register(.init(id: id, label: String(repeating: "x", count: 256)))
      }
      f.clock.advance(9)
      var seen: [String] = []
      repeat {
        let response = try await client.send(.init(op: .list, offset: seen.count))
        let result = try #require(response.result)
        let tasks = try #require(result.tasks)
        try #require(!tasks.isEmpty)
        if seen.isEmpty { #expect(result.nextOffset != nil) }
        seen += tasks.map(\.id)
        #expect(tasks.allSatisfy { result.durations?[$0.id] == 9 })
        guard let next = result.nextOffset else { break }
        try #require(next == seen.count && next < ids.count)
      } while true
      #expect(seen == ids)
      await f.manager.stop()
    } catch {
      try await stop(server, at: url)
      throw error
    }
    try await stop(server, at: url)
  }

  @Test func validation() async throws {
    let client = LocalIPCClient(socketURL: temporaryDirectory().appendingPathComponent("ipc.sock"))
    let invalid: [IPCRequest] = [
      .init(op: .start, id: "bad/id", label: "x"), .init(op: .finish, id: ""),
      .init(op: .finish, id: String(repeating: "a", count: 129)),
      .init(op: .start, id: "a", label: String(repeating: "é", count: 129)),
      .init(op: .start, id: "a", label: "a\nb"), .init(op: .start, id: "a", label: ""),
      .init(op: .start, id: "a", label: "x", pid: 0), .init(op: .start, id: "a"),
      .init(version: 2, op: .status), .init(op: .list, offset: -1),
      .init(op: .status, id: "x"), .init(op: .status, result: 1),
      .init(op: .finish, id: "a", label: "x"),
    ]
    for request in invalid {
      await #expect(throws: KeepAwakeError.invalidRequest) { try await client.send(request) }
    }
    try IPCProtocol.validate(
      id: String(repeating: "a.-_", count: 32),
      label: String(repeating: "é", count: 128))
    #expect(throws: KeepAwakeError.pathTooLong) {
      try Socket.address(URL(fileURLWithPath: "/" + String(repeating: "é", count: 60))) { _, _ in 0
      }
    }
  }

  @Test func frameBoundaries() throws {
    let limit = IPCProtocol.maxFrame
    #expect(try Socket.frame(String(repeating: "x", count: limit - 3)).count == limit)
    #expect(throws: KeepAwakeError.invalidRequest) {
      try Socket.frame(String(repeating: "x", count: limit - 2))
    }
    let invalid = [
      Data("{\n".utf8), Data([0xff, 10]), Data("1\n2\n".utf8),
      Data(repeating: 32, count: limit) + Data([10]),
    ]
    for bytes in invalid {
      var pair: [Int32] = [-1, -1]
      try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
      defer {
        close(pair[0])
        close(pair[1])
      }
      var capacity = Int32(limit * 2)
      try #require(setsockopt(pair[0], SOL_SOCKET, SO_SNDBUF, &capacity, 4) == 0)
      try FileHandle(fileDescriptor: pair[0], closeOnDealloc: false).write(contentsOf: bytes)
      shutdown(pair[0], SHUT_WR)
      #expect(throws: KeepAwakeError.invalidRequest) {
        try Socket.receive(Int.self, from: pair[1])
      }
    }
  }

  @Test func staleSocketAndCleanRestart() async throws {
    let dir = temporaryDirectory()
    try PrivateFile.directory(dir)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("ipc.sock")
    let fd = try Socket.listenAt(url)
    close(fd)
    let server = LocalIPCServer(socketURL: url)
    for _ in 0..<2 {
      try await server.start { _ in .init(finished: true) }
      let other = LocalIPCServer(socketURL: url)
      await #expect(throws: KeepAwakeError.busy) { try await other.start { _ in .init() } }
      let reply = try await LocalIPCClient(socketURL: url).send(.init(op: .status))
      #expect(reply.result?.finished == true)
      try await stop(server, at: url)
      #expect(!FileManager.default.fileExists(atPath: url.path))
    }
  }

  @Test func invalidWireRequestsNeverDispatch() async throws {
    let dir = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("ipc.sock")
    let server = LocalIPCServer(socketURL: url)
    try await server.start { _ in
      Issue.record("Invalid request reached handler")
      return .init()
    }
    do {
      try await blocking {
        let invalid = IPCRequest(op: .start, id: "bad/id", label: "Build")
        let badID = try Socket.frame(invalid)
        for bytes in [
          badID, Data("{bad json}\n".utf8),
          Data(repeating: 32, count: IPCProtocol.maxFrame) + Data([10]),
        ] {
          let fd = try Socket.create()
          defer { close(fd) }
          try #require(try Socket.address(url, { connect(fd, $0, $1) }) == 0)
          var capacity = Int32(IPCProtocol.maxFrame * 2)
          try #require(setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &capacity, 4) == 0)
          let written = bytes.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
          try #require(written == bytes.count)
          if bytes == badID {
            let reply = try Socket.receive(IPCResponse.self, from: fd)
            #expect(reply.requestID == invalid.requestID)
            #expect(reply.error?.code == "invalidRequest")
          } else {
            #expect(throws: KeepAwakeError.unavailable) {
              try Socket.receive(IPCResponse.self, from: fd)
            }
          }
        }
      }
    } catch {
      try await stop(server, at: url)
      throw error
    }
    try await stop(server, at: url)
  }
}
