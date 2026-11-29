#!/usr/bin/env bash
#MISE description="Build a signed APK for a release"
#USAGE arg "<version>" help="Version in MAJOR.MINOR.PATCH format"
set -euo pipefail

version="${usage_version?}"

if [[ ! "$version" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
  echo "Invalid version: $version" >&2
  exit 1
fi

# Release updates require the same signing key as the installed app.
if [[ ! -f android/key.properties ]]; then
  echo "android/key.properties is missing" >&2
  exit 1
fi

# Reserve three digits each for the minor and patch numbers.
build_number=$((BASH_REMATCH[1] * 1000000 + BASH_REMATCH[2] * 1000 + BASH_REMATCH[3]))

flutter build apk --release -t lib/main.dart \
  --build-name="$version" \
  --build-number="$build_number" \
  --dart-define=APP_VERSION="$version"

cp build/app/outputs/flutter-apk/app-release.apk \
  "build/app/outputs/flutter-apk/trisme-$version.apk"
