#!/usr/bin/env bash
#MISE description="Gera os ícones a partir de assets/brand/hermes-symbol.svg"
set -euo pipefail

python3 tool/generate_brand_assets.py
