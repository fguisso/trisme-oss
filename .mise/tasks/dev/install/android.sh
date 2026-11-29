#!/usr/bin/env bash
#MISE description="Instala no aparelho o APK já buildado (ANDROID_SERIAL escolhe o aparelho)"
set -euo pipefail

apk="build/app/outputs/flutter-apk/app-release.apk"

if [[ ! -f "$apk" ]]; then
  echo "$apk não existe. Rode: mise run dev:build:android" >&2
  exit 1
fi

adb install -r "$apk"
