#!/usr/bin/env bash
set -euo pipefail
python3 -m unittest discover -s .github/pulsr/tests -v
for script in .github/pulsr/*.sh scripts/*.sh scripts/lib/*.sh; do
  bash -n "$script"
done
shellcheck -x -P .github/pulsr .github/pulsr/*.sh scripts/*.sh scripts/lib/*.sh
if command -v go >/dev/null 2>&1; then
  go run github.com/rhysd/actionlint/cmd/actionlint@v1.7.11 -color -ignore SC2016 -ignore SC2129 .github/workflows/pulsr-*.yml
fi
