#!/bin/bash
set -euo pipefail

export PYTHONDONTWRITEBYTECODE=1

cd "$(dirname "${BASH_SOURCE[0]}")/scripts"

python3 -m unittest discover -s pr-review

for test_file in test_*.sh pr-review/test_*.sh; do
  echo "== $test_file"
  bash "$test_file"
done
