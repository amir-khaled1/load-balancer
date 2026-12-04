

### k6 Markov Chain & Workload Scenarios (Presentation & Report Guide)

### 1. Why a Markov Chain for Virtual Users (`k6`)

Instead of sending flat, uniform, or purely random requests, **WACR-RR** models each `k6` Virtual User (VU) as a **Markov chain** to generate realistic, state-dependent user sessions:

- **State-driven transitions:** A user's next action depends on their current state (such as browsing the feed, opening a post, creating a post, reacting/commenting, or checking health), reflecting real user journeys rather than synthetic isolated hits.
- **Mixed request weights (`n`) and endpoints:** Different transitions hit different route families—such as `GET /feed` (heavier weight, e.g., `n = 10`), `GET /posts/<id>` (lighter weight, e.g., `n = 1`), and write/reaction routes like `POST /posts` or `POST /posts/<id>`—naturally creating uneven computational cost and contention across endpoints.
- **Repeatable stochastic behavior:** Transition probabilities shape traffic mix and pressure across routes while keeping load testing structured and comparable across runs.

![Alt text](pics/markov.png)

### 2. Workload Scenarios (Simulating Real System Behavior)

To test the real behavior of the system, several load regimes are simulated:

- **Progressive ramp-up by steps:** A gradual, step-by-step increase in load to observe how the charge accumulates over time.
- **Brutal spike scenario:** A sudden one-minute spike at the start, followed by a rapid sustained rise held for 2 minutes before descending. The **yellow curve** shows the **closed model** (virtual users wait for the response before proceeding), while the **red curve** shows the **open model** (virtual users do not wait for responses).

- **S4 — Endurance:** A constant number of virtual users fixed at **70%**—an endurance test for intense traffic over a long period.

- **S5 — Mixed traffic:** Two scenarios run in parallel for **10 minutes**, each with its own class: **heavy users** representing **20%** and **normal users** at **80%**.

### 3. Concurrency Scenarios (`150`, `300`, and `450` VUs)

To evaluate **WACR-RR** across escalating load and contention, `k6` scenarios vary virtual user concurrency (`150`, `300`, and `450` VUs):

- **150 VUs (Baseline / Moderate Load):** Establishes baseline routing behavior, linear regression cost fitting ($\alpha$, $\beta$), and low-to-moderate shedding behavior as backends warm up.
- **300 VUs (Elevated Contention):** Increases concurrent in-flight pressure so differences in backend capacity, cache warmth, request weight `n`, and per-route rejection streaks become more visible.
- **450 VUs (High Stress / Saturation):** Pushes queues deeper and tests early `HTTP 429` load shedding, bounded threshold adaptation over time windows, and the one-window Round Robin fallback under heavy pressure.

### 4. What to Connect Back to WACR-RR During Your Talk

- **Connect workload shape to routing decisions:** Show how Markov-driven traffic mixes cheap and expensive (`n = 10`) requests and hits write/read routes unevenly—the exact conditions that expose flaws in 50/50 routing or single global rejection counters.
- **Keep the focus on behavior, not script syntax:** Highlight *what* the Markov states, `BRANCHE` node, and `150` / `300` / `450` VU runs test in **WACR-RR**, leaving raw `k6` script details and full result tables for your written report and demo walkthrough.
