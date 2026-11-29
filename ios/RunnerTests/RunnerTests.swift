import Flutter
import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {

  func testApplicationSupportExcludedFromBackup() throws {
    try AppDelegate.excludeApplicationSupportFromBackup()
    let directory = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true)
    XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
      .isExcludedFromBackup, true)
  }

  func testExclusionFailureIsPropagated() {
    XCTAssertThrowsError(try AppDelegate.excludeFromBackup(
      URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)))
  }

}
