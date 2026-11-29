import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    do {
      try Self.excludeApplicationSupportFromBackup()
    } catch {
      // Do not start Dart or write sensitive data without the backup policy.
      fatalError("Unable to initialize device-only storage")
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // Attachments, recordings, drafts and the conversation cache live here and
  // must stay on this device. The flag covers the directory's contents.
  static func excludeApplicationSupportFromBackup() throws {
    let directory = try FileManager.default.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    )
    try excludeFromBackup(directory)
  }

  static func excludeFromBackup(_ url: URL) throws {
    var directory = url
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try directory.setResourceValues(values)
    guard try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
      .isExcludedFromBackup == true else {
      throw NSError(domain: "TrismeStorage", code: 1)
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
