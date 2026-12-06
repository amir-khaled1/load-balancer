#ifndef LB_CONFIG_H
#define LB_CONFIG_H

#include <ngx_config.h>
#include <ngx_core.h>
#include <ngx_http.h>

#define LB_MAX_ROUTES       64
#define LB_ROUTE_KEY_MAX    128
#define LB_PEER_NAME_MAX    128
#define LB_DEFAULT_CFG_PATH "/etc/nginx/lb_config.json"

typedef struct {
    char   method_path[LB_ROUTE_KEY_MAX];
    double n;
} lb_route_t;

typedef struct {
    lb_route_t routes[LB_MAX_ROUTES];
    ngx_uint_t route_count;

    double     default_n;
    double     min_cfg_n;
    double     max_cfg_n;

    ngx_uint_t min_healthy_samples;
    double     min_spread_cov;
    double     zero_span_cov;

    double     min_alpha_ms;
    double     max_alpha_ms;
    double     min_beta;
    double     max_beta;

    ngx_msec_t window_interval_ms;
    ngx_uint_t window_max_reqs;
    ngx_uint_t ring_capacity;

    double     nudge_gamma;
    ngx_uint_t min_fit_samples;

    /* Throttling / rejection & telemetry settings */
    double     max_predicted_cost_ms;
    double     min_threshold_ms;
    double     max_threshold_ms;
    ngx_uint_t reject_streak_limit;
    double     threshold_step_ms;
    ngx_uint_t max_flight;
    ngx_uint_t min_flight;
    ngx_uint_t reject_status_code;
    ngx_uint_t reject_during_cold_start;
    ngx_uint_t telemetry_log;
    ngx_uint_t max_streak;
    double rr_fallback_reject_share;
} lb_policy_cfg_t;

void        lb_cfg_set_defaults(lb_policy_cfg_t *cfg);
void        lb_cfg_set_route(lb_policy_cfg_t *cfg, const char *key, double n);
void        lb_cfg_recompute_bounds(lb_policy_cfg_t *cfg);
const char *lb_cfg_path(void);
double      lb_cfg_resolve_n(ngx_http_request_t *r, const lb_policy_cfg_t *cfg);
ngx_uint_t lb_cfg_resolve_route_idx(ngx_http_request_t *r);

#endif