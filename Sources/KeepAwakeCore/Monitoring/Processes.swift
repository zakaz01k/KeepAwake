import Darwin
import Foundation

public struct DarwinProcessSampler: ProcessSampling {
  public init() {}
  public func identify(pid: Int32) throws -> ProcessIdentity {
    guard pid > 0 else { throw KeepAwakeError.invalidRequest }
    func info() throws -> proc_bsdinfo {
      var b = proc_bsdinfo()
      let size = Int32(MemoryLayout<proc_bsdinfo>.size)
      guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &b, size) == size else {
        if kill(pid, 0) == -1 && errno == ESRCH { throw KeepAwakeError.unavailable }
        throw KeepAwakeError.indeterminate
      }
      guard b.pbi_uid == getuid() else { throw KeepAwakeError.unsafe }
      if b.pbi_status == SZOMB { throw KeepAwakeError.unavailable }
      return b
    }
    let b = try info()
    var bytes = [UInt8](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0,
      let path = String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8)
    else { throw KeepAwakeError.indeterminate }
    let check = try info()
    guard check.pbi_start_tvsec == b.pbi_start_tvsec, check.pbi_start_tvusec == b.pbi_start_tvusec
    else { throw KeepAwakeError.unavailable }
    return .init(
      pid: pid, executablePath: path, startSeconds: Int64(b.pbi_start_tvsec),
      startMicroseconds: Int32(b.pbi_start_tvusec), parentPID: Int32(b.pbi_ppid))
  }
  public func all() throws -> [ProcessIdentity] {
    let n = proc_listallpids(nil, 0)
    guard n > 0 else { throw KeepAwakeError.indeterminate }
    var ids = [Int32](repeating: 0, count: Int(n) + 256)
    let count = proc_listallpids(&ids, Int32(ids.count * 4))
    guard count > 0, count < ids.count else { throw KeepAwakeError.indeterminate }
    return ids.prefix(Int(count)).compactMap { try? identify(pid: $0) }
  }
}
public struct DarwinProcessMonitor: ProcessMonitoring, ProcessListing {
  private let sampler: any ProcessSampling
  private let clock: any ClockControlling
  public init(
    sampler: any ProcessSampling = DarwinProcessSampler(),
    clock: any ClockControlling = SystemClock()
  ) {
    self.sampler = sampler
    self.clock = clock
  }
  public func identify(pid: Int32) async throws -> ProcessIdentity {
    try sampler.identify(pid: pid)
  }
  public func processes() async -> [RunningProcessInfo] {
    let tools = ["t3 code", "codex", "claude", "swift", "xcodebuild", "cargo", "node", "python"]
    return ((try? sampler.all()) ?? []).map { p in
      let name = (p.executablePath as NSString).lastPathComponent
      return RunningProcessInfo(
        identity: p, name: name, isSuggested: tools.contains { name.lowercased().hasPrefix($0) })
    }.sorted {
      $0.isSuggested == $1.isSuggested
        ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.isSuggested
    }
  }
  public func reconcile(_ task: TrackedTask) throws -> TrackedTask {
    guard let root = task.root else { return task }
    var current = task
    var live = Set<ProcessIdentity>()
    for p in [root] + task.descendants {
      do { if try sampler.identify(pid: p.pid) == p { live.insert(p) } } catch KeepAwakeError
        .unavailable
      { continue }
    }
    if !live.isEmpty && task.includeChildren {
      let children = Dictionary(grouping: try sampler.all(), by: \.parentPID)
      var queue = Array(live)
      while let parent = queue.popLast() {
        guard let group = children[parent.pid], try sampler.identify(pid: parent.pid) == parent
        else { continue }
        for child in group
        where (child.startSeconds, child.startMicroseconds) >= (
          parent.startSeconds, parent.startMicroseconds
        ) {
          if live.insert(child).inserted { queue.append(child) }
        }
      }
    }
    current.descendants = live.filter { $0 != root }.sorted { $0.pid < $1.pid }
    if live.isEmpty { current.finishedAt = clock.now() }
    return current
  }
  public func observe(_ task: TrackedTask) async -> AsyncStream<TrackedTask> {
    AsyncStream(bufferingPolicy: .bufferingNewest(1)) { c in
      let worker = Task {
        defer { c.finish() }
        var current = task
        var failures = 0
        while !Task.isCancelled {
          do {
            current = try reconcile(current)
            failures = 0
            c.yield(current)
            if current.finishedAt != nil || current.root == nil { return }
          } catch {
            failures += 1
            if failures >= 3 { return }
          }
          do { try await clock.sleep(seconds: 1) } catch { return }
        }
      }
      c.onTermination = { _ in worker.cancel() }
    }
  }
}
