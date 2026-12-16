import Darwin
import Foundation
import KeepAwakeCore

private let usage = """
  Usage: keepawake-cli <command> [options]
    run --name <label> [--socket <path>] -- <command> [args...]
    start --id <id> --label <label> [--pid <pid>] [--socket <path>]
    finish --id <id> [--result <code>] [--socket <path>]
    status [--json] [--socket <path>]
    list [--json] [--socket <path>]
    recover [--socket <path>]
    --help, -h, help
    --version, -v
  """

private func report(_ message: String) {
  FileHandle.standardError.write(Data(("keepawake-cli: " + message + "\n").utf8))
}

private func failure(_ error: Error) -> (Int32, String) {
  guard let e = error as? KeepAwakeError else { return (1, "Unexpected IPC or encoding failure.") }
  switch e {
  case .invalidRequest: return (2, "Invalid arguments or protocol message. See --help.")
  case .conflict: return (3, "Task ID already in use.")
  case .busy: return (4, "KeepAwake is busy.")
  case .unsafe: return (5, "Unsafe session, process or socket.")
  case .unavailable: return (6, "KeepAwake is unavailable. Check the app and socket path.")
  case .recoveryRequired: return (7, "Safe Restore required. Run keepawake-cli recover.")
  case .authorizationDenied: return (8, "Authorization denied.")
  case .timeout: return (9, "Request timed out.")
  case .untrustedHelper: return (10, e.localizedDescription)
  case .pathTooLong: return (11, e.localizedDescription)
  case .loginApprovalRequired: return (12, "Login item approval required.")
  case .indeterminate: return (13, "Could not verify process identity.")
  }
}

private struct Options {
  let command: String, arguments: [String], values: [String: String]
  let json: Bool, client: LocalIPCClient

  init(_ args: [String]) throws {
    let allowed: [String: Set<String>] = [
      "run": ["--name"], "start": ["--id", "--label", "--pid"], "finish": ["--id", "--result"],
      "status": ["--json"], "list": ["--json"], "recover": [],
    ]
    guard let command = args.first, let keys = allowed[command] else {
      throw KeepAwakeError.invalidRequest
    }
    self.command = command
    var rest = args.dropFirst()
    var values = [String: String]()
    var json = false
    while let key = rest.popFirst() {
      if command == "run", key == "--" { break }
      guard keys.contains(key) || key == "--socket", values[key] == nil else {
        throw KeepAwakeError.invalidRequest
      }
      if key == "--json" {
        guard !json else { throw KeepAwakeError.invalidRequest }
        json = true
      } else {
        guard let value = rest.popFirst(), !value.isEmpty, !value.hasPrefix("--") else {
          throw KeepAwakeError.invalidRequest
        }
        values[key] = value
      }
    }
    if command == "run", rest.first?.isEmpty != false { throw KeepAwakeError.invalidRequest }
    arguments = Array(rest)
    self.values = values
    self.json = json
    client = LocalIPCClient(
      socketURL: values["--socket"].map { URL(fileURLWithPath: $0) } ?? KeepAwakePaths.socket)
  }

  func number(_ key: String) throws -> Int32? {
    guard let raw = values[key] else { return nil }
    guard let value = Int32(raw) else { throw KeepAwakeError.invalidRequest }
    return value
  }

  func send(_ request: IPCRequest) async throws -> IPCResult {
    let response = try await client.send(request)
    if let error = response.error { throw KeepAwakeError(rawValue: error.code) ?? .unavailable }
    guard let result = response.result else { throw KeepAwakeError.invalidRequest }
    return result
  }

  func recover() async throws -> IPCResult {
    do { return try await send(.init(op: .recover)) } catch KeepAwakeError.unavailable
      where values["--socket"] == nil
    {
      let folder = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
      let bundle = folder?.deletingLastPathComponent().deletingLastPathComponent()
      let choices = [
        URL(fileURLWithPath: "/Applications/KeepAwake.app"),
        folder?.appendingPathComponent("KeepAwake.app"), bundle,
      ].compactMap { $0 }
      guard
        let app = choices.first(where: {
          $0.lastPathComponent == "KeepAwake.app" && FileManager.default.fileExists(atPath: $0.path)
        })
      else { throw KeepAwakeError.unavailable }
      let launcher = Process()
      launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
      launcher.arguments = ["-a", app.path]
      launcher.standardError = FileHandle.nullDevice
      do { try launcher.run() } catch { throw KeepAwakeError.unavailable }
      let end = ContinuousClock.now.advanced(by: .seconds(5))
      while ContinuousClock.now < end {
        try await Task.sleep(for: .milliseconds(100))
        do { return try await send(.init(op: .recover)) } catch KeepAwakeError.unavailable {
          continue
        }
      }
      throw KeepAwakeError.unavailable
    }
  }

