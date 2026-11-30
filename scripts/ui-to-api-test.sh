#!/bin/bash
set -eu
# ui-to-api-test.sh — a self-contained fixture test of the converter.
#
# It pins the LOAD_3D widget mapping: Save3DAdvanced stores four widgets_values
# (filename_prefix, viewport_state, width, height), and the API twin must carry
# all four in order. If LOAD_3D is dropped from the widget types, viewport_state
# is skipped, width takes the empty viewport value and the real height is lost.
#
# Usage: bash scripts/ui-to-api-test.sh   (run from anywhere)

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/object_info.json" <<'JSON'
{
  "Save3DAdvanced": {
    "input": {
      "required": {
        "model_3d": ["FILE_3D"],
        "filename_prefix": ["STRING", {"default": "3d/ComfyUI"}],
        "viewport_state": ["LOAD_3D", {}],
        "width": ["INT", {"default": 1024}],
        "height": ["INT", {"default": 1024}]
      }
    },
    "output": ["FILE_3D"]
  }
}
JSON

cat > "$TMP/ui.json" <<'JSON'
{
  "id": "fixture",
  "revision": 0,
  "nodes": [
    {
      "id": 143,
      "type": "Save3DAdvanced",
      "inputs": [{"name": "model_3d", "type": "FILE_3D", "link": null}],
      "outputs": [{"name": "model_3d", "type": "FILE_3D", "links": null}],
      "widgets_values": ["3d/ComfyUI", "", 1024, 1024]
    }
  ],
  "links": []
}
JSON

python3 -I "$ROOT/scripts/ui-to-api.py" "$TMP/ui.json" \
  --out "$TMP/api.json" --object-info "$TMP/object_info.json"

python3 -I - "$TMP/api.json" <<'PY'
import json
import sys

node = json.load(open(sys.argv[1]))["143"]["inputs"]
assert node.get("filename_prefix") == "3d/ComfyUI", node
assert node.get("viewport_state") == "", node
assert node.get("width") == 1024, node
assert node.get("height") == 1024, node
print("ui-to-api-test: Save3DAdvanced keeps viewport_state, width=1024, height=1024")
PY
