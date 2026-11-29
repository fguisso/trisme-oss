#!/usr/bin/env bash
#MISE description="Baixa as dependências do projeto"
set -euo pipefail

flutter pub get --enforce-lockfile
