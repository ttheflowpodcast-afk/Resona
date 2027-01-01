#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
if [[ "$(uname -s)" == Darwin ]]; then export MACOSX_DEPLOYMENT_TARGET=14.0; fi
(cd native/resona_dsp && cargo test --release --locked && cargo build --release --locked)
swiftc -swift-version 6 -strict-concurrency=complete -I native/include -L native/resona_dsp/target/release -lresona_dsp ios_app/Sources/Core/*.swift ios_app/Sources/CoreML/GitHubRelease.swift tests/main.swift -o .build/check
.build/check "$@"
