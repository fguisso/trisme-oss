#!/usr/bin/env bash
#MISE description="Gera o APK assinado de uma versão publicada"
#USAGE arg "<version>" help="Versão no formato MAJOR.MINOR.PATCH"
set -euo pipefail

version="${usage_version?}"

if [[ ! "$version" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
  echo "Versão inválida: $version" >&2
  exit 1
fi

# Sem a chave fixa o Gradle assinaria com a chave de debug, e o Android
# recusaria o APK como atualização das instalações existentes.
if [[ ! -f android/key.properties ]]; then
  echo "android/key.properties não encontrado" >&2
  exit 1
fi

# Três dígitos por parte mantêm o versionCode sempre crescente.
build_number=$((BASH_REMATCH[1] * 1000000 + BASH_REMATCH[2] * 1000 + BASH_REMATCH[3]))

flutter build apk --release -t lib/main.dart \
  --build-name="$version" \
  --build-number="$build_number" \
  --dart-define=APP_VERSION="$version"

cp build/app/outputs/flutter-apk/app-release.apk \
  "build/app/outputs/flutter-apk/trisme-$version.apk"
