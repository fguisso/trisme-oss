#!/usr/bin/env bash
#MISE description="Install the built APK on a device (select it with ANDROID_SERIAL)"
set -euo pipefail

apk="build/app/outputs/flutter-apk/app-release.apk"

if [[ ! -f "$apk" ]]; then
  echo "$apk is missing. Run mise run dev:build:android." >&2
  exit 1
fi

adb install -r "$apk"
