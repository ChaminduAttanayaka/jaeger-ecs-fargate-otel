#!/usr/bin/env bash
# Adds the three opentelemetry.* mappings to a WSO2 MI key-mappings.json so that the
# [opentelemetry] section of deployment.toml reaches synapse.properties.
#
# Usage: scripts/patch-key-mappings.sh path/to/key-mappings.json
set -euo pipefail

file="${1:?usage: $0 path/to/key-mappings.json}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

command -v jq >/dev/null || { echo "ERROR: jq is required" >&2; exit 1; }
jq empty "$file" || { echo "ERROR: $file is not valid JSON" >&2; exit 1; }

tmp="$(mktemp)"
jq -s '.[0] * .[1]' "$file" "$ROOT/wso2-mi/key-mappings.opentelemetry.json" > "$tmp"
mv "$tmp" "$file"

echo "Patched $file:"
jq -r 'to_entries[] | select(.key | startswith("opentelemetry.")) | "  \(.key) -> \(.value)"' "$file"
