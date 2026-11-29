#!/usr/bin/env bash
#MISE description="Fetch project dependencies"
set -euo pipefail

flutter pub get --enforce-lockfile
