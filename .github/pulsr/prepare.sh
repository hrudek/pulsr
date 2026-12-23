#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/../.."
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen --version
xcodegen generate
