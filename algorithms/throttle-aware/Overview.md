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


### 4. Architectural Decisions
Your load balancer sits in front of your app servers and decides two things:
1. Which backend server gets a request.
2. Whether a request is too "expensive" (predicted to take too long) right now and should get rejected early (429) instead of piling up on slow servers.

To do that smartly, the load balancer tracks:
- Per-endpoint reject streaks: Instead of one single "consecutive rejections in a row" counter for the whole server, we gave each route group (like GET /feed, GET /posts/:id, POST /posts, POST /posts/:id, GET /health) its own separate streak counter.
- A "window": A fixed slice of time (for example, every 10 seconds, checked on a 1-second timer). During a window, the load balancer counts requests and rejections, updates its cost math, and decides whether to loosen/tighten its cost threshold or trigger fallback behavior for the next window (the cost threshold is binded between min and max threshold and has a configurable step set to 1 ms)
- A window-long Round Robin fallback: An escape hatch where, for one full window, the load balancer stops rejecting based on predicted cost and just spreads traffic evenly across healthy servers in rotation (Round Robin), then after the window passes, we're back to executing our throttle aware algorithm

**WHY DID WE DO THIS?**

-  **Why separate rejection streaks per endpoint?**

>   Imagine POST /posts or POST /posts/:id is getting rejected repeatedly because its predicted cost is slightly over the limit. Meanwhile, GET /feed is getting tons of traffic and passing easily.

> With a single shared streak counter, every accepted GET /feed request reset the streak back to 0. So a write/react endpoint could get hammered with rejections over and over and never hit the streak limit needed to raise the threshold slightly and relieve the pressure. Giving each endpoint group its own counter means GET /feed passing doesn't blind the load balancer to POST /posts or POST /posts/:id getting rejected in a row.

- **Why use a "window" at all?**

> Real traffic is noisy—a single slow request or 50 milliseconds of jitter shouldn't cause the load balancer to panic or flip settings every millisecond. Grouping activity into time windows lets the load balancer step back, look at what actually happened over a short period, adjust thresholds smoothly, and reset per-window counts cleanly for the next slice of time.

- **Why do we need the window-long Round Robin fallback?**

> Cost-based rejection is great at protecting response times, but sometimes the load balancer's cost estimates or threshold get too aggressive and start rejecting too much traffic (above the allowed rejection share in a window), or possibly a much more common mistake is a misconfiguration with values that don't align that destroy your app in prod. 
   
> When that happens, queuing a one-window Round Robin fallback lets traffic flow without cost rejections for a full window so things can settle and rebalance—and then automatically switches back to cost-based protection so it doesn't stay off permanently.



### 5. Virtual Users

Each virtual user is simulated with a markov chain:
![Alt text](pics/markov.png)

Each advancement in the state is called an iteration (refering to `k6` terms)

The reason why we get `n` iterations completed, yet a slightly smaller number than `n` for requests is that in our graph we have a junction point, this node in the graph is simply made to avoid repetition in the graph (called `BRANCHE` in our code)


### 6. How is this algorithm supposed to be used?

this algorithm requires a very careful thorough choosing of configuratons, thats why it must be always accompanied by k6 constant testing whenever a value of configuration is tuned

there is basically a tradeoff here, we sacrificed user friendliness in this algorithm and gave control to the developers and admins who get to test and choose because servers differ in load, differ in how much computational effort each family of requests takes, so we sacrificed some user friendliness for flexibility here




### 7. METRICS TO WATCH
- Backend traffic share: Percentage of routed requests per upstream (for example, ~56% vs ~44% once streak capping and cost routing settle).
- Latency percentiles and skewness: P50, P95, P99, max, and sample skewness to see if tail latency and right-skew are under control.
- 429 refusals by endpoint: Confirming expensive requests (like GET /feed, n = 10) take the load-shedding hit while simple n = 1 requests (like GET /posts/<id>) mostly get through.
- Model parameters and in-flight counts: Tracking alpha, beta, cold-start completion, and in-flight requests per backend to spot drift or saturation early.


### 8. RESULTS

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

**450 VUs:**
![Alt text](pics/results_450/part1.png)
![Alt text](pics/results_450/part2.png)

> **Results**
![Alt text](pics/results_450/results_450.png)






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