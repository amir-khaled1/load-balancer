#include "lb_model.h"
#include <math.h>

static ngx_uint_t
ring_cap(const lb_policy_cfg_t *cfg)
{
    return (cfg->ring_capacity == 0 || cfg->ring_capacity > LB_MAX_RING_CAPACITY)
           ? LB_MAX_RING_CAPACITY : cfg->ring_capacity;
}

void
lb_model_push_sample(lb_backend_t *b, const lb_policy_cfg_t *cfg,
                     double n, double latency_ms, ngx_uint_t healthy, ngx_msec_t now_ms)
{
    ngx_uint_t cap = ring_cap(cfg);

    b->samples[b->head] = (lb_sample_t) { n, latency_ms, healthy, now_ms };
    b->head = (b->head + 1) % cap;
    if (b->count < cap) b->count++;
    b->window_reqs++;
    b->total_reqs++;
    if (healthy) {
        b->healthy_peer = 1;
    }
}

static ngx_int_t
fit_ols(const lb_backend_t *b, ngx_uint_t cap, ngx_uint_t take,
        ngx_uint_t min_pts, double *a, double *beta)
{
    double     sn = 0.0, st = 0.0, snn = 0.0, snt = 0.0, denom;
    ngx_uint_t used = 0, i, idx;

    for (i = 0; i < take && i < b->count; i++) {
        idx = (b->head + cap - 1 - i) % cap;
        if (!b->samples[idx].healthy) continue;
        sn += b->samples[idx].n;
        st += b->samples[idx].latency_ms;
        snn += b->samples[idx].n * b->samples[idx].n;
        snt += b->samples[idx].n * b->samples[idx].latency_ms;
        used++;
    }
    if (used < min_pts) return NGX_DECLINED;

    denom = (double) used * snn - sn * sn;
    if (fabs(denom) < 1e-9) {
        *beta = 0.0;
        *a = st / (double) used;
        return NGX_OK;
    }

    *beta = ((double) used * snt - sn * st) / denom;
    *a = (st - (*beta) * sn) / (double) used;
    return NGX_OK;
}

static ngx_uint_t
valid_params(double a, double beta, const lb_policy_cfg_t *cfg)
{
    if (a < cfg->min_alpha_ms || a > cfg->max_alpha_ms) return 0;
    if (fabs(beta) > 1e-9 && (beta < cfg->min_beta || beta > cfg->max_beta)) return 0;
    return 1;
}

static double
spread_coverage(const lb_backend_t *b, ngx_uint_t cap, const lb_policy_cfg_t *cfg, ngx_uint_t *healthy_out)
{
    double     lo = 1e18, hi = -1e18, cov;
    ngx_uint_t h = 0, i, idx;

    for (i = 0; i < b->count; i++) {
        idx = (b->head + cap - 1 - i) % cap;
        if (!b->samples[idx].healthy) continue;
        h++;
        if (b->samples[idx].n < lo) lo = b->samples[idx].n;
        if (b->samples[idx].n > hi) hi = b->samples[idx].n;
    }
    *healthy_out = h;
    if (h == 0) return 0.0;
    if (fabs(cfg->max_cfg_n - cfg->min_cfg_n) < 1e-9) return cfg->zero_span_cov;

    cov = (hi - lo) / (cfg->max_cfg_n - cfg->min_cfg_n);
    if (cov < 0.0) return 0.0;
    if (cov > 1.0) return 1.0;
    return cov;
}

