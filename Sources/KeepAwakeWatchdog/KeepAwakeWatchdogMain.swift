import Darwin
import Foundation
import IOKit

private struct Arm {
  let id: UUID, path: String, uid: uid_t, pid: pid_t
  let seconds: UInt64, micros: UInt64, deadline: ContinuousClock.Instant?

  init?(_ args: [String], now: Date = Date(), instant: ContinuousClock.Instant = .now) {
    guard args.count == 8, args[0] == "arm", args[1].utf8.count == 36,
      let id = UUID(uuidString: args[1]), args[2].utf8.count == 60,
      args[2].range(of: "^/private/tmp/ka-[A-F0-9-]{36}/control$", options: .regularExpression)
        != nil,
      args.dropFirst(3).allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
      let uid = uid_t(args[3]), uid > 0, let pid = pid_t(args[4]), pid > 0,
      let seconds = UInt64(args[5]), seconds > 0, let micros = UInt64(args[6]), micros < 1_000_000,
      let epoch = Int64(args[7])
    else { return nil }
    self.id = id
    path = args[2]
    self.uid = uid
    self.pid = pid
    self.seconds = seconds
    self.micros = micros
    deadline =
      epoch == 0
      ? nil : instant.advanced(by: .seconds(max(0, Double(epoch) - now.timeIntervalSince1970)))
  }

  func ownerAlive() -> Bool {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout.size(ofValue: info))
    return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size && info.pbi_uid == uid
      && info.pbi_status != SZOMB && info.pbi_start_tvsec == seconds
      && info.pbi_start_tvusec == micros
  }
}

private struct WatchdogStop: Codable {
  let sessionID: UUID, secret: String
  func valid(for id: UUID) -> Bool {
    sessionID == id && secret.utf8.count == 64
      && secret.utf8.allSatisfy {
        (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
      }
  }
  func matches(_ other: Self) -> Bool {
    guard sessionID == other.sessionID, secret.utf8.count == 64, other.secret.utf8.count == 64
    else { return false }
    return secret.withCString { a in
      other.secret.withCString { b in timingsafe_bcmp(a, b, 64) == 0 }
    }
  }
}
private struct WatchdogReady: Encodable {
  let sessionID: UUID, watchdogPID: pid_t, sleepDisabled: Bool
}

private protocol WatchdogPowerRunner {
  func readSleepDisabled() -> Bool?
  func setSleepDisabled(_ enabled: Bool) -> Bool
}
private struct SystemPower: WatchdogPowerRunner {
  func readSleepDisabled() -> Bool? {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    guard root != 0 else { return nil }
    defer { IOObjectRelease(root) }
    return
      (IORegistryEntryCreateCFProperty(root, "SleepDisabled" as CFString, kCFAllocatorDefault, 0)?
      .takeRetainedValue() as? NSNumber)?.boolValue
  }
  func setSleepDisabled(_ enabled: Bool) -> Bool {
    let command = Process()
    command.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    command.arguments = ["-a", "disablesleep", enabled ? "1" : "0"]
    command.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    let done = DispatchSemaphore(value: 0)
    command.terminationHandler = { _ in done.signal() }
    do { try command.run() } catch { return false }
    if done.wait(timeout: .now() + 2) == .timedOut {
      if command.isRunning { kill(command.processIdentifier, SIGKILL) }
      command.waitUntilExit()
      return false
    }
    return command.terminationReason == .exit && command.terminationStatus == 0
  }
}

private enum Event {
  case stop(WatchdogStop)
  case lost, expired
}
private struct Watchdog {
  let power: any WatchdogPowerRunner
  var pause: (UInt32) -> Void = { usleep($0) }
  func restore() -> Bool {
    for attempt in 1...5 {
      _ = power.setSleepDisabled(false)
      if power.readSleepDisabled() == false { return true }
      if attempt < 5 { pause(UInt32(attempt) * 250_000) }
    }
    return false
  }

