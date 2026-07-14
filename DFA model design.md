# ARC Ltd Dynamic Financial Analysis (DFA) — Model Design

**Status:** Draft v0.1 for discussion · 2026-07-04
**Purpose:** Stochastic Monte Carlo projection of growth, losses, reinsurance, P&L and capital over 10 years (Pools 13–22), serving four uses: strategic/capital planning, reinsurance structure testing, solvency monitoring (ECR/BSCR), and pricing/portfolio mix.
**Stack:** Python API (FastAPI) + React frontend.

---

## 1. Model architecture

One simulation trial = one 10-year path of the company. The engine runs N trials (default 10,000; 100,000 for tail metrics) through six chained modules per simulated year:

```
Growth → Gross losses → Reinsurance → Expenses → Investment → P&L → Capital & ECR
   ↑______________________________________________________________________|
                    (capital feeds back into next year's constraints)
```

All modules read from a single **Scenario** object (the full assumption set). Every run is reproducible: Scenario + seed + N trials → identical results. Users create scenarios, run them, and compare runs side by side.

### Simulation dimensions

| Dimension | Value |
|---|---|
| Time step | Annual (one pool = one year) |
| Horizon | 10 years, Pool 13 (FY2027) → Pool 22 |
| Trials | 10k default, 100k for tail work |
| Lines of business | Drought, Tropical Cyclone, Flood, IIS, CAT Layer (inward re) |
| Loss granularity | Region × peril (see §3) — country level optional later |
| Currency | USD |

---

## 2. Growth module (premium)

GWP is driven by three stochastic components per line:

**a. Member retention.** Each insured Member State renews with probability *p_retain* (calibrated from Pool 1–12 renewal history; sovereign premium is subsidy-dependent so retention is the single biggest premium risk). Model as Binomial(n_members, p_retain). Allow *p_retain* to depend on prior-year payout (a country that received a payout renews at higher probability — testable assumption).

**b. New member acquisition.** Poisson(λ_new) new members per year, each bringing premium drawn from a distribution of country premium sizes (historical: ~$1–5m per country). λ_new can be scenario-linked to premium-subsidy availability (ADRiFi, philanthropic replenishment) — this is where the "0.1% ODA → +4 members" type scenarios plug in.

**c. Premium per member drift.** Coverage deepening/attrition: lognormal multiplicative drift on average premium per renewing member (mean ~+2–4%, σ from history).

GWP_t(line) = retained premium + new-member premium + drift. Baseline calibration: Pool 12 actuals ($48.6m FY2025 across lines), Pool 13 plan ($60.1m medium scenario). Deterministic overrides let you force the Pool 13 low/medium/high plan cases.

**Output:** GWP by line by year, member count path.

---

## 3. Loss module (per-peril frequency/severity) — *core discussion area, see §10*

Parametric book = short tail: losses are known and paid within the pool year, no meaningful IBNR or reserve risk. This removes the reserving module a classical DFA needs — a major simplification that makes the 10-year horizon tractable.

### Structure

**Granularity: country × peril** (decided 2026-07-04). Each policy is a cell: country, peril, premium, limit, trigger probability, conditional payout distribution. The simulated portfolio is literally next year's expected bordereau, so portfolio-mix questions (marginal risk of adding a country, concentration limits) fall out directly.

**The design-return-period principle** (used across all perils, and the whole answer for flood): a parametric product's own structure encodes its frequency/severity prior. If a policy attaches at the 1-in-5-year index level and exhausts at 1-in-25, then p(trigger) ≈ 20%/yr and p(full limit) ≈ 4%/yr *by construction* — no external data needed. The payout-given-trigger distribution interpolates between attachment and exhaustion (decreasing density: partial payouts likelier than full-limit). Every ARC policy has these design points from pricing; they are the logically-derived priors, with history as the Bayesian update where it exists.

