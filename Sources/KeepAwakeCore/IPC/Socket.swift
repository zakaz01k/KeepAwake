import Darwin
import Foundation

func blocking<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
  try await withCheckedThrowingContinuation { c in
    DispatchQueue.global(qos: .utility).async { c.resume(with: Result { try operation() }) }
  }
}
enum Socket {
  static func create() throws -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw KeepAwakeError.unavailable }
    do {
      try configure(fd)
      return fd
    } catch {
      close(fd)
      throw error
    }
  }
  static func configure(_ fd: Int32) throws {
    var yes: Int32 = 1
    guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0,
      fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0
    else { throw KeepAwakeError.unavailable }
  }
  static func address(_ url: URL, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) throws
    -> Int32
  {
    var addr = sockaddr_un()
    let bytes = url.path.utf8CString
    guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path), !bytes.dropLast().contains(0)
    else { throw KeepAwakeError.pathTooLong }
    addr.sun_family = sa_family_t(AF_UNIX)
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &addr.sun_path) {
      $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) })
    }
    let len = socklen_t(addr.sun_len)
    return withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, len) }
    }
  }
  static func listenAt(_ url: URL) throws -> Int32 {
    let fd = try create()
    do {
      guard try address(url, { bind(fd, $0, $1) }) == 0 else { throw KeepAwakeError.busy }
      guard chmod(url.path, 0o600) == 0, listen(fd, 16) == 0 else {
        unlink(url.path)
        throw KeepAwakeError.unavailable
      }
      return fd
    } catch {
      close(fd)
      throw error
    }
  }
  static func verify(_ fd: Int32, uid: uid_t = getuid()) throws {
    var user: uid_t = 0
    var group: gid_t = 0
    guard getpeereid(fd, &user, &group) == 0, user == uid else { throw KeepAwakeError.unsafe }
  }
  static func wait(_ fd: Int32, _ events: Int32, until end: ContinuousClock.Instant) throws {
    while true {
      let duration = ContinuousClock.now.duration(to: end).components
      let ms = duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000
      guard ms > 0 else { throw KeepAwakeError.timeout }
      var p = pollfd(fd: fd, events: Int16(events), revents: 0)
      let n = poll(&p, 1, Int32(clamping: ms))
      if n > 0 { return }
      if n < 0 && errno != EINTR { throw KeepAwakeError.unavailable }
    }
  }
  static func frame<T: Encodable>(_ value: T) throws -> Data {
    let data = try PrivateFile.encode(value) + Data([10])
    guard data.count <= IPCProtocol.maxFrame else { throw KeepAwakeError.invalidRequest }
    return data
  }
  static func sendFrame<T: Encodable>(_ value: T, to fd: Int32) throws {
    let data = try frame(value)
    let end = ContinuousClock.now.advanced(by: .seconds(5))
    try data.withUnsafeBytes { buf in
      var sent = 0
      while sent < data.count {
        try wait(fd, POLLOUT, until: end)
        let n = send(fd, buf.baseAddress!.advanced(by: sent), data.count - sent, 0)
        if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
        guard n > 0 else { throw KeepAwakeError.unavailable }
        sent += n
      }
    }
  }
  static func receive<T: Decodable>(_ type: T.Type, from fd: Int32, seconds: Int = 5) throws -> T {
    var data = Data()
    var buf = [UInt8](repeating: 0, count: 4096)
    let end = ContinuousClock.now.advanced(by: .seconds(seconds))
    while data.count < IPCProtocol.maxFrame {
      try wait(fd, POLLIN, until: end)
      let n = recv(fd, &buf, buf.count, 0)
      if n < 0 && (errno == EAGAIN || errno == EINTR) { continue }
      guard n > 0 else { throw KeepAwakeError.unavailable }
      data.append(contentsOf: buf.prefix(n))
      guard data.count <= IPCProtocol.maxFrame else { throw KeepAwakeError.invalidRequest }
      if let i = data.firstIndex(of: 10) {
        guard i == data.count - 1, String(data: data, encoding: .utf8) != nil else {
          throw KeepAwakeError.invalidRequest
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do { return try decoder.decode(type, from: data) } catch {
          throw KeepAwakeError.invalidRequest
        }
      }
    }
    throw KeepAwakeError.invalidRequest
  }
}
public protocol IPCTransport: Sendable {
  func send(_ request: IPCRequest) async throws -> IPCResponse
}
public struct LocalIPCClient: IPCTransport {
  let url: URL
  public init(socketURL: URL = KeepAwakePaths.socket) { url = socketURL }
  public func send(_ request: IPCRequest) async throws -> IPCResponse {
    try IPCProtocol.validate(request)
    return try await blocking {
      try PrivateFile.directory(url.deletingLastPathComponent())
      guard try PrivateFile.check(url, type: S_IFSOCK) else { throw KeepAwakeError.unavailable }
      let fd = try Socket.create()
      defer { close(fd) }
      guard try Socket.address(url, { connect(fd, $0, $1) }) == 0 else {
        throw KeepAwakeError.unavailable
      }
      try Socket.verify(fd)
      try Socket.sendFrame(request, to: fd)
      let r = try Socket.receive(
        IPCResponse.self, from: fd, seconds: request.op == .recover ? 125 : 5)
      guard r.version == 1, r.requestID == request.requestID, r.ok == (r.result != nil),
        r.ok != (r.error != nil)
      else { throw KeepAwakeError.invalidRequest }
      return r
    }
  }
}
public actor LocalIPCServer {
  public typealias Handler = @Sendable (IPCRequest) async throws -> IPCResult
  private var source: DispatchSourceRead?
  private var inFlight: [UUID: Task<Void, Never>] = [:]
  private var accepting = false
  private let url: URL
  public init(socketURL: URL = KeepAwakePaths.socket) { url = socketURL }
  private func track(_ id: UUID, _ task: Task<Void, Never>) { inFlight[id] = task }
  private func untrack(_ id: UUID) { inFlight[id] = nil }
  private func isAccepting() -> Bool { accepting }
  public func start(handler: @escaping Handler) throws {
    guard source == nil else { throw KeepAwakeError.busy }
    let url = self.url
    try PrivateFile.directory(url.deletingLastPathComponent())
    let lockURL = url.appendingPathExtension("lock")
    try PrivateFile.check(lockURL)
    let lock = open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard lock >= 0 else { throw KeepAwakeError.unavailable }
    do {
      guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw KeepAwakeError.busy }
      if try PrivateFile.check(url, type: S_IFSOCK) {
        let probe = try Socket.create()
        defer { close(probe) }
        guard try Socket.address(url, { connect(probe, $0, $1) }) != 0, errno == ECONNREFUSED,
          unlink(url.path) == 0
        else { throw KeepAwakeError.busy }
      }
      let fd = try Socket.listenAt(url)
      let stream = DispatchSource.makeReadSource(
        fileDescriptor: fd, queue: DispatchQueue(label: "KeepAwake.ipc"))
      let slots = DispatchSemaphore(value: 16)
      accepting = true
      stream.setEventHandler { [weak self] in
        let peer = accept(fd, nil, nil)
        guard peer >= 0 else { return }
        guard slots.wait(timeout: .now()) == .success else {
          close(peer)
          return
        }
        let taskID = UUID()
        let task = Task.detached { [weak self] in
          do {
            defer {
              close(peer)
              slots.signal()
            }
            let r = try await blocking {
              try Socket.configure(peer)
              try Socket.verify(peer)
              return try Socket.receive(IPCRequest.self, from: peer)
            }
            let response: IPCResponse
            do {
              try IPCProtocol.validate(r)
              guard await self?.isAccepting() == true else { throw KeepAwakeError.unavailable }
              response = .init(requestID: r.requestID, ok: true, result: try await handler(r))
            } catch {
              let e = error as? KeepAwakeError ?? .unavailable
              response = .init(
                requestID: r.requestID, ok: false,
                error: .init(code: e.rawValue, message: e.localizedDescription))
            }
            try await blocking { try Socket.sendFrame(response, to: peer) }
          } catch {}
          await self?.untrack(taskID)
        }
        Task { [weak self] in await self?.track(taskID, task) }
      }
      stream.setCancelHandler {
        close(fd)
        unlink(url.path)
        close(lock)
      }
      source = stream
      stream.resume()
    } catch {
      close(lock)
      throw error
    }
  }
  public func stop() async {
    accepting = false
    source?.cancel()
    source = nil
    let pending = Array(inFlight.values)
    for task in pending {
      await task.value
    }
    inFlight.removeAll()
  }
}
