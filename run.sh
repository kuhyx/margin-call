#!/usr/bin/env bash
# Install all dependencies and start Margin Call in the browser.
# Usage: ./run.sh            (dev server on http://localhost:5173, opens a browser tab)
#        PORT=8080 ./run.sh  (pick another port)
#        NO_OPEN=1 ./run.sh  (do not open a browser tab)
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v node >/dev/null 2>&1 || ! command -v npm >/dev/null 2>&1; then
  echo "Node.js (20.19 or newer) and npm are required: https://nodejs.org/" >&2
  exit 1
fi

node_major=$(node -p 'process.versions.node.split(".")[0]')
if [ "$node_major" -lt 20 ]; then
  echo "Node.js $(node --version) is too old; Vite needs 20.19 or newer." >&2
  exit 1
fi

echo "Installing dependencies..."
if [ -f package-lock.json ]; then
  npm ci --no-audit --no-fund
else
  npm install --no-audit --no-fund
fi

port="${PORT:-5173}"
args=(--port "$port")
[ -z "${NO_OPEN:-}" ] && args+=(--open)

echo "Starting Margin Call on http://localhost:$port (Ctrl+C to stop)"
exec npm run dev -w @margin-call/gui -- "${args[@]}"
