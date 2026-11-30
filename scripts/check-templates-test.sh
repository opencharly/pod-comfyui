#!/bin/bash
set -eu
# check-templates-test.sh — a self-contained fixture test of the offline gate.
#
# It proves the gate can FAIL and that it shares the converter's manifest parser:
# a clean fixture (an authored source, its flattened UI, its fresh API twin and a
# matching VERSION) passes with exit 0, and the same fixture with one twin value
# corrupted is rejected with a non-zero exit. No network and no image are used.
#
# Usage: bash scripts/check-templates-test.sh   (run from anywhere)

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/templates/ui" "$TMP/templates/api" "$TMP/templates/src"
printf 'sample\ttemplates/src/sample.ui.json\tauthored\t-\tfixture authored graph\n' \
  > "$TMP/templates/manifest.tsv"
printf 'model_file\treason\tdecision\n' > "$TMP/templates/allowlist.tsv"
printf '# fixture model manifest (the default checkpoint needs no row)\n' > "$TMP/templates/model-manifest.tsv"

cat > "$TMP/object_info.json" <<'JSON'
{
  "CheckpointLoaderSimple": {
    "input": {"required": {"ckpt_name": [["v1-5-pruned-emaonly-fp16.safetensors"]]}},
    "output": ["MODEL", "CLIP", "VAE"]
  }
}
JSON

cat > "$TMP/templates/src/sample.ui.json" <<'JSON'
{
  "nodes": [
    {"id": 1, "type": "CheckpointLoaderSimple",
     "widgets_values": ["v1-5-pruned-emaonly-fp16.safetensors"]}
  ],
  "links": []
}
JSON

python3 -I "$ROOT/scripts/ui-to-api.py" --flatten "$TMP/templates/src/sample.ui.json" \
  --out "$TMP/templates/ui/sample.json"
python3 -I "$ROOT/scripts/ui-to-api.py" "$TMP/templates/ui/sample.json" \
  --out "$TMP/templates/api/sample.json" --object-info "$TMP/object_info.json"

bash "$ROOT/scripts/templates-version.sh" \
  --ui-dir "$TMP/templates/ui" --api-dir "$TMP/templates/api" \
  > "$TMP/templates/VERSION"

gate() {
  bash "$ROOT/scripts/check-templates.sh" \
    --ui-dir "$TMP/templates/ui" --api-dir "$TMP/templates/api" \
    --manifest "$TMP/templates/manifest.tsv" --allowlist "$TMP/templates/allowlist.tsv" \
    --model-manifest "$TMP/templates/model-manifest.tsv" --version-file "$TMP/templates/VERSION" \
    --object-info "$TMP/object_info.json" --src-dir "$TMP/templates/src"
}

gate
echo "check-templates-test: clean fixture passes (exit 0, authored manifest row parsed)"

python3 -I - "$TMP/templates/api/sample.json" <<'PY'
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
