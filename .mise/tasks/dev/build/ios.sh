#!/usr/bin/env bash
#MISE description="Build the iOS release app (requires macOS)"
#MISE wait_for=["dev:build:android"]
#MISE sources=[
#MISE   "mise.toml",
#MISE   "pubspec.yaml",
#MISE   "pubspec.lock",
#MISE   "lib/**/*",
#MISE   "ios/Podfile",
#MISE   "ios/Podfile.lock",
#MISE   "ios/Flutter/AppFrameworkInfo.plist",
#MISE   "ios/Flutter/Debug.xcconfig",
#MISE   "ios/Flutter/Release.xcconfig",
#MISE   "ios/Runner.xcodeproj/project.pbxproj",
#MISE   "ios/Runner/**/*",
#MISE   "!ios/Runner/GeneratedPluginRegistrant.*",
#MISE ]
#MISE outputs=["build/ios/iphoneos/Runner.app"]
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "dev:build:ios requires macOS with Xcode." >&2
  exit 1
fi

flutter build ios --release -t lib/main.dart