  func output(_ value: some Encodable) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
  }

  func list() async throws {
    var tasks = [TrackedTask]()
    var durations = [String: Double]()
    while true {
      let page = try await send(.init(op: .list, offset: tasks.count))
      guard let items = page.tasks else { throw KeepAwakeError.invalidRequest }
      tasks += items
      durations.merge(page.durations ?? [:]) { _, new in new }
      guard let next = page.nextOffset else { break }
      guard !items.isEmpty, next == tasks.count else { throw KeepAwakeError.invalidRequest }
    }
    if json {
      try output(IPCResult(tasks: tasks, durations: durations))
      return
    }
    if tasks.isEmpty { print("No active tasks.") }
    for task in tasks {
      let duration = durations[task.id].map { String(format: "%.1fs", $0) } ?? "unknown"
      print("\(task.id)\t\(duration)\t\(task.label)")
    }
  }

  func execute() async throws -> Int32 {
    let id = values["--id"]
    switch command {
    case "run":
      let task = "cli-" + UUID().uuidString.prefix(12)
      let child = Child()
      defer { child.cancelSources() }
      _ = try await send(.init(op: .start, id: task, label: values["--name"], pid: getpid()))
      let code = await child.run(arguments)
      do { _ = try await send(.init(op: .finish, id: task, result: code)) } catch {
        report("Could not finish task. " + failure(error).1)
      }
      return code
    case "start":
      _ = try await send(
        .init(op: .start, id: id, label: values["--label"], pid: try number("--pid")))
      print("Started " + (id ?? ""))
    case "finish":
      _ = try await send(.init(op: .finish, id: id, result: try number("--result")))
      print("Finished " + (id ?? ""))
    case "list": try await list()
    default:
      let response = try await command == "recover" ? recover() : send(.init(op: .status))
      guard let state = response.snapshot else { throw KeepAwakeError.invalidRequest }
      if json {
        try output(state)
        return 0
      }
      print("Status: " + state.status.rawValue)
      if let record = state.record {
        print("Mode: " + record.mode.rawValue)
        print("Strategy: " + (record.strategy?.rawValue ?? "none"))
        print("Deadline: " + (record.deadline?.ISO8601Format() ?? "none"))
      }
      if let warning = state.warning { print("Warning: " + warning) }
      if let error = state.error { print("Error: " + error) }
    }
    return 0
  }
}

// Signal callbacks and launch are serialized. Keep handlers installed through the finish request.
private final class Child: @unchecked Sendable {
  private let queue = DispatchQueue(label: "KeepAwake.cli.child")
  private let process = Process()
  private var pending: Int32?
  private var sources = [DispatchSourceSignal]()
  init() {
    for sig in [SIGINT, SIGTERM] {
      signal(sig, { _ in })
      let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
      source.setEventHandler { [weak self] in
        guard let self else { return }
        if process.isRunning { kill(process.processIdentifier, sig) } else { pending = sig }
      }
      sources.append(source)
      source.resume()
    }
  }
  func cancelSources() { sources.forEach { $0.cancel() } }

  func run(_ argv: [String]) async -> Int32 {
    await withCheckedContinuation { continuation in
      queue.async { [self] in
        if let pending {
          continuation.resume(returning: 128 + pending)
          return
        }
        let name = argv[0]
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let candidates =
          name.contains("/")
          ? [name]
          : path.split(separator: ":", omittingEmptySubsequences: false).map {
            ($0.isEmpty ? "." : String($0)) + "/" + name
          }
        var denied = false
        let executable = candidates.first { file in
          var s = stat()
          guard stat(file, &s) == 0 else {
            if errno == EACCES { denied = true }
            return false
          }
          guard s.st_mode & S_IFMT == S_IFREG, access(file, X_OK) == 0 else {
            denied = true
            return false
          }
          return true
        }
        guard let executable else {
          report(denied ? "Command is not executable." : "Command not found.")
          continuation.resume(returning: denied ? 126 : 127)
          return
        }
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Array(argv.dropFirst())
        process.terminationHandler = { child in
          continuation.resume(
            returning: child.terminationStatus + (child.terminationReason == .exit ? 0 : 128))
        }
        do { try process.run() } catch {
          report("Could not launch command.")
          continuation.resume(returning: 126)
        }
      }
    }
  }
}

@main struct KeepAwakeCLIMain {
  static func main() async {
    let args = Array(CommandLine.arguments.dropFirst())
    if args.count == 1, ["--help", "-h", "help"].contains(args[0]) {
      print(usage)
      return
    }
    if args.count == 1, ["--version", "-v"].contains(args[0]) {
      print("keepawake-cli 1.0.0")
      return
    }
    do { exit(try await Options(args).execute()) } catch {
      let (code, message) = failure(error)
      report(message)
      exit(code)
    }
  }
}
