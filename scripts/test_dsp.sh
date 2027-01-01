#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
(cd native/resona_dsp && cargo test --release --locked && cargo build --release --locked)
gcc -shared -o .build/libfrontend.so -Wl,--whole-archive native/resona_dsp/target/release/libresona_dsp.a -Wl,--no-whole-archive -lm
python tests/synthesis.py
python tests/separation.py
python tests/speaker.py
python tests/tracking.py
bash scripts/test.sh .private/marian.json .private/synthetic-embeddings.json
