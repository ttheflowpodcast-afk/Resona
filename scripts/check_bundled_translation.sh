#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
directory=$(mktemp -d)
trap 'rm -rf "$directory"' EXIT
python3 - "$directory" <<'PY'
import hashlib, json, pathlib, sys
pack = next(p for p in json.loads(pathlib.Path("models_manifest.json").read_text())["packs"] if p["role"]=="mt")
with (pathlib.Path("ios_app/EmbeddedModels") / pack["name"]).open("rb") as f:
    for entry in pack["files"]:
        data = f.read(entry["bytes"])
        if hashlib.sha256(data).hexdigest() != entry["sha256"]:
            raise ValueError(entry["name"])
        target = pathlib.Path(sys.argv[1]) / entry["name"]
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
PY
swiftc -parse-as-library -O -swift-version 6 -I native/include -L native/resona_dsp/target/release -lresona_dsp \
  ios_app/Sources/Core/*.swift ios_app/Sources/CoreML/{ModelFactory,Inference}.swift \
  scripts/BundledTranslation.swift -o "$directory/probe"
"$directory/probe" "$directory"
