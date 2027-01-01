#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
owner=ttheflowpodcast-afk
repo="$owner/Resona"
mode=${1:---preflight}
[[ "$(gh api user --jq .login)" == "$owner" ]] || { echo 'Wrong repository owner'; exit 77; }
identity=$(gh api "repos/$repo" --jq 'select(.visibility=="public" and .permissions.push and .full_name=="ttheflowpodcast-afk/Resona") | .id')
[[ -n "$identity" && -f docs/repository-id && "$identity" == "$(cat docs/repository-id)" ]] || { echo 'Unverified destination identity or visibility'; exit 77; }
echo "Verified public $repo, repository ID $identity"
if [[ "$mode" == "--preflight" ]]; then exit 0; fi
python scripts/verify_release.py
[[ -z "$(git status --porcelain)" ]] || { echo 'Uncommitted changes'; exit 1; }
commit=$(git rev-parse HEAD)
tag=$(python -c 'import json; print(json.load(open("models_manifest.json"))["tag"])')
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9.]+)?$ ]]
assets=(.build/Resona-unsigned.ipa .build/Resona-Xcode.zip models_manifest.json models_manifest.schema.json conversion_report.json optimization_report.json THIRD_PARTY_NOTICES.txt docs/Apache-2.0.txt docs/*-LICENSE.txt .private/packs/*.resonapack)
for path in "${assets[@]}"; do test -s "$path"; done
python - "${assets[@]}" <<'PY'
import hashlib,sys,pathlib
with open('.build/SHA256SUMS','w') as out:
    for arg in sorted(sys.argv[1:]):
        p=pathlib.Path(arg)
        with p.open('rb') as f:print(hashlib.file_digest(f,'sha256').hexdigest(),p.name,sep='  ',file=out)
PY
assets+=(.build/SHA256SUMS)
if [[ "$mode" == '--dry-run' ]]; then printf '%s\n' "${assets[@]}"; exit 0; fi
if [[ "$mode" == '--publish' ]]; then
    git push "https://github.com/$repo.git" HEAD:refs/heads/main
    releases=$(gh api "repos/$repo/releases" --paginate --jq ".[]|select(.tag_name==\"$tag\")|[.draft,.target_commitish]|@tsv")
    if [[ -z "$releases" ]]; then
        gh release create "$tag" --repo "$repo" --target "$commit" --draft --title "Resona $tag" --notes "Device testing prerelease. Source $commit"
    else
        [[ "$releases" == $'true\t'"$commit" ]] || { echo 'Conflicting tag or existing publication'; exit 1; }
    fi
    for file in "${assets[@]}"; do
        name=$(basename "$file")
        remote=$(gh release view "$tag" -R "$repo" --json assets --jq ".assets[]|select(.name==\"$name\")|.digest")
        if [[ -n "$remote" ]]; then
            [[ "$remote" == "sha256:$(shasum -a 256 "$file" | cut -d' ' -f1)" ]] || exit 1
        else
            gh release upload "$tag" -R "$repo" "$file"
        fi
    done
    gh release view "$tag" -R "$repo" --json assets >.build/remote.json
    python - "${assets[@]}" <<'PY'
import json,hashlib,sys,pathlib
expected={}
for arg in sys.argv[1:]:
    p=pathlib.Path(arg)
    with p.open('rb') as f:expected[p.name]=(p.stat().st_size,'sha256:'+hashlib.file_digest(f,'sha256').hexdigest())
actual={a['name']:(a['size'],a['digest']) for a in json.load(open('.build/remote.json'))['assets']}
if expected!=actual:raise SystemExit('Inventory mismatch')
PY
    gh release edit "$tag" --repo "$repo" --prerelease --draft=false
elif [[ "$mode" != '--verify' ]]; then exit 64; fi
[[ "$(gh release view "$tag" -R "$repo" --json isDraft --jq .isDraft)" == 'false' ]]
fresh=$(mktemp -d)
gh release download "$tag" -R "$repo" --dir "$fresh"
cmp .build/SHA256SUMS "$fresh/SHA256SUMS"
(cd "$fresh" && shasum -a 256 -c SHA256SUMS)
[[ "$(gh api "repos/$repo" --jq .visibility)" == 'public' ]]
