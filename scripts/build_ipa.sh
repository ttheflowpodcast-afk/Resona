#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# -eq 1 && "${1:-}" != "--device-only" ) ]]; then exit 64; fi
bash scripts/build_rust.sh
xcodegen generate --spec ios_app/project.yml
x=(xcodebuild "RESONA_REVISION=$(git rev-parse HEAD)" -project ios_app/Resona.xcodeproj -scheme Resona -derivedDataPath "$PWD/.build/Derived")
if [[ "${1:-}" != "--device-only" ]]; then
  "${x[@]}" -destination 'generic/platform=iOS Simulator' -configuration Debug CODE_SIGNING_ALLOWED=NO build
fi
"${x[@]}" -destination 'generic/platform=iOS' -configuration Release CODE_SIGNING_ALLOWED=NO build
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
mkdir "$folder/Payload"
ditto .build/Derived/Build/Products/Release-iphoneos/Resona.app "$folder/Payload/Resona.app"
lipo "$folder/Payload/Resona.app/Resona" -verify_arch arm64
cmp models_manifest.json "$folder/Payload/Resona.app/models_manifest.json"
ditto -c -k --keepParent "$folder/Payload" "$folder/Resona-unsigned.ipa"
mv "$folder/Resona-unsigned.ipa" .build/Resona-unsigned.ipa
python3 scripts/check_ipa.py
git archive --format=zip -o .build/Resona-Xcode.zip HEAD
