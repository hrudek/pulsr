#!/usr/bin/env bash
set -euo pipefail
: "${APP_CONFIG:?}" "${SOURCE_SHA:?}" "${RUNNER_TEMP:?}" "${GITHUB_RUN_NUMBER:?}"
here=$(cd "$(dirname "$0")" && pwd)
field() { python3 -c 'import json,os,sys; print(json.loads(os.environ["APP_CONFIG"])[sys.argv[1]])' "$1"; }
scheme=$(field scheme) project=$(field project)
export BUILD_NUMBER=$GITHUB_RUN_NUMBER
bash "$here/prepare.sh"
cd "$here/../.."
mkdir -p "$RUNNER_TEMP/output"
xcodebuild archive \
  -project "$project" -scheme "$scheme" -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$RUNNER_TEMP/output/App.xcarchive" \
  -derivedDataPath "$RUNNER_TEMP/DerivedData" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  | tee "$RUNNER_TEMP/output/xcodebuild.log"
echo "Build number $BUILD_NUMBER" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
echo "build_number=$BUILD_NUMBER" >> "${GITHUB_OUTPUT:-/dev/null}"
python3 "$here/provenance.py"
