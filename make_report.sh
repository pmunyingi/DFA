#!/usr/bin/env bash
# Build a standalone, offline, shareable DFA report — one self-contained HTML
# file (DFA_report.html) that colleagues double-click. No server, no upload.
#
#   ./make_report.sh              # 10,000 trials, seed 42
#   ./make_report.sh 20000 7      # trials, seed
set -euo pipefail
cd "$(dirname "$0")"

TRIALS="${1:-10000}"
SEED="${2:-42}"

echo "==> Building self-contained frontend…"
( cd frontend && npm run build:standalone )

echo "==> Running the suite and baking the report…"
( cd backend && .venv/bin/python scripts/make_report.py --trials "$TRIALS" --seed "$SEED" )

echo "==> Done.  Share  ./DFA_report.html"
