#!/bin/bash
set -eu
# select-templates-test.sh — a fixture run of the install-time template filter.
#
# It exercises both gates with no network and no image:
#   * a template whose model is present and whose VRAM budget fits is installed;
#   * a template whose model is absent is skipped with its reason;
#   * a template over the card's VRAM is skipped with its reason.
# The filter is the runtime's install decision, so it must be proven, not assumed.
#
# Usage: bash scripts/select-templates-test.sh   (run from the repo root)

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/templates" "$TMP/models/checkpoints" "$TMP/module/example_workflows"
: > "$TMP/models/checkpoints/present.safetensors"

cat > "$TMP/templates/fits.json" <<'JSON'
{"nodes": [{"id": 1, "type": "CheckpointLoaderSimple", "widgets_values": ["present.safetensors"]}], "links": []}
JSON
cat > "$TMP/templates/missing.json" <<'JSON'
{"nodes": [{"id": 1, "type": "CheckpointLoaderSimple", "widgets_values": ["absent.safetensors"]}], "links": []}
JSON
cat > "$TMP/templates/toobig.json" <<'JSON'
{"nodes": [{"id": 1, "type": "CheckpointLoaderSimple", "widgets_values": ["present.safetensors"]}], "links": []}
JSON
printf 'fits\t4\tfixture: model present and fits\nmissing\t4\tfixture: model absent\ntoobig\t99\tfixture: over the card\n' \
  > "$TMP/requirements.tsv"

python3 -I "$ROOT/templates/select-templates.py" \
  --templates "$TMP/templates" \
  --requirements "$TMP/requirements.tsv" \
  --models "$TMP/models" \
  --vram-gib 16 \
  --dest "$TMP/module/example_workflows"

test -f "$TMP/module/example_workflows/charly-fits.json"
test ! -e "$TMP/module/example_workflows/charly-missing.json"
test ! -e "$TMP/module/example_workflows/charly-toobig.json"
grep -q 'charly-fits' "$TMP/module/README.md"
grep -q 'absent.safetensors' "$TMP/module/README.md"
grep -q 'needs 99 GiB' "$TMP/module/README.md"
echo "select-templates-test: fits installed; missing model and over-VRAM skipped, both explained in README"
