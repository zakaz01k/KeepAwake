import Foundation
import Testing

@testable import KeepAwakeCore

struct PowerAssertionTests {
  @Test(arguments: [false, true]) func ownership(network: Bool) async throws {
    let adapter = FakeAssertionAdapter()
    let service = IOKitPowerAssertionService(adapter: adapter)
    let id = UUID()
    try await service.acquire(session: id, network: network)
    await service.release(session: UUID())
    #expect(adapter.released.isEmpty)
    await #expect(throws: KeepAwakeError.busy) {
      try await service.acquire(session: UUID(), network: false)
    }
    #expect(adapter.created == (network ? [false, true] : [false]))
    await service.release(session: id)
    await service.release(session: id)
    #expect(adapter.released == (network ? [2, 1] : [1]))
  }

  @Test(arguments: [1, 2]) func unwind(failure: Int) async throws {
    let adapter = FakeAssertionAdapter(failAt: failure)
    let service = IOKitPowerAssertionService(adapter: adapter)
    let id = UUID()
    await #expect(throws: KeepAwakeError.unavailable) {
      try await service.acquire(session: id, network: true)
    }
    await service.release(session: id)
    #expect(adapter.released == (failure == 1 ? [] : [1]))
    try await service.acquire(session: id, network: false)
    await service.release(session: id)
    #expect(adapter.released.last == UInt32(failure + 1))
  }
}
