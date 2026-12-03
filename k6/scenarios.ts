import { Options } from 'k6/options';

const SCENARIO = __ENV.SCENARIO || 'S1';
const C_MAX = Number(__ENV.C_MAX || 400); // Calibrate from S2 before running S4/S5

// ~0.34 req/s per VU => 30 VU ≈ 10 req/s, 400 VU ≈ 136 req/s
const BASE_RATE = Number(__ENV.BASE_RATE || 10);
const SPIKE_RATE = Number(__ENV.SPIKE_RATE || 136);

const SCENARIO_CONFIGS: Record<string, Options['scenarios']> = {
  // S1: Baseline on 1 Node instance (10 -> 150 VU in 3 min)
  S1: {
    baseline: {
      executor: 'ramping-vus',
      startVUs: 10,
      stages: [{ duration: '3m', target: 300 }],
      gracefulRampDown: '10s',
    },
  },

  // S2: Ramp-up on 3–4 instances (+50 VU steps: 10s ramp, 50s hold, up to 500 VU)
  S2: {
    ramp_up: {
      executor: 'ramping-vus',
      startVUs: 0,
      stages: [50, 100, 150, 200, 250, 300, 350, 400, 450, 500].flatMap((vus) => [
        { duration: '10s', target: vus },
        { duration: '50s', target: vus },
      ]),
      gracefulRampDown: '15s',
    },
  },

  // S3: Closed-model Spike (30 VU -> 400 VU in 10s, hold 2 min, back to 30 VU; total 5m30s)
  S3: {
    spike_closed: {
      executor: 'ramping-vus',
      startVUs: 30,
      stages: [
        { duration: '1m', target: 30 },
        { duration: '10s', target: 400 },
        { duration: '2m', target: 400 },
        { duration: '10s', target: 30 },
        { duration: '2m10s', target: 30 },
      ],
      gracefulRampDown: '10s',
    },
  },

  // S3_OPEN: Complementary open-model Spike (constant offered arrival rate even if server stalls)
  S3_OPEN: {
    spike_open: {
      executor: 'ramping-arrival-rate',
      startRate: BASE_RATE,
      timeUnit: '1s',
      preAllocatedVUs: 100,
      maxVUs: 600, // Hard cap to keep k6 host CPU < 80%
      stages: [
        { duration: '1m', target: BASE_RATE },
        { duration: '10s', target: SPIKE_RATE },
        { duration: '2m', target: SPIKE_RATE },
        { duration: '10s', target: BASE_RATE },
        { duration: '2m10s', target: BASE_RATE },
      ],
    },
  },

  // S4: Soak test (70% of Cmax for 20 min)
  S4: {
    soak: {
      executor: 'constant-vus',
      vus: Math.round(C_MAX * 0.7),
      duration: '20m',
      gracefulStop: '15s',
    },
  },

  // S5: Heterogeneous traffic (80% normal VUs, 20% heavy VUs for 10 min)
  S5: {
    normal_users: {
      executor: 'constant-vus',
      vus: Math.round(C_MAX * 0.8),
      duration: '10m',
      env: { VU_TYPE: 'normal' },
      gracefulStop: '15s',
    },
    heavy_users: {
      executor: 'constant-vus',
      vus: Math.round(C_MAX * 0.2),
      duration: '10m',
      env: { VU_TYPE: 'heavy' },
      gracefulStop: '15s',
    },
  },
};

export const options: Options = {
  scenarios: SCENARIO_CONFIGS[SCENARIO] ?? SCENARIO_CONFIGS.S1!,
  thresholds: {
    http_req_failed: ['rate<0.01'],
    'http_req_duration{name:feed}': ['p(95)<500'],
    'http_req_duration{name:post_get}': ['p(95)<200'],
    'http_req_duration{name:react}': ['p(95)<400'],
    'http_req_duration{name:post_create}': ['p(95)<400'],
  },
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};