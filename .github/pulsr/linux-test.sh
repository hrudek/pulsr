#!/usr/bin/env bash
set -euo pipefail
image="${SWIFT_IMAGE:-public.ecr.aws/docker/library/swift:6.4.3-noble@sha256:2bc2056cd84d930f86b8a292858f7696b0e469e95d06cd74f4a542666dd32222}"
root=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$root/.build/linux"
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$root:/src" -w /src "$image" bash -c '
  set -euo pipefail
  swift --version
  swift build --build-tests --scratch-path .build/linux
  swift test --skip-build --scratch-path .build/linux
'
