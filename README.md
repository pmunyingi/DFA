# ARC Ltd Dynamic Financial Analysis (DFA)

Stochastic Monte Carlo projection of ARC Ltd's growth, losses, reinsurance, P&L
and capital over 10 years (Pool 13 → Pool 22), implementing
[`DFA model design.md`](DFA%20model%20design.md).

One simulation trial = one 10-year path of the company. The engine runs N trials
through six chained modules per simulated year:

```
Growth → Gross losses → Reinsurance → Expenses → Investment → P&L → Capital & ECR
```

Every run is reproducible: **Scenario + seed + N trials → identical results.**

## Quick start

```bash
./run.sh
```

Then open **http://localhost:5173**. The script creates the Python venv, installs
both dependency sets on first run, and starts:

- **Backend** — FastAPI on `http://localhost:8001` (interactive docs at `/docs`)
- **Frontend** — Vite/React on `http://localhost:5173` (proxies `/api` → `:8001`)

> Port note: the backend uses **8001** (not the usual 8000) to avoid a collision
> observed on this machine. To change it, edit the port in `run.sh` and the proxy
> `target` in `frontend/vite.config.ts`.

### Run manually

```bash
# backend
cd backend && python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
.venv/bin/python -m uvicorn app.main:app --port 8001 --reload

# frontend (separate terminal)
cd frontend && npm install && npm run dev
```

### Tests

```bash
cd backend && PYTHONPATH=. .venv/bin/python tests/test_engine.py
```

Locks in the FY2025 calibration (GWP ~$48.6m, ECR ~951%), reproducibility, the
Pool-13 override, and the §7a state ordering (breach > going-concern > ruin).

## What's implemented

| Design § | Module | Status |
|---|---|---|
| §2 | Growth — per-policy retention/lapse (+ re-entry), premium drift, payout→renewal link, new-member Poisson acquisition | ✅ |
| §3 | Losses — **country × peril** granularity seeded from the actual Pool 12 book; trigger/severity Bayesian-shrunk from Pools 1–12 claims; ENSO Markov common shock with **regional loadings** (ESA/WCA); **hierarchical factor copula** (global + region×peril + peril + idiosyncratic, with Flood→TC compound link); loss-ratio lines (IIS, CAT); climate-trend per policy | ✅ |
| §4 | Reinsurance — QS / stop-loss / XL / QS+XL; cession schedule & ECR-linked rule-based retention; hardening/softening price cycle; capacity contraction; counterparty default | ✅ |
| §5–6 | Expenses (fixed/variable + stochastic inflation), investment (return correlated with inflation) | ✅ |
| §7 | P&L, capital roll-forward, factor-based ECR proxy back-solved to 951% | ✅ |
| §7a | Going-concern & risk-of-ruin tracker — state ladder on the path, first-passage ruin curves, ruin-year histogram, decomposition, breach-recovery | ✅ |
| §8 | Dashboard (fan charts, solvency, ruin panel, **country×peril portfolio drill-down**, growth), **Compare** view, deterministic **stress overlays** | ✅ |
| §9 | FastAPI + React/TypeScript, background runs with status polling | ✅ |

**Data pipeline.** `scripts/build_portfolio.py` reads `AllRiskPools_XportJune26.xlsx`
(290 policies across Pools 1–12) and bakes the **Pool 12 book** (59 policies) plus
history-calibrated priors into `app/data/pool12_portfolio.json`, which the engine
loads at startup — no xlsx or openpyxl needed at runtime. Re-run it only if the
export changes.

**Calibration anchors** (baseline scenario): Pool 12 risk-pool premium $37.3m +
IIS/CAT inward $11.3m = FY2025 GWP $48.6m; ECR back-solved to 951%; Pool 13 medium
plan $60.1m (deterministic override). Historical loss ratios (Drought ESA ~100%,
WCA ~84%, TC ~130%) drive the ~$34m mean gross loss. A 100k-trial run completes in ~2s.

**Two data findings worth a decision:**
1. **Ceding.** The design assumes 80% QS; the Pool 12 export's premium-weighted
   ceding is **16.3%**. The model defaults to 80% (per design) — switch it on the
   Assumptions page. Which is the intended "current" structure?
2. **Flood** has ~1 policy-year of history, so its priors are the design-§3
   logically-derived defaults (flagged ⚠ in the UI), not data.

Upgrade path (design §9 Phase 4): t-copula for tail dependence, the actual Class
3A BSCR schedule in place of the factor proxy, country-level loss granularity,
SQLite/Postgres + parquet persistence, and v2 management-action modelling.

## Architecture

```
backend/
  app/
    models.py            # Scenario — Policy (country×peril) + AggregateLine + assumptions
    portfolio_data.py    # loads the committed Pool 12 JSON as Policy defaults
    data/pool12_portfolio.json   # 59 Pool 12 policies + history-calibrated priors
    engine/
      simulation.py      # vectorised numpy MC — cell-level growth + factor-copula losses
      metrics.py         # aggregation → fans, solvency, ruin panel, country×peril portfolio
    presets.py           # deterministic stress overlays (§8)
    store.py             # in-memory scenario/run store + background execution
    main.py              # FastAPI endpoints
  scripts/build_portfolio.py    # xlsx → pool12_portfolio.json (offline)
  tests/test_engine.py
frontend/
  src/
    api.ts, types.ts     # typed API client mirroring the results payload
    pages/               # Assumptions · Run · Results · Compare
    components/          # FanChart (percentile bands), UI primitives
```

### API

| Method | Path | Purpose |
|---|---|---|
| GET | `/scenarios/default` | Calibrated baseline (form seed) |
| POST | `/scenarios` | Store a scenario (immutable once run) |
| GET | `/presets`, `/presets/{key}` | Stress overlays |
| POST | `/runs` | `{scenario, seed, n_trials}` → background job |
| GET | `/runs/{id}/status` | Poll status/progress |
| GET | `/runs/{id}/results` | Pre-aggregated percentiles & metrics |
