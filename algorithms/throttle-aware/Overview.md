### 1. A service with Full cpu usage does not mean bloated, and a shallow queue of requests does not mean service is healthy (almost the opposite)
- High CPU is not automatically bloat: A backend running hot may simply be processing real work (like heavy feed queries with n = 10) rather than failing or spinning. Treating high CPU alone as bad health can throw away good capacity.
- Health checks do not mean a shallow queue: A health probe returning 200 OK only shows the process can answer a lightweight ping. It does not prove the backend isn't sitting behind a backlog of slow or heavy requests, rising in-flight concurrency, or worse per-unit cost.
- Work varies by endpoint and backend: Requests have different weights (n), and each backend has its own baseline intercept (alpha) and per-unit slope (beta), so identical health status or raw request counts can hide very different queue pressure.

### 2. How does the algorithm work
![Alt text](pics/algo.png)

What goes IN and what comes OUT of a routing decision:
- **Inputs (IN):**
  * Request weight n (from route config or default_route_n) and request context.
  * Per-backend model and state: fitted $\alpha$ and $\beta$, cold-start readiness, health/eligibility, current in_flight, max_flight, and consecutive streak count (max_streak cap).
  * Policy thresholds: max_predicted_cost_ms (e.g., 12.0 ms) and rejection status code (e.g., 429).
- **Outputs (OUT):**
  * Compute C_eff across eligible backends (respecting max_streak so one backend isn't picked endlessly in a row when another eligible backend is available).
  * Let C_best = min_b C_eff,b.
  * If C_best > max_predicted_cost_ms: refuse/shed the request immediately (e.g., HTTP 429) with no upstream chosen and no extra work queued.
  * Otherwise: route to the chosen backend, increment its in_flight count, update streak state, emit telemetry, and feed observed completion latency back into the model window.

### 3. GOTCHAS: "RICH GET RICHER" AND WHY NOT 50/50
- **"Rich get richer" feedback loops:** Naive routing or stale cost models can create snowballing bias—either funneling too much traffic onto one backend or reacting too aggressively to transient load and swinging back and forth. Bounded parameter nudges and max_streak help keep decisions from locking up or oscillating wildly.
- **Why we don't split 50/50:**
  - First, backends aren't equal in resources: instances differ in CPU, memory, noisy neighbors, and live concurrency, which shows up in different intercepts ($\alpha$), per-unit slopes ($\beta$), and in-flight pressure—so 50% of requests does not mean 50% of actual capacity or queue depth.
  - Second, even if two backends were hypothetically identical in resources, hot vs. cold state happens all the time in real traffic and makes a huge difference: warm caches, hot working sets, or active buffers on one node can make requests much faster or keep a backend hotter than a cold peer, while request weights (n) and tail latency (P95/P99) also stay skewed under blind 50/50 splitting.

### 4. METRICS TO WATCH
- Backend traffic share: Percentage of routed requests per upstream (for example, ~56% vs ~44% once streak capping and cost routing settle).
- Latency percentiles and skewness: P50, P95, P99, max, and sample skewness to see if tail latency and right-skew are under control.
- 429 refusals by endpoint: Confirming expensive requests (like GET /feed, n = 10) take the load-shedding hit while simple n = 1 requests (like GET /posts/<id>) mostly get through.
- Model parameters and in-flight counts: Tracking alpha, beta, cold-start completion, and in-flight requests per backend to spot drift or saturation early.


### 5. RESULTS

**150 VUs:**



![Alt text](pics/results_150/part1.png)
![Alt text](pics/results_150/part2.png)

> **Results**
![Alt text](pics/results_150/results_150.png)


**300 VUs:**



![Alt text](pics/results_300/part1.png)
![Alt text](pics/results_300/part2.png)

> **Results**
![Alt text](pics/results_300/results_300.png)






**HOW TO RUN**
- First Terminal
```bash
docker compose up --build -d
docker compose logs -f > nginx_logs.log
```
- Second Terminal
```bash
cd k6
k6 run main.ts
```
Once load test is done do:
```bash
chmod +x log-parse.sh
./log-parse.sh > logs.txt
```
Scroll to the bottom of logs.txt for a global high level overview