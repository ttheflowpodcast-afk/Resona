#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=--preflight
for opt in "$@"; do
  case "$opt" in
    --publish|--dry-run|--preflight|--verify) mode=$opt ;;
    --resume) ;;
    *) exit 64 ;;
  esac
done
if [[ "$mode" == --verify ]]; then exec bash scripts/publish_to_github.sh --verify; fi
if [[ "$mode" == --preflight ]]; then
  for tool in gh xcodegen xcodebuild python cargo swiftc; do command -v "$tool" || echo "Missing $tool"; done
  exec bash scripts/publish_to_github.sh --preflight
fi
python conversion/fetch.py
python conversion/fixture.py
python conversion/resume.py
python conversion/sidecars.py
python scripts/package_models.py
bash scripts/test.sh .private/marian.json
python tests/pack_integrity.py
python scripts/verify_release.py --local
bash scripts/build_ipa.sh
bash scripts/publish_to_github.sh "$mode"
