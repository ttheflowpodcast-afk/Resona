#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
(cd native/resona_dsp && cargo test --release --locked && cargo build --release --locked)
swiftc -swift-version 6 -strict-concurrency=complete -I native/include -L native/resona_dsp/target/release -lresona_dsp ios_app/Sources/Core/*.swift tests/main.swift -o .build/check
.build/check "$@"