  func run(registration: WatchdogStop, live: () -> Bool, notify: (Bool) -> Bool, wait: () -> Event)
    -> Bool
  {
    guard power.readSleepDisabled() == false, live() else { return false }
    // Even a failed command may have already changed the global setting.
    let ready =
      power.setSleepDisabled(true) && power.readSleepDisabled() == true && live() && notify(true)
    var clean = false
    if ready, case .stop(let request) = wait() { clean = registration.matches(request) }
    guard restore() else { return false }
    return ready && (!clean || notify(false))
  }
}

private struct Channel {
  let arm: Arm, fd: Int32, queue: Int32

  func observe(_ identifier: Int32, _ filter: Int32, flags: UInt32 = 0) -> Bool {
    var change = kevent(
      ident: UInt(identifier), filter: Int16(filter), flags: UInt16(EV_ADD), fflags: flags, data: 0,
      udata: nil)
    return kevent(queue, &change, 1, nil, 0, nil) == 0
  }

  func connectOwner() -> Bool {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &addr.sun_path) {
      $0.copyBytes(from: arm.path.utf8CString.map { UInt8(bitPattern: $0) })
    }
    var yes: Int32 = 1
    guard arm.ownerAlive(), observe(arm.pid, EVFILT_PROC, flags: UInt32(NOTE_EXIT)),
      fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
      setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4) == 0
    else { return false }
    let result = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    var uid: uid_t = 0
    var gid: gid_t = 0
    return result == 0 && getpeereid(fd, &uid, &gid) == 0 && uid == arm.uid
      && observe(fd, EVFILT_READ)
  }

  func live() -> Bool {
    var event = kevent()
    var timeout = timespec()
    return arm.ownerAlive() && (arm.deadline.map { .now < $0 } ?? true)
      && kevent(queue, nil, 0, &event, 1, &timeout) == 0
  }

  func receive(registering: Bool) -> Event {
    var data = Data()
    var frameEnd: ContinuousClock.Instant? = registering ? .now.advanced(by: .seconds(5)) : nil
    while arm.ownerAlive() {
      let now = ContinuousClock.now
      var end = now.advanced(by: .seconds(1))
      if let deadline = arm.deadline { end = min(end, deadline) }
      if let frameEnd { end = min(end, frameEnd) }
      guard end > now else { return .expired }
      let delta = now.duration(to: end).components
      var timeout = timespec(
        tv_sec: Int(delta.seconds), tv_nsec: Int(delta.attoseconds / 1_000_000_000))
      var event = kevent()
      let count = kevent(queue, nil, 0, &event, 1, &timeout)
      if count == 0 || (count < 0 && errno == EINTR) { continue }
      guard count == 1, event.filter == EVFILT_READ, event.flags & UInt16(EV_ERROR) == 0 else {
        return .lost
      }
      var bytes = [UInt8](repeating: 0, count: 1024)
      let n = recv(fd, &bytes, bytes.count, 0)
      guard n > 0, data.count + n <= 65536 else { return .lost }
      if frameEnd == nil { frameEnd = .now.advanced(by: .seconds(5)) }
      data.append(contentsOf: bytes.prefix(n))
      if let lf = data.firstIndex(of: 10) {
        guard lf == data.count - 1,
          let message = try? JSONDecoder().decode(WatchdogStop.self, from: data),
          message.valid(for: arm.id)
        else { return .lost }
        return .stop(message)
      }
    }
    return .lost
  }

  func notify(_ disabled: Bool) -> Bool {
    let value = WatchdogReady(sessionID: arm.id, watchdogPID: getpid(), sleepDisabled: disabled)
    guard var data = try? JSONEncoder().encode(value) else { return false }
    data.append(10)
    return data.withUnsafeBytes { send(fd, $0.baseAddress, data.count, 0) == data.count }
  }
}

@main struct KeepAwakeWatchdogMain {
  static func main() {
    let args = Array(CommandLine.arguments.dropFirst())
    if args == ["--self-test"] {
      guard selfTest() else { exit(1) }
      print("KeepAwakeWatchdog self-test passed")
      return
    }
    guard execute(args) else {
      NSLog("Watchdog operation failed. Check SleepDisabled before retrying.")
      exit(1)
    }
  }

