#!/bin/bash
# Build the browser version for https://kuhy.duckdns.org/apps/margin-call/.
# The GUI already runs with no server; saves stay in the visitor's browser.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[[ -d node_modules ]] || npm ci
npm run build -w @margin-call/gui -- --base "${SITE_BASE:-/apps/margin-call/}"
