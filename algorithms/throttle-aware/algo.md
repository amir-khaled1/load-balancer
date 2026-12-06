### WACR-RR Pitch Outline (Video Presentation)

### 1. Why Naive Load Balancing Fails (The AI & Data-Driven Hook)

Instead of treating load balancing like a static rulebook or trusting shallow signals, **WACR-RR** (*Windowed Adaptive Cost Routing with Round-Robin Fallback*) treats routing and load shedding as a data-driven, AI-inspired estimation problem:

* **High CPU isn't automatically bloat:** A backend running hot can simply be processing heavy work (such as weight `n = 10`) rather than failing or spinning.
* **A `200 OK` health ping doesn't mean a shallow queue:** An instance can answer lightweight health checks while sitting behind slow or heavy in-flight requests.
* **50/50 routing ignores real asymmetry:** Backends differ in hardware, noisy neighbors, warm vs. cold caches/state, and live in-flight concurrency, while unguarded feedback loops can cause "rich get richer" bias or wild swings.



### 2. Linear Regression Cost Modeling, Cold Start & Per-Request Decisions

At the core of **WACR-RR** (`lb_model.c` / `lb_model.h`) is a **linear regression cost model** that learns how request cost scales per backend from observed completion feedback, paired with cold-start warmup and early load shedding:

* **Linear regression cost prediction:** Each backend models request cost as a linear relationship driven by a fitted baseline intercept ($\alpha$), a per-unit slope ($\beta$), and request weight (`n`), combined with live `in_flight` concurrency and streak caps—while full equations and derivations live in the written report.


* **Cold-start readiness:** Initially we have a classic round robin whose purpose is to collect enough data to predict requests costs for each backend, once all backends have collected enough data, we rely on the linear regression model to predict requests cost


* **Two jobs per request:** Pick the lowest-cost eligible backend, or shed early (`HTTP 429`) when even the best predicted cost is too high right now so slow queues don't snowball.


* **Decision path:**
* **Round Robin fallback active:** Route across healthy backends in Round Robin without cost-based `429` shedding for that window.
* **Cost-aware path active:** Compare the best predicted cost (`C_best`) against the active threshold (bounded between min and max thresholds): shed immediately (`429`) with no upstream chosen if `C_best` exceeds the threshold, or route to the chosen backend, increment `in_flight`, update streaks, and feed completion latency back into the model.





### 3. The Three Control Mechanisms (What + Why)

* **Per-endpoint reject streaks:**
* **What:** Separate consecutive-rejection counters per route group (such as `GET /feed`, `GET /posts/<id>`, `POST /posts`, `POST /posts/<id>`, `GET /health`).
* **Why:** High-volume passing reads like `GET /feed` don't reset or blind streaks on heavier or write routes, letting threshold relief trigger when a specific route family keeps getting rejected.


* **Rolling time windows:**
* **What:** Fixed time slices (such as checked on a `1s` tick over a window like `10s`) that aggregate traffic and rejections, nudge thresholds within bounds, and reset window counters cleanly.
* **Why:** Smooths out millisecond jitter so adaptation follows real load trends rather than reacting to brief noise.


* **One-window Round Robin fallback:**
* **What:** Queues a single-window Round Robin bypass when window rejections exceed the allowed share (or misconfiguration/over-shedding spikes errors), then returns to cost-aware routing after that window finishes.
* **Why:** Acts as a temporary safety valve to relieve over-rejection and let traffic flow without permanently turning off tail-latency protection.





### 4. Tuning & Validation with `k6`

* **Flexibility vs. simplicity:** **WACR-RR** trades plug-and-play defaults for tunable controls tailored to real server and workload behavior.
* **Empirical testing:** Every configuration change is tested with `k6` across concurrency levels (`150`, `300`, and `450` VUs), checking traffic split, `p95`/`p99`/`max` latency, `429`s by endpoint, and failure rates—with the heavy math in the report.