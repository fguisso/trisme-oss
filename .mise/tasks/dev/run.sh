#!/usr/bin/env bash
#MISE description="Executa o app em um dispositivo"
#MISE raw=true
#USAGE arg "<device>" help="ID do dispositivo, listado por flutter devices"
set -euo pipefail

flutter run -d "${usage_device?}"
