#!/usr/bin/env bash
#MISE description="Run the app on a device"
#MISE raw=true
#USAGE arg "<device>" help="Device ID shown by flutter devices"
set -euo pipefail

flutter run -d "${usage_device?}"
