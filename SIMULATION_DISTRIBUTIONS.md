# DFA simulation — distributions & trial counts

A precise inventory of every random draw the Monte Carlo engine makes on each
run, generated from [simulation.py](backend/app/engine/simulation.py) and
verified by instrumenting the RNG. Numbers below are for the **calibrated
baseline** at the default trial count.

---

## 1. What "one run" actually simulates

| Dimension | Symbol | Default value | Set in |
|---|---|---|---|
| Trials (Monte Carlo paths) | `N` | **10,000** | `run_simulation(n_trials=…)` |
| Projection years (pools) | `Y` | **10** (Pool 13 → Pool 22, FY2027 → FY2036) | `scenario.horizon` |
| Policy cells (country × peril) | `C` | **110** (59 Pool-12 policies + 51 pipeline) | portfolio |
| Term basis | — | `actual` **and** `modelled` (both simulated) | `run_simulation(basis=…)` |

**Every scenario is simulated twice** — once on the `actual` (history-calibrated
Beta severity) basis and once on the `modelled` (design-return-period, linear
payout) basis — on the **same seed** for like-for-like comparison.

| Job | Simulations | Trial-paths (`N`) | Trial-years (`N×Y`) |
|---|---|---|---|
| Single scenario | 2 (actual + modelled) | 20,000 | 200,000 |
| **Stress suite** (baseline + 12 presets = 13 scenarios) | 26 | 260,000 | 2,600,000 |

Reproducibility: a single `numpy.random.default_rng(seed)` stream drives the
whole run, so `Scenario + seed + N` ⇒ bit-identical results.

---

## 2. Random draws per run — by distribution family

Instrumented tally for **one** `actual`-basis run (`N=10,000`, `C=110`, `Y=10`):

| Family | `rng` method | Calls | Scalar draws |
|---|---|---:|---:|
| Uniform `U(0,1)` | `random` | 107 | 33,770,000 |
| Standard normal `N(0,1)` | `standard_normal` | 50 | 19,000,000 |
| Lognormal | `lognormal` | 80 | 11,700,000 |
| Beta | `beta` | 10 | 11,000,000 |
| Normal `N(μ,σ)` | `normal` | 50 | 500,000 |
| Poisson | `poisson` | 30 | 300,000 |
| **Total** | | **327** | **76,270,000** |

On the `modelled` basis the 11.0M Beta severity draws become uniform draws
(inverse-CDF of a truncated exponential), so the total is unchanged at
**≈76.3 million scalar random numbers per simulation** — ~1.5 billion across a
full 26-simulation stress suite.

---

## 3. Every sampling site (what each distribution models)

### A. Growth block — per year, per cell `(N×C)` unless noted

| # | Site | Models | Distribution | Size × years | Draws |
|---|---|---|---|---|---:|
| 1 | Coverage growth `gfac` | annual limit & premium drift (~10%/yr, idiosyncratic) | **Lognormal**(1+`cg_mean`, `cg_sd`) | `N×C` × 10 | 11.0M |
| 2 | Signing hazard `newly` | eligible pipeline policy onboards this year | **Uniform** → Bernoulli(`signing_prob`) | `N×C` × 10 | 11.0M |
| 3 | Retention `renew` | member renews vs lapses | **Uniform** → Bernoulli(`p_retain` + payout boost) | `N×C` × 10 | 11.0M |
| 4 | Re-entry `reenter` | a lapsed member re-joins | **Uniform** → Bernoulli(`p_reentry`) | `N×C` × 10 | 11.0M |
| 5 | Funding regime `u_f` | systemic constrained-funding switch (persistent, whole-book) | **Uniform** → 2-state Markov | `N` × 9 (t>0) | 90k |

### B. New business — per year, per new-business peril (3), size `N`

| # | Site | Models | Distribution | Draws |
|---|---|---|---|---:|
| 6 | New-business count `cnt` | number of new deals won | **Poisson**(`lambda_new`) | 300k |
| 7 | New-business premium `pr` | premium per new deal | **Normal**(`mean_premium`, `premium_sd`) | 300k |
| 8 | New-business loss | loss on new business via loss-ratio | **Lognormal**(0.8, 0.6) | 300k |

### C. ENSO climate state — per year, size `N`

| # | Site | Models | Distribution | Draws |
|---|---|---|---|---:|
| 9 | ENSO onset/decay `u`, `u2` | El Niño / Neutral / La Niña semi-Markov cycle + oscillation bias | **Uniform** ×2 → semi-Markov | 180k |

### D. Loss block — hierarchical Gaussian factor copula, per year

