#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build_rust.sh
xcodegen generate --spec ios_app/project.yml
x=(xcodebuild "RESONA_REVISION=$(git rev-parse HEAD)" -project ios_app/Resona.xcodeproj -scheme Resona -derivedDataPath "$PWD/.build/Derived")
"${x[@]}" -destination 'generic/platform=iOS Simulator' -configuration Debug CODE_SIGNING_ALLOWED=NO build
"${x[@]}" -destination 'generic/platform=iOS' -configuration Release CODE_SIGNING_ALLOWED=NO build
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
mkdir "$folder/Payload"
ditto .build/Derived/Build/Products/Release-iphoneos/Resona.app "$folder/Payload/Resona.app"
lipo -verify_arch arm64 "$folder/Payload/Resona.app/Resona"
cmp models_manifest.json "$folder/Payload/Resona.app/models_manifest.json"
ditto -c -k --keepParent "$folder/Payload" "$folder/Resona-unsigned.ipa"
mv "$folder/Resona-unsigned.ipa" .build/Resona-unsigned.ipa
python3 scripts/check_ipa.py
git archive --format=zip -o .build/Resona-Xcode.zip HEAD
