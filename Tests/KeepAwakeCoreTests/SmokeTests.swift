import Foundation
import Testing

@testable import KeepAwakeCore

@Test func validSettings() throws {
  try KeepAwakeSettings().validate()
  #expect(throws: KeepAwakeError.invalidRequest) {
    try KeepAwakeSettings(warningPercent: 20).validate()
  }
  #expect(throws: KeepAwakeError.invalidRequest) {
    try SessionDuration.timed(seconds: 0).validate()
  }

  #expect(throws: KeepAwakeError.invalidRequest) {
    try SessionDuration.timed(seconds: UInt64.max).validate()
  }
  #expect(throws: KeepAwakeError.invalidRequest) {
    try KeepAwakeSettings(graceSeconds: UInt64.max).validate()
  }
  try KeepAwakeSettings(warningPercent: 100, releasePercent: 0).validate()
}