**Drought** (largest line, densest history):
- Per country: trigger ~ Bernoulli(p | ENSO state, regional factor); payout given trigger ~ Beta on [attachment, limit].
- Priors from **Africa RiskView** technical pricing (drought is ARV's domain) + design return periods; updated with Pool 1–12 trigger history per country.
- Common shock: an annual **ENSO state factor** (El Niño / neutral / La Niña, Markov transition matrix from the public ONI series) shifts trigger probabilities across countries simultaneously, with regional loadings (El Niño → Southern Africa dry; La Niña → Horn dry). This is what produces the realistic "bad year hits multiple countries at once" behaviour (cf. 2024: $84.8m claims). **In v1** (decided).

**Tropical Cyclone** (ARV does not cover TC — priors come from **ARC's TC pricing model / TC Explorer**):
- Frequency: Poisson(λ) triggering landfalls per season on the SW Indian Ocean corridor (Madagascar, Mozambique, Comoros, Malawi); λ from TC-model trigger rates + design return periods; Fytia & Gezani 2025 ($9.4m) as reference event.
- Severity: payout ~ fraction of exposed limits, right-skewed; correlated across countries within one event (one cyclone can trigger Madagascar and Mozambique together).

**Flood** (new 2025, no history; **no external elicitation — logically derived**, decided): priors entirely from the design-return-period principle applied to the flood policies' attachment/exhaustion points, plus the flood pricing model's technical EL. Wide parameter uncertainty flagged in UI. Correlate partially with TC (cyclone-induced flooding) and with La Niña state.

**IIS + CAT Layer (inward):** aggregate loss-ratio distributions (lognormal on LR) — too small and heterogeneous to warrant frequency/severity yet.

**Climate nonstationarity — settings option** (decided): a per-peril trend factor on trigger probabilities (e.g. 0–3%/yr multiplicative drift, default **off**), exposed in the Assumptions page so any scenario can be run stationary and trended and compared on identical seeds.

### Dependency structure

Gaussian copula (upgradeable to t-copula for tail dependence) across peril aggregates, with ENSO as the explicit common driver for drought/flood. Target: reproduce the historical pattern where the worst years are multi-peril, multi-region.

### Calibration sources
1. **Design return periods per policy** (attachment/exhaustion) — the universal prior, available from pricing for every policy including flood.
2. **Per-peril technical pricing models**: Africa RiskView (drought), ARC TC model / TC Explorer (cyclone), flood pricing model — each policy's technical EL and exceedance points.
3. **ARC payout history, Pools 1–12** — country-level trigger/payout record as the Bayesian update (thin alone: ~12 obs/peril at portfolio level, more at country-trigger level).
4. **Public ENSO series (ONI)** for the Markov climate driver — no internal ask needed.

**Output per trial-year:** gross loss by line, plus event detail (which regions triggered) for drill-down.

---

## 4. Reinsurance module

Fully parameterised structure engine so alternatives can be tested against each other on identical loss paths (same seed → true like-for-like comparison):

| Structure | Parameters |
|---|---|
| Quota share (current) | cession % (80% current), ceding commission (**15% on ceded premium**, current), by line or whole-account |
| Stop-loss (pre-Pool 12) | attachment (LR %), exhaustion, premium rate |
| Per-occurrence XL | attachment, limit, reinstatements, rate on line |
| Combinations | QS + XL on retention, etc. |

Net position per year: net premium = GWP − ceded premium + ceding commission (15% × ceded); net loss = gross − recoveries.

**Retention strategy (cession schedules).** The cession % is a *path*, not a constant, so retention-increase strategies can be tested: hold 80%; step down (e.g. 80 → 70 → 60 → 50% over Pools 13–16 as capital grows); or **rule-based retention** — cession set each year by a formula on the prior year-end ECR ratio (e.g. cede 80% below ECR 500%, 60% at 500–800%, 40% above 800%). The rule-based mode is the interesting one: it converts the 951% ECR into retained margin (each point of retention keeps the underwriting profit currently ceded net of the 15% commission) while the going-concern tracker in §7a shows exactly how much retention the balance sheet tolerates at a chosen confidence level. Comparison runs on identical seeds quantify the retained-profit vs ruin-probability trade-off directly.

**Reinsurance price cycle (hardening/softening).** Ceded terms are stochastic, not fixed, driven by a two-factor cycle model:

1. **Experience factor (own book):** after a year with ceded LR above a threshold (say 100%), terms harden at renewal — ceding commission drops (e.g. 15% → 10% → 7.5% floor) and/or QS is re-rated via a premium margin loading; XL rate-on-line rises. Hardening decays back toward baseline over 2–3 clean years (mean-reverting, e.g. AR(1) on a "terms index" with shocks fired by loss years).
2. **Market factor (global cycle):** an exogenous soft/neutral/hard Markov state for the retro/cat market (calibrate transition probabilities to historical global cat-cycle lengths, ~3–7 year phases), shifting all ceded pricing regardless of own experience. This captures the scenario where a quiet ARC book still renews into a post-global-cat hard market.

Combined terms index = experience × market. It scales ceding commission (down), QS margin (up), XL RoL (up), and in the extreme hard state can trigger **capacity contraction** (max cession available drops below the desired cession — forcing retention up at exactly the wrong time, a key going-concern interaction worth seeing in the outputs). Optional: counterparty default toggle (probability reinsurer fails to pay in extreme tail).

**Key output:** distribution of net result under each structure; reinsurance efficiency = ceded premium − expected recoveries − commission (the cost of capital relief).

---

## 5. Expense module

Split fixed (headcount, offices — note Abidjan cost base from Sept 2026) vs variable (% of GWP). Baseline: 15.2% of GWP total (FY2025), fixed portion inflated at a stochastic inflation rate (Normal, ~2.5% mean), variable portion scaling with simulated GWP. Expense ratio then improves naturally with growth — matching the observed 20.5% → 15.2% trajectory.

---

## 6. Investment module

Invested assets = capital + premium float. Portfolio assumed conservative fixed income. Annual return ~ Normal(μ, σ) with μ ≈ current portfolio yield, σ ≈ 2–3%, optionally correlated with the inflation draw. Deliberately simple — ARC's risk is overwhelmingly on the liability side; don't over-engineer this. (Upgrade path: two-asset model with duration/rate shock if the FI Committee wants it.)

---

## 7. P&L and capital module

Per trial-year:

```
  GWP
− ceded premium
+ ceding commission
= Net earned premium (short tail: written ≈ earned)
− net claims
− expenses
= Underwriting result
+ investment income
= Net result
```

**Capital roll-forward:** Capital_t = Capital_{t−1} + net result + new Class B/C contributions (deterministic scenario input — e.g. a KfW-type replenishment) − any capital returns. Mutual, no dividends.

**Required capital (ECR proxy):** factor-based BSCR-like formula — premium risk charge (factor × net premium) + cat risk charge (factor × net PML or TVaR of the simulated net loss) + asset risk charge. Calibrate factors so the model reproduces the known FY2025 ECR ratio of 951% — that back-solve anchors the proxy without needing the full BMA calculation. (v2: replace proxy with the actual Class 3A BSCR schedule.)

**ECR ratio_t = available / required.** Bye-law threshold: ≤150% = "Financially Unsustainable" (48-hour Board notice). The model's headline solvency metric is **P(ECR ≤ 150% at any point in 10 years)** and **P(ECR ≤ 300%)** as an amber early-warning band.

---

## 7a. Going-concern & risk-of-ruin tracker

Each trial is classified per year against a ladder of states, evaluated on the *path* (first-passage), not just the year-10 snapshot — a trial that dips below threshold in year 4 and recovers still counts as a breach:

| State | Definition | Interpretation |
|---|---|---|
| **Healthy** | ECR > 300% | Normal operations |
| **Amber** | ECR ≤ 300% | Early-warning band; management action zone |
| **Bye-law breach** | ECR ≤ 150% | "Financially Unsustainable" — 48-hour Board notice, 15-day cure |
| **Going-concern failure** | Capital_t < capital required to underwrite Pool t+1 | Cannot write the next year's book — see below |
| **Ruin** | Capital ≤ 0 | Absolute ruin — cannot pay claims |

**Going-concern test (capital-based).** At each year-end, compute the capital required to underwrite the *planned* next pool: required = ECR requirement on next year's projected net premium + cat charge on the planned book, at the 150% minimum ratio (target ratio configurable — the Board may demand writing at ≥300%). A trial-year fails going concern when end-year capital falls below this. This is the operationally decisive metric: the company can be far from ruin yet unable to responsibly open the next pool. Report **P(going-concern failure)** per year and cumulative, plus the **underwriting capacity headroom** distribution (capital ÷ capital required per $1 of planned GWP) — which also answers the inverse question: how much growth can the balance sheet support at a given confidence level.

**Ruin metrics (headline outputs):**
- **Probability of ruin by horizon:** P(first passage of capital ≤ 0 within t years), cumulative for t = 1…10 — the classical risk-of-ruin number. Reported alongside P(bye-law breach) and P(going-concern failure); the three will order as breach > going-concern > ruin.
- **Expected time to ruin** conditional on ruin occurring, and the distribution of ruin years (does ruin cluster early, driven by a single mega-year, or late, driven by attrition?).
- **Ruin decomposition:** for ruined trials, attribute the terminal drawdown to loss experience vs premium shrinkage vs expense drag vs reinsurance cost — tells you whether the killer is catastrophe risk or a slow business-model bleed.
- **Recovery statistics:** of trials breaching 150%, share that cure within 1 year without new capital vs those needing a contribution — directly informs how real the 15-day cure provision is.

**Secondary viability indicators** (reported, not part of the state ladder): three consecutive underwriting losses; member count below a diversification floor; GWP below fixed-expense breakeven; reinsurance cost above a set share of GWP post-hardening. These catch the slow business-model bleed that capital metrics miss in a subsidy-dependent mutual.

**Management actions (v2).** Optionally model the realistic response inside impaired states: expense cuts, cession increase, capital call to Class B/C members. v1 runs "passive management" — deliberately conservative, shows the unmanaged risk.

---

## 8. Outputs and metrics

**Per run dashboard:**
- Fan charts (P5/P25/median/P75/P95) for GWP, net result, capital, ECR ratio over 10 years.
- Solvency: P(ECR ≤ 150%) per year and cumulative; P(negative net result); 1-in-100 and 1-in-200 net loss (VaR/TVaR 99%, 99.5%) — the 1-in-200 aligns with BMA thinking.
- **Ruin & going-concern panel (§7a):** state-ladder waterfall (share of trials in each state per year), cumulative first-passage ruin curves, ruin-year histogram, ruin decomposition, going-concern flag rates, breach-recovery stats.
- Reinsurance: gross vs net loss distributions, ceded/recovered by year, structure efficiency.
- Portfolio: contribution to risk by peril/region (marginal TVaR), diversification benefit.
- Growth: member count distribution, premium concentration.

**Scenario comparison view:** two or more runs side by side (e.g. 80% QS vs 50% QS + XL; Pool 13 high vs low growth).

**Deterministic stress overlays** (run through the same engine with fixed shocks): repeat-of-2024 ($84.8m gross), triple El Niño drought years, loss of 5 members in one year, reinsurance non-renewal.

---

## 9. Webapp architecture

### Backend (Python / FastAPI)
- **Engine:** numpy-vectorised across trials (trials × years × lines arrays); a full 100k-trial run should complete in seconds, no need for distributed compute. Numba only if profiling demands it.
- **API:** `POST /scenarios` (pydantic-validated assumption sets), `POST /runs` (scenario + seed + N → background job), `GET /runs/{id}/status`, `GET /runs/{id}/results/...` (pre-aggregated percentiles, metrics; raw trial data downloadable as parquet).
- **Storage:** SQLite/Postgres for scenarios and run metadata; parquet files for trial-level results (DuckDB for ad-hoc queries).
- **Versioning:** scenarios are immutable once run — edits create a new version. Full audit trail (this matters when results reach the Board or the UR Committee).

### Frontend (React + TypeScript)
Pages: **Assumptions** (form-based scenario editor with sensible defaults + docs per parameter), **Portfolio** (lines, regions, limits), **Reinsurance** (structure builder), **Run** (trials, seed, progress), **Results** (dashboard per §8, Plotly or Recharts), **Compare** (multi-run). Export: PNG charts + XLSX summary tables for Board packs.

### Build order
1. **Phase 1 — engine + notebook validation.** Core simulation in Python, calibrated to reproduce FY2025 actuals and Pool 13 plan. Validate before any UI exists.
2. **Phase 2 — API + minimal UI.** One scenario, run, results dashboard.
3. **Phase 3 — comparison, stress overlays, reinsurance structure builder.**
4. **Phase 4 — refinements:** t-copula, actual BSCR schedule, country-level losses.

---

## 10. Loss-module decisions (resolved 2026-07-04) and data requirements

| # | Decision | Resolution |
|---|---|---|
| 1 | History vs pricing weight | Pricing-model priors + design return periods, history as Bayesian update. Requires the data below |
| 2 | Granularity | **Country × peril** |
| 3 | ENSO driver | **In v1** |
| 4 | Climate nonstationarity | **Settings toggle**, per-peril trend factor, default off |
| 5 | Flood priors | **Logically derived** from design return periods + flood pricing model; no external elicitation |
| 6 | Reinsurer distributions | Not requested; calibrate from internal data |

### Data requirements (internal asks, roughly in priority order)

1. **Pool-by-pool policy bordereau, Pools 1–13** — per policy: country, peril, gross premium, limit, attachment & exhaustion index levels *with their design return periods*, technical EL, actual payout. This single dataset powers the loss module (priors + update), the growth module (renewal history falls out of it), and validation. If pricing files store return periods per policy, this is an extract, not new work.
2. **Renewal/membership history by pool** — join year, lapse year, reason if known (subsidy ended, payout dissatisfaction, fiscal) → retention probabilities and the payout-renewal link.
3. **Reinsurance placement history** — per pool: structure, cession %, ceding commission, reinsurance premium, reinsurer LR → baselines the price-cycle model with ARC's own renewal experience (incl. the stop-loss → QS transition terms).
4. **Expense split** — fixed vs variable, FY2023–25 (finance) → §5 parameters.
5. **Investment portfolio** — current allocation and yield history → §6 parameters.

### Data already in hand (no ask needed)

- **Capital accounts 2014–2025** (`ARCLtd_CapitalAccounts_Detailed_2014-2025.xlsx`, in this folder) — twelve audited year-end capital positions by account (FCDO/KfW/Class A). Gives the **opening balance sheet** for the projection and a 12-year realized capital path to validate the capital roll-forward against (the year-on-year deltas embed each year's net result, including the 2024 drawdown and 2025 recovery).
- **FY2025 actuals** — GWP $48.6m, claims $21.4m, expense ratio 15.2%, ECR 951% — the §7 back-solve anchor.
- **Wiki payout record (partial)** — documented per-country payouts (Senegal 2015 $16.5m, 2019 ~$23.1m combined; Madagascar ~$13m over 5 yrs incl. Fytia/Gezani; Somalia Deyr $5.5m; Zimbabwe $32m WFP-intermediated; Kenya 2014–16 no-trigger years; Zambia 2023/24). Useful cross-check on the bordereau, not a substitute for it.
- **ONI ENSO series** — public.
