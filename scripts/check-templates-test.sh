#!/bin/bash
set -eu
# check-templates-test.sh — a self-contained fixture test of the offline gate.
#
# It proves the gate can FAIL: a clean fixture (a UI graph, its fresh API twin,
# a matching VERSION) passes with exit 0, and the same fixture with one twin
# value corrupted is rejected with a non-zero exit. The instrument is the
# repo's own check-templates.sh; no network and no image are involved.
#
# Usage: bash scripts/check-templates-test.sh   (run from anywhere)

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/ui" "$TMP/api"
printf '# fixture curated declaration\n' > "$TMP/manifest.tsv"
printf 'model_file\treason\tdecision\n' > "$TMP/allowlist.tsv"
printf '# fixture model manifest (the default checkpoint needs no row)\n' > "$TMP/model-manifest.tsv"

cat > "$TMP/object_info.json" <<'JSON'
{
  "CheckpointLoaderSimple": {
    "input": {"required": {"ckpt_name": [["v1-5-pruned-emaonly-fp16.safetensors"]]}},
    "output": ["MODEL", "CLIP", "VAE"]
  }
}
JSON

cat > "$TMP/ui/sample.json" <<'JSON'
{
  "nodes": [
    {"id": 1, "type": "CheckpointLoaderSimple",
     "widgets_values": ["v1-5-pruned-emaonly-fp16.safetensors"]}
  ],
  "links": []
}
JSON

python3 -I "$ROOT/scripts/ui-to-api.py" "$TMP/ui/sample.json" \
  --out "$TMP/api/sample.json" --object-info "$TMP/object_info.json"

bash "$ROOT/scripts/templates-version.sh" --ui-dir "$TMP/ui" --api-dir "$TMP/api" \
  > "$TMP/VERSION"

gate() {
  bash "$ROOT/scripts/check-templates.sh" \
    --ui-dir "$TMP/ui" --api-dir "$TMP/api" \
    --manifest "$TMP/manifest.tsv" --allowlist "$TMP/allowlist.tsv" \
    --model-manifest "$TMP/model-manifest.tsv" --version-file "$TMP/VERSION" \
    --object-info "$TMP/object_info.json"
}

gate
echo "check-templates-test: clean fixture passes (exit 0)"

python3 -I - "$TMP/api/sample.json" <<'PY'
import json
import sys

path = sys.argv[1]
doc = json.load(open(path))
doc["1"]["inputs"]["ckpt_name"] = "corrupted.safetensors"
with open(path, "w") as fh:
    json.dump(doc, fh, indent=2, sort_keys=True)
    fh.write("\n")
PY

if gate; then
  echo "check-templates-test: the corrupted twin was NOT rejected" >&2
  exit 1
fi
echo "check-templates-test: corrupted twin is rejected (non-zero exit)"
