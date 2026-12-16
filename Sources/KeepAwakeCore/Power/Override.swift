import Darwin
import Foundation
import Security

public struct SystemAuthorizationRunner: PrivilegedAuthorizationRunning {
  public init() {}
  public static func isTrustedHelperAvailable() -> Bool {
    (try? Self().helper()) != nil
  }
  private static let script = """
    on run argv
    set cmd to "/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin"
    repeat with arg in argv
    set cmd to cmd & " " & quoted form of (contents of arg)
    end repeat
    if item 2 of argv is "arm" then
    set cmd to cmd & " </dev/null >/dev/null 2>&1 &"
    end if
    do shell script cmd with administrator privileges
    end run
    """
  private static let installedHelperPath = "/Library/PrivilegedHelperTools/com.keepawake.watchdog"

  private func verifyRootProtectedChain(_ file: URL) -> Bool {
    guard file.resolvingSymlinksInPath().path == file.path, access(file.path, X_OK) == 0 else {
      return false
    }
    var current = file
    while current.path != "/" {
      var s = stat()
      guard lstat(current.path, &s) == 0, s.st_uid == 0, s.st_mode & 0o022 == 0,
        s.st_mode & S_IFMT == (current == file ? S_IFREG : S_IFDIR),
        access(current.path, W_OK) != 0
      else { return false }
      current.deleteLastPathComponent()
    }
    return true
  }

