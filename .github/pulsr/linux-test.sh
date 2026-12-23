#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$root/.build/linux"

# Prefer native Swift toolchain when already installed (e.g. GitHub ubuntu-latest runners)
# so CI is immune to public container registry rate/data limits.
if [[ "${SWIFT_USE_DOCKER:-0}" != "1" ]] && command -v swift >/dev/null 2>&1; then
  cd "$root"
  swift --version
  swift build --build-tests --scratch-path .build/linux
  swift test --skip-build --scratch-path .build/linux
  exit 0
fi

image="${SWIFT_IMAGE:-public.ecr.aws/docker/library/swift:6.4.3-noble@sha256:2bc2056cd84d930f86b8a292858f7696b0e469e95d06cd74f4a542666dd32222}"
if ! docker image inspect "$image" >/dev/null 2>&1; then
  docker pull "$image" || { image="swift:6.4.3-noble"; docker pull "$image"; }
fi
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$root:/src" -w /src "$image" bash -c '
  set -euo pipefail
  swift --version
  swift build --build-tests --scratch-path .build/linux
  swift test --skip-build --scratch-path .build/linux
'
