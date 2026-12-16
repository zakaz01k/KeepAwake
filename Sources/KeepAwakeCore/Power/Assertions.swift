import Foundation
import IOKit.pwr_mgt

public struct SystemAssertionAdapter: IOPMAssertionAdapter {
  public init() {}
  public func create(network: Bool) throws -> UInt32 {
    var id: IOPMAssertionID = 0
    let kind = network ? kIOPMAssertNetworkClientActive : kIOPMAssertPreventUserIdleSystemSleep
    guard
      IOPMAssertionCreateWithName(
        kind as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
        "KeepAwake session" as CFString, &id) == kIOReturnSuccess
    else { throw KeepAwakeError.unavailable }
    return id
  }
  public func release(_ id: UInt32) { IOPMAssertionRelease(id) }
}
public actor IOKitPowerAssertionService: PowerAssertionControlling {
  private let adapter: any IOPMAssertionAdapter
  private var held: (UUID, [UInt32], NSObjectProtocol)?
  public init(adapter: any IOPMAssertionAdapter = SystemAssertionAdapter()) {
    self.adapter = adapter
  }
  public func acquire(session: UUID, network: Bool) throws {
    guard held == nil else { throw KeepAwakeError.busy }
    var ids = [try adapter.create(network: false)]
    do { if network { ids.append(try adapter.create(network: true)) } } catch {
      ids.forEach(adapter.release)
      throw error
    }
    held = (
      session, ids,
      ProcessInfo.processInfo.beginActivity(
        options: [.idleSystemSleepDisabled, .suddenTerminationDisabled], reason: "KeepAwake session"
      )
    )
  }
  public func release(session: UUID) {
    guard let (owner, ids, activity) = held, owner == session else { return }
    held = nil
    ids.reversed().forEach(adapter.release)
    ProcessInfo.processInfo.endActivity(activity)
  }
}