  private func signingInfo(for url: URL, checkAllArchitectures: Bool = false) -> (
    SecStaticCode, [String: Any]
  )? {
    let flags = SecCSFlags(rawValue: checkAllArchitectures ? kSecCSCheckAllArchitectures : 0)
    var code: SecStaticCode?
    var info: CFDictionary?
    guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(rawValue: 0), &code) == errSecSuccess,
      let code,
      SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess,
      SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        == errSecSuccess,
      let dict = info as? [String: Any]
    else { return nil }
    return (code, dict)
  }

  private func helper() throws -> URL {
    let app = Bundle.main.bundleURL
    guard app.pathExtension == "app", let (_, appInfo) = signingInfo(for: app) else {
      throw KeepAwakeError.untrustedHelper
    }
    let team = appInfo[kSecCodeInfoTeamIdentifier as String] as? String
    let hasTeamID = team?.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil

    // 1. Prefer the immutable root-owned system helper at /Library/PrivilegedHelperTools/.
    let installed = URL(fileURLWithPath: Self.installedHelperPath)
    if verifyRootProtectedChain(installed),
      let (helperCode, helperInfo) = signingInfo(for: installed, checkAllArchitectures: true),
      (helperInfo[kSecCodeInfoIdentifier as String] as? String) == "com.keepawake.watchdog"
    {
      if hasTeamID, let team {
        var req: SecRequirement?
        if SecRequirementCreateWithString(
          "anchor apple generic and identifier \"com.keepawake.watchdog\" and certificate leaf[subject.OU] = \"\(team)\""
            as CFString, SecCSFlags(rawValue: 0), &req) == errSecSuccess, let req,
          SecStaticCodeCheckValidity(
            helperCode, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), req) == errSecSuccess
        {
          return installed
        }
      } else {
        // Local root-installed build: require matching bundled watchdog CDHash and app identifier.
        let bundled = app.appendingPathComponent("Contents/Helpers/KeepAwakeWatchdog")
        if (appInfo[kSecCodeInfoIdentifier as String] as? String) == "com.keepawake.app",
          let (_, bundledInfo) = signingInfo(for: bundled, checkAllArchitectures: true),
          let installedHash = helperInfo[kSecCodeInfoUnique as String] as? Data,
          let bundledHash = bundledInfo[kSecCodeInfoUnique as String] as? Data,
          !installedHash.isEmpty, installedHash == bundledHash
        {
          return installed
        }
      }
    }

    // 2. Fallback: Developer ID signed helper inside a root-protected app bundle.
    let bundled = app.appendingPathComponent("Contents/Helpers/KeepAwakeWatchdog")
    guard hasTeamID, let team, verifyRootProtectedChain(bundled) else {
      throw KeepAwakeError.untrustedHelper
    }
    var helperCode: SecStaticCode?
    var req: SecRequirement?
    guard
      SecRequirementCreateWithString(
        "anchor apple generic and identifier \"com.keepawake.watchdog\" and certificate leaf[subject.OU] = \"\(team)\""
          as CFString, SecCSFlags(rawValue: 0), &req) == errSecSuccess, let req,
      SecStaticCodeCreateWithPath(bundled as CFURL, SecCSFlags(rawValue: 0), &helperCode)
        == errSecSuccess, let helperCode,
      SecStaticCodeCheckValidity(
        helperCode, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), req) == errSecSuccess
    else { throw KeepAwakeError.untrustedHelper }
    return bundled
  }
  public func run(arguments: [String]) async throws {
    guard
      arguments == ["restore"]
        || (arguments.count == 8 && arguments[0] == "arm" && UUID(uuidString: arguments[1]) != nil
          && arguments[2].range(
            of: "^/private/tmp/ka-[A-F0-9-]{36}/control$", options: .regularExpression) != nil
          && arguments.dropFirst(3).allSatisfy({ UInt64($0) != nil }))
    else { throw KeepAwakeError.invalidRequest }
    let url = try helper()
    try await blocking {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
      p.arguments = ["-e", Self.script, "--", url.path] + arguments
      p.standardOutput = FileHandle.nullDevice
      p.standardError = FileHandle.nullDevice
      let done = DispatchSemaphore(value: 0)
      p.terminationHandler = { _ in done.signal() }
      try p.run()
      if done.wait(timeout: .now() + 120) == .timedOut {
        p.terminate()
        throw KeepAwakeError.timeout
      }
      guard p.terminationStatus == 0 else { throw KeepAwakeError.authorizationDenied }
    }
  }
}
public actor PrivilegedSleepOverrideService: PrivilegedSleepOverriding {
  private let runner: any PrivilegedAuthorizationRunning, probe: any CapabilityProbing
  private var channel: (UUID, Int32, String)?
  private var pending = false
  public init(
    runner: any PrivilegedAuthorizationRunning = SystemAuthorizationRunner(),
    probe: any CapabilityProbing = SystemCapabilityProbe()
  ) {
    self.runner = runner
    self.probe = probe
  }
  public func arm(_ intent: RecoveryState) async throws -> Int32 {
    guard !pending, channel == nil, !intent.originalDisabled, intent.phase == .intent,
      probe.sample().sleepDisabled == false
    else { throw KeepAwakeError.unsafe }
    pending = true
    defer { pending = false }
    let dir = URL(fileURLWithPath: "/private/tmp/ka-" + UUID().uuidString)
    guard mkdir(dir.path, 0o700) == 0 else { throw KeepAwakeError.unavailable }
    let socket = dir.appendingPathComponent("control")
    defer {
      unlink(socket.path)
      rmdir(dir.path)
    }
    let listener = try Socket.listenAt(socket)
    defer { close(listener) }
    var bytes = [UInt8](repeating: 0, count: WatchdogProtocol.secretBytes)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      throw KeepAwakeError.unavailable
    }
    let secret = bytes.map { String(format: "%02x", $0) }.joined()
    let owner = intent.owner
    let id = intent.sessionID
    guard owner.pid == getpid(), owner.startSeconds > 0,
      (0..<1_000_000).contains(owner.startMicroseconds)
    else { throw KeepAwakeError.unsafe }
    let deadline = intent.deadline.map { Int64($0.timeIntervalSince1970.rounded(.up)) } ?? 0
    try Task.checkCancellation()
    try await runner.run(arguments: [
      "arm", id.uuidString, socket.path, String(getuid()), String(owner.pid),
      String(owner.startSeconds), String(owner.startMicroseconds), String(deadline),
    ])
    try Task.checkCancellation()
    let (peer, pid) = try await blocking {
      try Socket.wait(listener, POLLIN, until: .now.advanced(by: .seconds(5)))
      let fd = accept(listener, nil, nil)
      guard fd >= 0 else { throw KeepAwakeError.unavailable }
      do {
        try Socket.configure(fd)
        try Socket.verify(fd, uid: 0)
        try Socket.sendFrame(WatchdogStop(sessionID: id, secret: secret), to: fd)
        let ready = try Socket.receive(WatchdogReady.self, from: fd, seconds: 10)
        var pid: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &len) == 0, pid > 0,
          ready.watchdogPID == pid, ready.sessionID == id, ready.sleepDisabled
        else { throw KeepAwakeError.unsafe }
        return (fd, pid)
      } catch {
        close(fd)
        throw error
      }
    }
    channel = (id, peer, secret)
    guard !Task.isCancelled, probe.sample().sleepDisabled == true else {
      channel = nil
      close(peer)
      throw KeepAwakeError.recoveryRequired
    }
    return pid
  }
  public func restore(session: UUID) async throws {
    guard !pending else { throw KeepAwakeError.busy }
    pending = true
    defer { pending = false }
    if let (id, peer, secret) = channel {
      guard id == session else { throw KeepAwakeError.unsafe }
      channel = nil
      defer { close(peer) }
      try await blocking {
        try Socket.sendFrame(WatchdogStop(sessionID: id, secret: secret), to: peer)
        let ack = try Socket.receive(WatchdogReady.self, from: peer, seconds: 15)
        guard ack.sessionID == id, !ack.sleepDisabled else { throw KeepAwakeError.recoveryRequired }
      }
    } else if probe.sample().sleepDisabled == true {
      try await runner.run(arguments: ["restore"])
    }
    guard probe.sample().sleepDisabled == false else { throw KeepAwakeError.recoveryRequired }
  }
}
