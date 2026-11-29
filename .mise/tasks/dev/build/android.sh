#!/usr/bin/env bash
#MISE description="Gera o APK de release"
#MISE sources=[
#MISE   "mise.toml",
#MISE   "pubspec.yaml",
#MISE   "pubspec.lock",
#MISE   "lib/**/*",
#MISE   "android/build.gradle.kts",
#MISE   "android/settings.gradle.kts",
#MISE   "android/gradle.properties",
#MISE   "android/gradle/wrapper/gradle-wrapper.properties",
#MISE   "android/app/build.gradle.kts",
#MISE   "android/app/src/main/**/*",
#MISE   "!android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java",
#MISE ]
#MISE outputs=["build/app/outputs/flutter-apk/app-release.apk"]
set -euo pipefail

flutter build apk --release -t lib/main.dart
