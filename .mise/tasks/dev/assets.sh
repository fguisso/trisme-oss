#!/usr/bin/env bash
#MISE description="Generate icons from assets/brand/hermes-symbol.svg"
set -euo pipefail

python3 tool/generate_brand_assets.py
