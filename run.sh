#!/usr/bin/env bash
# Start Margin Call in the browser, installing dependencies only when needed.
# Usage: ./run.sh            (dev server on http://localhost:5173, opens a browser tab)
#        PORT=8080 ./run.sh  (pick another port)
#        NO_OPEN=1 ./run.sh  (do not open a browser tab)
#        REINSTALL=1 ./run.sh (force a clean `npm ci`)
#
# Dependencies are installed on the first run, and again only when
# package-lock.json or a package.json is newer than the last install, so a
# normal start skips npm entirely and the server is up in well under a second.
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

# npm writes node_modules/.package-lock.json at the end of every install.
stamp=node_modules/.package-lock.json
needs_install() {
  [ -n "${REINSTALL:-}" ] && return 0
  [ -f "$stamp" ] && [ -x node_modules/.bin/vite ] || return 0
  for f in package-lock.json package.json packages/*/package.json; do
    [ -f "$f" ] && [ "$f" -nt "$stamp" ] && return 0
  done
  return 1
}

if needs_install; then
  echo "Installing dependencies (first run or package files changed)..."
  if [ -f package-lock.json ]; then
    npm ci --no-audit --no-fund
  else
    npm install --no-audit --no-fund
  fi
fi

port="${PORT:-5173}"
args=(--port "$port")
[ -z "${NO_OPEN:-}" ] && args+=(--open)

echo "Starting Margin Call on http://localhost:$port (Ctrl+C to stop)"
cd packages/gui
exec ../../node_modules/.bin/vite "${args[@]}"
