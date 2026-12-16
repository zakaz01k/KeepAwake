import Foundation
import OSLog
import ServiceManagement

public enum KeepAwakePaths {
  public static let support = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/KeepAwake")
  public static let logs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Library/Logs/KeepAwake")
  public static let socket = support.appendingPathComponent("ipc.sock")
}
enum PrivateFile {
  static func directory(_ url: URL) throws {
    if mkdir(url.path, 0o700) != 0 && errno != EEXIST { throw KeepAwakeError.unavailable }
    guard try check(url, type: S_IFDIR),
      url.standardizedFileURL.path == url.resolvingSymlinksInPath().path
    else { throw KeepAwakeError.unsafe }
  }
  @discardableResult static func check(_ url: URL, type: mode_t = S_IFREG) throws -> Bool {
    var s = stat()
    guard lstat(url.path, &s) == 0 else {
      if errno == ENOENT { return false }
      throw KeepAwakeError.unavailable
    }
    guard s.st_uid == getuid(), s.st_mode & S_IFMT == type, s.st_mode & 0o077 == 0,
      type == S_IFDIR || s.st_nlink == 1
    else { throw KeepAwakeError.unsafe }
    return true
  }
  static func sync(_ dir: URL) throws {
    let fd = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard fd >= 0 else { throw KeepAwakeError.unavailable }
    defer { close(fd) }
    guard fsync(fd) == 0 else { throw KeepAwakeError.unavailable }
  }
  static func read<T: Decodable>(_ url: URL) throws -> T? {
    try directory(url.deletingLastPathComponent())
    guard try check(url) else { return nil }
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw KeepAwakeError.unavailable }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(T.self, from: file.read(upToCount: 4 * 1024 * 1024) ?? Data())
  }
  static func encode<T: Encodable>(_ item: T) throws -> Data {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .iso8601
    return try e.encode(item)
  }
  static func save<T: Encodable>(_ item: T, to url: URL) throws {
    let data = try encode(item)
    let dir = url.deletingLastPathComponent()
    try directory(dir)
    try check(url)
    let tmp = dir.appendingPathComponent(UUID().uuidString)
    let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw KeepAwakeError.unavailable }
    defer {
      close(fd)
      unlink(tmp.path)
    }
    try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data)
    guard fsync(fd) == 0, rename(tmp.path, url.path) == 0 else { throw KeepAwakeError.unavailable }
    try sync(dir)
  }
}
public actor FileRecoveryManager: RecoveryManaging {
  private let url: URL
  public init(directory: URL = KeepAwakePaths.support) {
    url = directory.appendingPathComponent("recovery-state.json")
  }
  private func withLock<T>(_ body: () throws -> T) throws -> T {
    let dir = url.deletingLastPathComponent()
    try PrivateFile.directory(dir)
    let fd = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw KeepAwakeError.unavailable }
    defer {
      _ = flock(fd, LOCK_UN)
      close(fd)
    }
    while flock(fd, LOCK_EX) != 0 {
      if errno == EINTR { continue }
      throw KeepAwakeError.unavailable
    }
    return try body()
  }
  public func inspect() throws -> RecoveryState? {
    let state: RecoveryState? = try PrivateFile.read(url)
    if let s = state {
      guard s.version == 1, !s.originalDisabled, s.owner.pid > 0, s.owner.startSeconds > 0,
        (0..<1_000_000).contains(s.owner.startMicroseconds), s.owner.executablePath.hasPrefix("/")
      else { throw KeepAwakeError.unsafe }
    }
    return state
  }
  public func write(_ state: RecoveryState) throws {
    try withLock {
      if let old = try inspect(), old.sessionID != state.sessionID { throw KeepAwakeError.busy }
      guard !state.originalDisabled, state.version == 1 else { throw KeepAwakeError.unsafe }
      try PrivateFile.save(state, to: url)
    }
  }
  public func clear(session: UUID) throws {
    try withLock {
      guard let old = try inspect() else { return }
      guard old.sessionID == session, unlink(url.path) == 0 else { throw KeepAwakeError.unsafe }
      try PrivateFile.sync(url.deletingLastPathComponent())
    }
  }
}
public actor SessionHistoryStore: SessionHistoryStoring {
  let url: URL
  public init(directory: URL = KeepAwakePaths.support) {
    url = directory.appendingPathComponent("history.json")
  }
  public func history() throws -> [SessionHistoryEntry] { try PrivateFile.read(url) ?? [] }
  public func append(_ entry: SessionHistoryEntry) throws {
    try PrivateFile.save(Array(([entry] + (try history())).prefix(100)), to: url)
  }
}
public struct SystemLoginItem: LoginItemManaging {
  public init() {}
  @MainActor public func set(enabled: Bool) async throws {
    let service = SMAppService.mainApp
    if enabled && service.status != .enabled { try service.register() }
    if !enabled && service.status != .notRegistered { try await service.unregister() }
    if service.status == .requiresApproval { throw KeepAwakeError.loginApprovalRequired }
    guard service.status == (enabled ? .enabled : .notRegistered) else {
      throw KeepAwakeError.unavailable
    }
  }
}
public actor UserDefaultsSettingsStore: SettingsStoring {
  let defaults: UserDefaults, login: any LoginItemManaging
  let key = "KeepAwake.settings"
  public init(suiteName: String? = nil, login: any LoginItemManaging = SystemLoginItem()) {
    defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    self.login = login
  }
  public func load() throws -> KeepAwakeSettings {
    guard let data = defaults.data(forKey: key) else { return .init() }
    var raw = data
    if var dict = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      dict["version"] as? Int == 0
    {
      dict["version"] = 1
      let base =
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(KeepAwakeSettings()))
        as? [String: Any] ?? [:]
      raw = try JSONSerialization.data(withJSONObject: base.merging(dict) { _, new in new })
    }
    let value = try JSONDecoder().decode(KeepAwakeSettings.self, from: raw)
    try value.validate()
    return value
  }
  public func save(_ value: KeepAwakeSettings) throws {
    try value.validate()
    defaults.set(try JSONEncoder().encode(value), forKey: key)
  }
  public func setLoginItem(enabled: Bool) async throws { try await login.set(enabled: enabled) }
}
public actor DiagnosticsLogStore: DiagnosticsLogging {
  private let logger = Logger(subsystem: "KeepAwake", category: "diagnostics")
  private let directory: URL
  private var ring: [DiagnosticLogEntry] = []
  private var listeners: [UUID: AsyncStream<[DiagnosticLogEntry]>.Continuation] = [:]
  public init(directory: URL = KeepAwakePaths.logs) { self.directory = directory }
  public func entries() -> AsyncStream<[DiagnosticLogEntry]> {
    let id = UUID()
    let (stream, c) = AsyncStream<[DiagnosticLogEntry]>.makeStream(
      bufferingPolicy: .bufferingNewest(1))
    listeners[id] = c
    c.yield(ring)
    c.onTermination = { [weak self] _ in Task { await self?.remove(id) } }
    return stream
  }
  private func remove(_ id: UUID) { listeners[id] = nil }
  public func record(_ entry: DiagnosticLogEntry) {
    let safe = [
      "idle", "preparing", "active", "limited", "grace", "stopping", "recoveryRequired", "failed",
      "restored", "restoreFailed", "safety", "settings", "recovery", "armed", "assertionOnly",
      "nativeClamshell", "privilegedOverride", "launch", "ipc", "smart",
    ]
    let event = safe.contains(entry.event) ? entry.event : "redacted"
    let allowedSubsystems = ["session", "power", "override", "recovery", "monitor", "ipc", "settings"]
    let subsystem = allowedSubsystems.contains(entry.subsystem) ? entry.subsystem : "session"
    let cleanMessage = Self.sanitize(entry.message)
    let item = DiagnosticLogEntry(
      timestamp: entry.timestamp, level: entry.level, subsystem: subsystem, event: event,
      sessionID: entry.sessionID, message: cleanMessage)
    logger.log("\(event,privacy:.public) \(entry.sessionID?.uuidString ?? "",privacy:.private)")
    ring.append(item)
    if ring.count > 500 { ring.removeFirst() }
    listeners.values.forEach { $0.yield(ring) }
    try? persist(item)
  }
  public func clear() {
    ring.removeAll()
    for i in 0...2 {
      let file = directory.appendingPathComponent("events-\(i).jsonl")
      if (try? PrivateFile.check(file)) == true {
        _ = unlink(file.path)
      }
    }
    listeners.values.forEach { $0.yield(ring) }
  }
  private static func sanitize(_ text: String) -> String {
    guard !text.isEmpty else { return "" }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.contains("/") || trimmed.count > 160 { return "[redacted]" }
    return trimmed
  }
  private func persist(_ item: DiagnosticLogEntry) throws {
    try PrivateFile.directory(directory)
    let files = (0...2).map { directory.appendingPathComponent("events-\($0).jsonl") }
    for file in files { try PrivateFile.check(file) }
    let data = try PrivateFile.encode(item) + Data([10])
    var s = stat()
    if lstat(files[0].path, &s) == 0 && s.st_size + Int64(data.count) > 1_048_576 {
      for i in [1, 0] where try PrivateFile.check(files[i]) {
        guard rename(files[i].path, files[i + 1].path) == 0 else {
          throw KeepAwakeError.unavailable
        }
      }
    }
    let fd = open(files[0].path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw KeepAwakeError.unavailable }
    defer { close(fd) }
    try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data)
  }
}