  private static func execute(_ args: [String]) -> Bool {
    let arm = Arm(args)
    guard geteuid() == 0, arm != nil || args == ["restore"] else { return false }
    let queue = kqueue()
    guard queue >= 0 else { return false }
    defer { close(queue) }
    for sig in [SIGTERM, SIGINT] {
      signal(sig, SIG_IGN)
      var change = kevent(
        ident: UInt(sig), filter: Int16(EVFILT_SIGNAL), flags: UInt16(EV_ADD), fflags: 0, data: 0,
        udata: nil)
      guard kevent(queue, &change, 1, nil, 0, nil) == 0 else { return false }
    }
    let lock = open(
      "/var/run/keepawake-watchdog.lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard lock >= 0 else { return false }
    defer { close(lock) }
    var s = stat()
    guard fstat(lock, &s) == 0, s.st_uid == 0, s.st_nlink == 1, s.st_mode & S_IFMT == S_IFREG,
      s.st_mode & 0o7777 == 0o600, flock(lock, LOCK_EX | LOCK_NB) == 0
    else { return false }
    let watchdog = Watchdog(power: SystemPower())
    guard let arm else { return watchdog.restore() }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    let channel = Channel(arm: arm, fd: fd, queue: queue)
    guard channel.connectOwner(), case .stop(let registration) = channel.receive(registering: true)
    else { return false }
    return watchdog.run(registration: registration, live: channel.live, notify: channel.notify) {
      channel.receive(registering: false)
    }
  }

  private static func selfTest() -> Bool {
    final class Fake: WatchdogPowerRunner {
      var state: Bool? = false
      var failures = 0
      var calls = [Bool]()
      func readSleepDisabled() -> Bool? { state }
      func setSleepDisabled(_ enabled: Bool) -> Bool {
        calls.append(enabled)
        if !enabled && failures > 0 {
          failures -= 1
          return false
        }
        state = enabled
        return true
      }
    }
    let id = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    let args = [
      "arm", id.uuidString, "/private/tmp/ka-" + id.uuidString + "/control", "501", "10", "1", "0",
      "101",
    ]
    let instant = ContinuousClock.now
    guard
      Arm(args, now: Date(timeIntervalSince1970: 100), instant: instant)?.deadline
        == instant.advanced(by: .seconds(1))
    else { return false }
    for (i, bad) in ["bad", "bad", "/tmp/control", "0", "-1", "0", "1000000", "-2"].enumerated() {
      var invalid = args
      invalid[i] = bad
      guard Arm(invalid) == nil else { return false }
    }
    let stop = WatchdogStop(sessionID: id, secret: String(repeating: "a", count: 64))
    let wrong = WatchdogStop(sessionID: id, secret: String(repeating: "a", count: 63) + "b")
    guard stop.valid(for: id), stop.matches(stop), !stop.matches(wrong) else { return false }
    for event in [Event.stop(stop), .lost, .expired, .stop(wrong)] {
      let fake = Fake()
      fake.failures = 2
      var replies = [Bool]()
      let result = Watchdog(power: fake, pause: { _ in }).run(
        registration: stop, live: { true },
        notify: {
          replies.append($0)
          return true
        }, wait: { event })
      let expected: [Bool]
      if case .stop(let request) = event, stop.matches(request) {
        expected = [true, false]
      } else {
        expected = [true]
      }
      guard result, fake.state == false, fake.calls == [true, false, false, false],
        replies == expected
      else { return false }
    }
    let fake = Fake()
    let machine = Watchdog(power: fake, pause: { _ in })
    for baseline: Bool? in [true, nil] {
      fake.state = baseline
      guard
        !machine.run(registration: stop, live: { true }, notify: { _ in true }, wait: { .lost }),
        fake.calls.isEmpty
      else { return false }
    }
    fake.state = false
    guard !machine.run(registration: stop, live: { true }, notify: { _ in false }, wait: { .lost }),
      fake.calls == [true, false], fake.state == false
    else { return false }
    fake.calls.removeAll()
    fake.state = true
    fake.failures = 5
    return !machine.restore() && fake.calls.count == 5
  }
}
