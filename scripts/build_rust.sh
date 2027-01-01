#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../native/resona_dsp"
export IPHONEOS_DEPLOYMENT_TARGET=18.0
for target in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
    cargo build --locked --release --target "$target"
done
if ! command -v xcodebuild >/dev/null; then echo "Missing Xcode for XCFramework assembly" >&2; exit 69; fi
mkdir -p ../../.build
lipo -create target/{aarch64-apple-ios-sim,x86_64-apple-ios}/release/libresona_dsp.a -output ../../.build/libresona_sim.a
folder=$(mktemp -d)
xcodebuild -create-xcframework -library target/aarch64-apple-ios/release/libresona_dsp.a -headers ../include -library ../../.build/libresona_sim.a -headers ../include -output "$folder/ResonaDSP.xcframework"
if [[ -d ../ResonaDSP.xcframework ]]; then mv ../ResonaDSP.xcframework "$folder/previous.xcframework"; fi
mv "$folder/ResonaDSP.xcframework" ../
