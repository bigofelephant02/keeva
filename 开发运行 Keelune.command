#!/bin/zsh -l
set -e
cd "${0:A:h}"
python3 scripts/run_macos.py --hot
