#!/usr/bin/env bash
# Start the DFA backend (FastAPI on :8001) and frontend (Vite on :5173).
# Ctrl-C stops both.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"

# --- backend ---
cd "$ROOT/backend"
if [ ! -d .venv ]; then
  echo "→ creating venv & installing backend deps"
  python3 -m venv .venv
  .venv/bin/pip install -q -r requirements.txt
fi
echo "→ backend: http://localhost:8001  (docs at /docs)"
.venv/bin/python -m uvicorn app.main:app --port 8001 --reload &
BACK=$!

# --- frontend ---
cd "$ROOT/frontend"
if [ ! -d node_modules ]; then
  echo "→ installing frontend deps"
  npm install
fi
echo "→ frontend: http://localhost:5173"
npm run dev &
FRONT=$!

trap 'kill $BACK $FRONT 2>/dev/null' EXIT INT TERM
wait
