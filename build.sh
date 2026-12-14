#!/bin/bash
# The pixi builder installs the default environment only; the MCP HTTP bridge has an
# environment of its own (pixi.toml).
set -eu
pixi install --frozen --environment mcp-bridge
