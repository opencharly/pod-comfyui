#!/bin/bash
# The pixi builder installs the default environment only; the local API and MCP servers
# have environments of their own (pixi.toml).
set -eu
for environment in api-proxy mcp mcp-bridge; do
  pixi install --frozen --environment "$environment"
done
