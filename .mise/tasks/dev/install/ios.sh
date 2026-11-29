#!/usr/bin/env bash
#MISE description="Instala no aparelho o app iOS já buildado (requer macOS)"
#MISE sources=["build/ios/iphoneos/Runner.app/**/*"]
set -euo pipefail

app="build/ios/iphoneos/Runner.app"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "dev:install:ios precisa de macOS com Xcode." >&2
  exit 1
fi

if [[ ! -d "$app" ]]; then
  echo "$app não existe. Rode: mise run dev:build:ios" >&2
  exit 1
fi

flutter install --release --use-application-binary="$app"
