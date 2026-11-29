#!/usr/bin/env bash
#MISE description="Install the built iOS app on a device (requires macOS)"
#MISE sources=["build/ios/iphoneos/Runner.app/**/*"]
set -euo pipefail

app="build/ios/iphoneos/Runner.app"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "dev:install:ios requires macOS with Xcode." >&2
  exit 1
fi

if [[ ! -d "$app" ]]; then
  echo "$app is missing. Run mise run dev:build:ios." >&2
  exit 1
fi

flutter install --release --use-application-binary="$app"
