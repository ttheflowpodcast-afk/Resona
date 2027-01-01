#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python scripts/verify_probes.py
if [[ "$(uname -s)" != Darwin ]] || ! command -v xcrun >/dev/null; then
  echo "Native Core ML requires macOS and Xcode" >&2
  exit 69
fi
mkdir -p .build
export MACOSX_DEPLOYMENT_TARGET=15.0
xcrun swiftc -O -swift-version 6 -parse-as-library ios_app/Sources/CoreML/ModelFactory.swift scripts/NativeProbe.swift -o .build/native-probe
.build/native-probe "$@"