void
lb_model_evaluate(lb_backend_t *b, const lb_policy_cfg_t *cfg, ngx_msec_t now_ms,
                  ngx_log_t *log, ngx_uint_t b_idx)
{
    ngx_uint_t cap = ring_cap(cfg), healthy = 0;
    double     cov = spread_coverage(b, cap, cfg, &healthy);
    double     fa = 0.0, fb = 0.0;
    ngx_uint_t prev_cold = b->cold_start_done;
    ngx_uint_t updated = 0;
    ngx_int_t  fit_rc = NGX_DECLINED;
    ngx_uint_t params_ok = 0;
    const char *hold_reason = "none";

    if (healthy == 0) {
        hold_reason = "no_healthy_samples";
    } else if (!b->cold_start_done) {
        if (healthy < cfg->min_healthy_samples) {
            hold_reason = "min_healthy_samples";
        } else if (cov < cfg->min_spread_cov) {
            hold_reason = "min_spread_cov";
        } else {
            fit_rc = fit_ols(b, cap, b->count, cfg->min_fit_samples, &fa, &fb);
            if (fit_rc != NGX_OK) {
                hold_reason = "fit_ols_failed";
            } else {
                if (fb < 0.0) {
                    fb = 0.0;
                }
                params_ok = valid_params(fa, fb, cfg);
                if (!params_ok) {
                    hold_reason = "valid_params_failed";
                } else {
                    b->alpha_ms = fa;
                    b->beta_ms_per_unit = fb;
                    b->has_baseline = 1;
                    b->cold_start_done = 1;
                    updated = 1;
                }
            }
        }
    } else {
        fit_rc = fit_ols(b, cap, cfg->window_max_reqs, cfg->min_fit_samples, &fa, &fb);
        if (fit_rc == NGX_OK) {
            if (fb < 0.0) {
                fb = 0.0;
            }
            params_ok = valid_params(fa, fb, cfg);
            if (params_ok) {
                if (!b->has_baseline) {
                    b->alpha_ms = fa;
                    b->beta_ms_per_unit = fb;
                    b->has_baseline = 1;
                } else {
                    b->alpha_ms = (1.0 - cfg->nudge_gamma) * b->alpha_ms + cfg->nudge_gamma * fa;
                    b->beta_ms_per_unit = (1.0 - cfg->nudge_gamma) * b->beta_ms_per_unit + cfg->nudge_gamma * fb;
                }
                updated = 1;
            } else {
                hold_reason = "valid_params_failed";
            }
        } else {
            hold_reason = "fit_ols_failed";
        }
    }

    if (log && cfg->telemetry_log) {
        if (updated || (!prev_cold && b->cold_start_done)) {
            ngx_log_error(NGX_LOG_NOTICE, log, 0,
                          "lb_telemetry: backend[%ui] (%s) cold_start_done=%ui healthy=%ui cov=%.2f alpha_ms=%.2f beta=%.3f in_flight=%ui",
                          b_idx, b->peer_id, b->cold_start_done, healthy, cov,
                          b->alpha_ms, b->beta_ms_per_unit, b->in_flight);
        } else if (!b->cold_start_done) {
            ngx_log_error(NGX_LOG_NOTICE, log, 0,
                          "lb_telemetry: cold_start_hold backend[%ui] (%s) reason=%s healthy=%ui/%ui cov=%.2f/%.2f fit_rc=%i params_ok=%ui fa=%.2f fb=%.3f",
                          b_idx, b->peer_id, hold_reason, healthy, cfg->min_healthy_samples,
                          cov, cfg->min_spread_cov, (int) fit_rc, params_ok, fa, fb);
        }
    }

    b->window_reqs = 0;
    b->last_eval_ms = now_ms;
}

double
lb_model_predict_ms(const lb_backend_t *b, const lb_policy_cfg_t *cfg, double n)
{
    double alpha = b->has_baseline ? b->alpha_ms : 0.0;
    double beta  = b->has_baseline ? b->beta_ms_per_unit : cfg->min_beta;
    double pred  = alpha + beta * n;

    return (pred < 0.0) ? 0.0 : pred;
}

double
lb_model_effective_cost_ms(const lb_backend_t *b, const lb_policy_cfg_t *cfg, double n)
{
    double base = lb_model_predict_ms(b, cfg, n);
    double u = (cfg->max_flight > 0)
               ? ((double) b->in_flight / (double) cfg->max_flight)
               : (double) b->in_flight;
    double load_factor = 1.0 + u;

    return base * load_factor;
}