| # | Site | Models | Distribution | Size × years | Draws |
|---|---|---|---|---|---:|
| 10 | Region×peril factor `R` | neighbouring-country correlation within a peril | **Standard normal** | `N×6` × 10 | 600k |
| 11 | Country×peril factor `Cc` | same-country correlation across perils | **Standard normal** | `N×72` × 10 | 7.2M |
| 12 | Shared TC–Flood factor `S` | common driver for cyclone & flood (drought independent) | **Standard normal** | `N` × 10 | 100k |
| 13 | Idiosyncratic factor `E` | cell-specific latent | **Standard normal** | `N×C` × 10 | 11.0M |
| 14a | Severity `sev` (actual) | payout severity given trigger | **Beta**(`a`,`b`) | `N×C` × 10 | 11.0M |
| 14b | Severity `sev` (modelled) | payout severity given trigger | **Uniform** → truncated **Exponential**(λ) | `N×C` × 10 | (11.0M) |

The four Gaussian factors (10–13) are combined into a latent `Z`, mapped through
Φ to a uniform `U`, and compared to the effective trigger probability `p_eff` to
fire each cell's payout — i.e. the **trigger is a correlated Bernoulli** for each
of the 110 cells, not an independent draw.

### E. Aggregate lines (IIS, CATLayer) — per year, per line (2), size `N`

| # | Site | Models | Distribution | Draws |
|---|---|---|---|---:|
| 15 | Premium drift `ad` | line premium growth | **Lognormal**(1+`drift_mean`, `drift_sd`) | 200k |
| 16 | Renewal `renew_a` | line renews | **Uniform** → Bernoulli(`p_retain`) | 200k |
| 17 | Re-entry | line re-enters | **Uniform** → Bernoulli(`p_reentry`) | 200k |
| 18 | Loss ratio `lr` | line loss ratio | **Lognormal**(`loss_ratio_mean`, `loss_ratio_sd`) | 200k |

### F. Financial roll-forward — per year, size `N`

| # | Site | Models | Distribution | Draws |
|---|---|---|---|---:|
| 19 | Reinsurance market `market_state` | soft/neutral/hard price cycle | **Uniform** → 3-state Markov | 100k |
| 20 | Variable expense ratio `var_ratio` | expense % of GWP noise | **Normal**(`variable_pct`, `variable_sd`) | 100k |
| 21 | Inflation `infl` | inflation shock (drives investment return) | **Normal**(`inflation_mean`, `inflation_sd`) | 100k |
| 22 | Investment residual `eps` | return not explained by inflation | **Standard normal** | 100k |
| 23 | Counterparty default | reinsurer fails to pay | **Uniform** → Bernoulli | 0 (prob = 0 by default) |

Investment return is built as `ret = return_mean + return_sd·(ρ·z_infl + √(1−ρ²)·eps)`
— i.e. #21 and #22 form a **correlated bivariate normal** (return ↔ inflation).

---

## 4. How many *distinct distributions* is that?

Counting parameterised marginal distributions (not scalar draws):

- **Per-cell marginals:** each of the **110 cells** carries its own trigger
  probability, Beta (or truncated-exponential) severity, lognormal coverage-growth,
  Bernoulli retention, Bernoulli signing → ~5 parameterised distributions per cell
  ≈ **550 cell-level distributions**.
- **Latent copula factors:** `6` region×peril + `72` country×peril + `1` shared
  TC–Flood + `110` idiosyncratic = **189 standard-normal factors** woven into one
  correlation structure.
- **Aggregate lines:** 2 lines × (drift, renewal, re-entry, loss-ratio) =
  **8 distributions**.
- **New business:** 3 perils × (Poisson count, Normal premium, Lognormal loss) =
  **9 distributions**.
- **Regime / macro processes:** ENSO semi-Markov (1), funding-regime Markov (1),
  reinsurance price Markov (1), inflation Normal (1), investment residual (1),
  expense-ratio Normal (1), counterparty Bernoulli (1) = **7 processes**.

⇒ on the order of **760+ parameterised distributions**, sampled `N×Y` = 100,000
times each, for **≈76 million scalar draws** per simulation.

---

## 5. What is *not* random (deterministic each run)

- Opening capital, loan amount/schedule, capital contributions & returns.
- Reinsurance **structure** (80% QS, 16% commission, 220% LR cap, the two
  stop-loss layers) — the *terms index* moves stochastically, the structure does not.
- ECR/BSCR risk factors, target & breach ratios, going-concern requirement formula.
- Premium multiples, experience loading, and the `loss_scale` anchoring expected
  loss to technical pricing (AAL = premium ÷ multiple).
- Pool-13 GWP override (if set) and all policy metadata.

---

## 6. Reproducibility & where to change trial count

- **Seed:** single stream `np.random.default_rng(seed)`, default `seed=42`.
  The trial explorer uses a derived stream `default_rng(seed + 777)` only to
  *pick* which paths to display — it does not affect the simulation.
- **Trial count:** `n_trials` argument to `run_simulation` (API: `RunRequest.n_trials`).
  Runtime and memory scale linearly in `N`; the worst-case "zero-breach" minimum
  capital is set by the single worst of `N` trials, so it is sensitive to `N`.
- **Draw order matters:** changing the sequence of `rng` calls re-shuffles the
  stream and changes results even at the same seed — keep the call order stable
  when editing the engine.

*Generated from the engine on 2026-07-05; regenerate the counts with the RNG
instrumentation snippet if the sampling sites change.*
