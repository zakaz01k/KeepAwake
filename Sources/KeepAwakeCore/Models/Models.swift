import Foundation

public enum SessionDuration: Codable, Sendable, Equatable {
  case indefinite
  case timed(seconds: UInt64)
  public func validate() throws {
    if case .timed(let s) = self, s == 0 || s > UInt64.max / 1_000_000_000 {
      throw KeepAwakeError.invalidRequest
    }
  }
}
public enum SessionCommand: Codable, Sendable {
  case start(mode: AwakeMode, duration: SessionDuration)
  case stop, recover
  case agent(AgentRequest)
}
public enum AgentRequest: Codable, Sendable {
  case start(TrackedTask)
  case finish(id: String, result: Int32?)
  case list, status, recover
}
public enum KeepAwakeError: String, Error, Codable, Sendable, LocalizedError {
  case invalidRequest, conflict, busy, unsafe, unavailable, recoveryRequired, authorizationDenied,
    timeout, untrustedHelper, pathTooLong, loginApprovalRequired, indeterminate
  public var errorDescription: String? {
    switch self {
    case .untrustedHelper:
      "Elevation requires a trusted, signed KeepAwakeWatchdog in a protected app bundle."
    case .pathTooLong: "The socket path exceeds the macOS Unix socket limit."
    default: rawValue
    }
  }
}
public enum AwakeMode: String, Codable, Sendable, CaseIterable { case standard, closedLid, smart }
public enum KeepAwakeStatus: String, Codable, Sendable, CaseIterable {
  case idle, preparing, active, limited, grace, stopping, recoveryRequired, failed
}
public enum ClosedLidStrategy: String, Codable, Sendable, CaseIterable {
  case nativeClamshell, privilegedOverride, assertionOnly
}
public enum StopReason: String, Codable, Sendable, CaseIterable {
  case user, quit, deadline, drained, battery, charging, thermal, failure
}
public enum Architecture: String, Codable, Sendable, CaseIterable { case arm64, x86_64, unknown }
public enum ThermalLevel: String, Codable, Sendable, CaseIterable {
  case nominal, fair, serious, critical, unknown
}
public enum RecoveryPhase: String, Codable, Sendable, CaseIterable { case intent, armed, restoring }
public enum DiagnosticLevel: String, Codable, Sendable, CaseIterable {
  case debug, info, warning, error
}
public struct ClosedLidCapability: Codable, Sendable, Equatable {
  public internal(set) var model: String
  public internal(set) var architecture: Architecture
  public internal(set) var internalBattery: Bool?
  public internal(set) var lidClosed: Bool?
  public internal(set) var lidCausesSleep: Bool?
  public internal(set) var sleepDisabled: Bool?
  public internal(set) var externalDisplay: Bool?
  public internal(set) var onAC: Bool?
  public internal(set) var sampledAt: Date
  public init(
    model: String = "unknown", architecture: Architecture = .unknown, internalBattery: Bool? = nil,
    lidClosed: Bool? = nil, lidCausesSleep: Bool? = nil, sleepDisabled: Bool? = nil,
    externalDisplay: Bool? = nil, onAC: Bool? = nil, sampledAt: Date = Date()
  ) {
    self.model = model
    self.architecture = architecture
    self.internalBattery = internalBattery
    self.lidClosed = lidClosed
    self.lidCausesSleep = lidCausesSleep
    self.sleepDisabled = sleepDisabled
    self.externalDisplay = externalDisplay
    self.onAC = onAC
    self.sampledAt = sampledAt
  }
}
public struct ProcessIdentity: Codable, Sendable, Equatable {
  public internal(set) var pid: Int32
  public internal(set) var executablePath: String
  public internal(set) var startSeconds: Int64
  public internal(set) var startMicroseconds: Int32
  public internal(set) var parentPID: Int32
  public init(
    pid: Int32, executablePath: String, startSeconds: Int64, startMicroseconds: Int32,
    parentPID: Int32 = 0
  ) {
    self.pid = pid
    self.executablePath = executablePath
    self.startSeconds = startSeconds
    self.startMicroseconds = startMicroseconds
    self.parentPID = parentPID
  }
}
public struct TrackedTask: Codable, Sendable, Equatable {
  public internal(set) var id: String
  public internal(set) var label: String
  public internal(set) var root: ProcessIdentity?
  public internal(set) var descendants: [ProcessIdentity]
  public internal(set) var includeChildren: Bool
  public internal(set) var startedAt: Date
  public internal(set) var finishedAt: Date?
  public internal(set) var result: Int32?
  public init(
    id: String, label: String, root: ProcessIdentity? = nil, descendants: [ProcessIdentity] = [],
    includeChildren: Bool = true, startedAt: Date = Date(), finishedAt: Date? = nil,
    result: Int32? = nil
  ) {
    self.id = id
    self.label = label
    self.root = root
    self.descendants = descendants
    self.includeChildren = includeChildren
    self.startedAt = startedAt
    self.finishedAt = finishedAt
    self.result = result
  }
}
public struct SessionRecord: Codable, Sendable, Equatable {
  public internal(set) var id: UUID
  public internal(set) var mode: AwakeMode
  public internal(set) var duration: SessionDuration
  public internal(set) var startedAt: Date
  public internal(set) var deadline: Date?
  public internal(set) var strategy: ClosedLidStrategy?
  public internal(set) var networkActive: Bool
  public internal(set) var taskIDs: [String]
  public internal(set) var graceUntil: Date?
  public internal(set) var stopReason: String?
  public init(
    id: UUID = UUID(), mode: AwakeMode, duration: SessionDuration, startedAt: Date = Date(),
    deadline: Date? = nil, strategy: ClosedLidStrategy? = nil, networkActive: Bool = false,
    taskIDs: [String] = [], graceUntil: Date? = nil, stopReason: String? = nil
  ) {
    self.id = id
    self.mode = mode
    self.duration = duration
    self.startedAt = startedAt
    self.deadline = deadline
    self.strategy = strategy
    self.networkActive = networkActive
    self.taskIDs = taskIDs
    self.graceUntil = graceUntil
    self.stopReason = stopReason
  }
}
public struct BatterySnapshot: Codable, Sendable, Equatable {
  public internal(set) var internalBattery: Bool?
  public internal(set) var percent: Int?
  public internal(set) var onAC: Bool?
  public internal(set) var charging: Bool?
  public internal(set) var sampledAt: Date
  public init(
    internalBattery: Bool? = nil, percent: Int? = nil, onAC: Bool? = nil, charging: Bool? = nil,
    sampledAt: Date = Date()
  ) {
    self.internalBattery = internalBattery
    self.percent = percent
    self.onAC = onAC
    self.charging = charging
    self.sampledAt = sampledAt
  }
}
public struct ThermalSnapshot: Codable, Sendable, Equatable {
  public internal(set) var level: ThermalLevel
  public internal(set) var sampledAt: Date
  public init(level: ThermalLevel = .unknown, sampledAt: Date = Date()) {
    self.level = level
    self.sampledAt = sampledAt
  }
}
public struct RecoveryState: Codable, Sendable, Equatable {
  public internal(set) var version: Int
  public internal(set) var sessionID: UUID
  public internal(set) var owner: ProcessIdentity
  public internal(set) var originalDisabled: Bool
  public internal(set) var phase: RecoveryPhase
  public internal(set) var createdAt: Date
  public internal(set) var deadline: Date?
  public internal(set) var watchdogPID: Int32?
  public init(
    version: Int = 1, sessionID: UUID, owner: ProcessIdentity, originalDisabled: Bool = false,
    phase: RecoveryPhase = .intent, createdAt: Date = Date(), deadline: Date? = nil,
    watchdogPID: Int32? = nil
  ) {
    self.version = version
    self.sessionID = sessionID
    self.owner = owner
    self.originalDisabled = originalDisabled
    self.phase = phase
    self.createdAt = createdAt
    self.deadline = deadline
    self.watchdogPID = watchdogPID
  }
}
public struct KeepAwakeSettings: Codable, Sendable, Equatable {
  public var version: Int
  public var networkActive: Bool
  public var onlyWhileCharging: Bool
  public var warningPercent: Int
  public var releasePercent: Int
  public var releaseOnCritical: Bool
  public var graceSeconds: UInt64
  public var includeChildren: Bool
  public var launchAtLogin: Bool
  public var smartClosedLid: Bool
  public init(
    version: Int = 1, networkActive: Bool = false, onlyWhileCharging: Bool = false,
    warningPercent: Int = 25, releasePercent: Int = 20, releaseOnCritical: Bool = true,
    graceSeconds: UInt64 = 30, includeChildren: Bool = true, launchAtLogin: Bool = false,
    smartClosedLid: Bool = false
  ) {
    self.version = version
    self.networkActive = networkActive
    self.onlyWhileCharging = onlyWhileCharging
    self.warningPercent = warningPercent
    self.releasePercent = releasePercent
    self.releaseOnCritical = releaseOnCritical
    self.graceSeconds = graceSeconds
    self.includeChildren = includeChildren
    self.launchAtLogin = launchAtLogin
    self.smartClosedLid = smartClosedLid
  }
}
public struct DiagnosticLogEntry: Codable, Sendable, Equatable {
  public internal(set) var timestamp: Date
  public internal(set) var level: DiagnosticLevel
  public internal(set) var subsystem: String
  public internal(set) var event: String
  public internal(set) var sessionID: UUID?
  public internal(set) var message: String
  public internal(set) var fields: [String: String]
  public init(
    timestamp: Date = Date(), level: DiagnosticLevel = .info, subsystem: String = "session",
    event: String, sessionID: UUID? = nil, message: String = "", fields: [String: String] = [:]
  ) {
    self.timestamp = timestamp
    self.level = level
    self.subsystem = subsystem
    self.event = event
    self.sessionID = sessionID
    self.message = message
    self.fields = fields
  }
}
public struct SessionSnapshot: Codable, Sendable, Equatable {
  public internal(set) var status: KeepAwakeStatus
  public internal(set) var record: SessionRecord?
  public internal(set) var tasks: [TrackedTask]
  public internal(set) var battery: BatterySnapshot
  public internal(set) var thermal: ThermalSnapshot
  public internal(set) var capability: ClosedLidCapability
  public internal(set) var warning: String?
  public internal(set) var error: String?
  public init(
    status: KeepAwakeStatus = .idle, record: SessionRecord? = nil, tasks: [TrackedTask] = [],
    battery: BatterySnapshot = BatterySnapshot(), thermal: ThermalSnapshot = ThermalSnapshot(),
    capability: ClosedLidCapability = ClosedLidCapability(), warning: String? = nil,
    error: String? = nil
  ) {
    self.status = status
    self.record = record
    self.tasks = tasks
    self.battery = battery
    self.thermal = thermal
    self.capability = capability
    self.warning = warning
    self.error = error
  }
}
public struct SessionHistoryEntry: Codable, Sendable, Equatable {
  public internal(set) var record: SessionRecord
  public internal(set) var endedAt: Date
  public internal(set) var elapsedSeconds: Double
  public internal(set) var reason: StopReason
  public init(
    record: SessionRecord, endedAt: Date = Date(), elapsedSeconds: Double, reason: StopReason
  ) {
    self.record = record
    self.endedAt = endedAt
    self.elapsedSeconds = elapsedSeconds
    self.reason = reason
  }
}
public struct RunningProcessInfo: Codable, Sendable, Equatable {
  public internal(set) var identity: ProcessIdentity
  public internal(set) var name: String
  public internal(set) var isSuggested: Bool
  public init(identity: ProcessIdentity, name: String, isSuggested: Bool = false) {
    self.identity = identity
    self.name = name
    self.isSuggested = isSuggested
  }
}
public struct WatchdogReady: Codable, Sendable, Equatable {
  public internal(set) var sessionID: UUID
  public internal(set) var watchdogPID: Int32
  public internal(set) var sleepDisabled: Bool
  public init(sessionID: UUID, watchdogPID: Int32, sleepDisabled: Bool) {
    self.sessionID = sessionID
    self.watchdogPID = watchdogPID
    self.sleepDisabled = sleepDisabled
  }
}
public struct WatchdogStop: Codable, Sendable, Equatable {
  public internal(set) var sessionID: UUID
  public internal(set) var secret: String
  public init(sessionID: UUID, secret: String) {
    self.sessionID = sessionID
    self.secret = secret
  }
}
public struct IPCRequest: Codable, Sendable, Equatable {
  public internal(set) var version: Int
  public internal(set) var requestID: UUID
  public internal(set) var op: IPCOperation
  public internal(set) var id: String?
  public internal(set) var label: String?
  public internal(set) var pid: Int32?
  public internal(set) var result: Int32?
  public internal(set) var offset: Int?
  public init(
    version: Int = 1, requestID: UUID = UUID(), op: IPCOperation, id: String? = nil,
    label: String? = nil, pid: Int32? = nil, result: Int32? = nil, offset: Int? = nil
  ) {
    self.version = version
    self.requestID = requestID
    self.op = op
    self.id = id
    self.label = label
    self.pid = pid
    self.result = result
    self.offset = offset
  }
}
public struct IPCResponse: Codable, Sendable, Equatable {
  public internal(set) var version: Int
  public internal(set) var requestID: UUID
  public internal(set) var ok: Bool
  public internal(set) var result: IPCResult?
  public internal(set) var error: IPCFailure?
  public init(
    version: Int = 1, requestID: UUID, ok: Bool, result: IPCResult? = nil, error: IPCFailure? = nil
  ) {
    self.version = version
    self.requestID = requestID
    self.ok = ok
    self.result = result
    self.error = error
  }
}
public struct IPCFailure: Codable, Sendable, Equatable {
  public internal(set) var code: String
  public internal(set) var message: String
  public init(code: String, message: String) {
    self.code = code
    self.message = message
  }
}
public struct IPCResult: Codable, Sendable, Equatable {
  public internal(set) var id: String?
  public internal(set) var finished: Bool?
  public internal(set) var snapshot: SessionSnapshot?
  public internal(set) var tasks: [TrackedTask]?
  public internal(set) var nextOffset: Int?
  public internal(set) var durations: [String: Double]?
  public init(
    id: String? = nil, finished: Bool? = nil, snapshot: SessionSnapshot? = nil,
    tasks: [TrackedTask]? = nil, nextOffset: Int? = nil, durations: [String: Double]? = nil
  ) {
    self.id = id
    self.finished = finished
    self.snapshot = snapshot
    self.tasks = tasks
    self.nextOffset = nextOffset
    self.durations = durations
  }
}
extension ProcessIdentity: Hashable {
  public static func == (a: Self, b: Self) -> Bool {
    a.pid == b.pid && a.executablePath == b.executablePath && a.startSeconds == b.startSeconds
      && a.startMicroseconds == b.startMicroseconds
  }
  public func hash(into h: inout Hasher) {
    h.combine(pid)
    h.combine(executablePath)
    h.combine(startSeconds)
    h.combine(startMicroseconds)
  }
}
extension KeepAwakeSettings {
  public func validate() throws {
    guard version == 1, releasePercent >= 0, releasePercent < warningPercent, warningPercent <= 100,
      graceSeconds <= UInt64.max / 1_000_000_000
    else { throw KeepAwakeError.invalidRequest }
  }
}
public enum IPCOperation: String, Codable, Sendable { case start, finish, list, status, recover }
public enum IPCProtocol {
  public static let maxFrame = 65536
  public static func validate(id: String, label: String? = nil) throws {
    guard (1...128).contains(id.utf8.count),
      id.utf8.allSatisfy({
        (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
          || [45, 46, 95].contains($0)
      })
    else { throw KeepAwakeError.invalidRequest }
    if let label,
      label.isEmpty || label.utf8.count > 256
        || label.rangeOfCharacter(from: .controlCharacters) != nil
    {
      throw KeepAwakeError.invalidRequest
    }
  }
  public static func validate(_ r: IPCRequest) throws {
    guard r.version == 1, r.pid.map({ $0 > 0 }) ?? true, r.offset.map({ $0 >= 0 }) ?? true,
      r.op == .start || (r.pid == nil && r.label == nil), r.op == .finish || r.result == nil,
      r.op == .list || r.offset == nil
    else { throw KeepAwakeError.invalidRequest }
    if r.op == .start || r.op == .finish {
      guard let id = r.id, r.op != .start || r.label != nil else {
        throw KeepAwakeError.invalidRequest
      }
      try validate(id: id, label: r.label)
    } else if r.id != nil {
      throw KeepAwakeError.invalidRequest
    }
  }
}
public enum WatchdogProtocol {
  public static let arm = "arm", restore = "restore", secretBytes = 32
}
