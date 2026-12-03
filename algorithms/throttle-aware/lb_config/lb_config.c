#include "lb_config.h"
#include <stdlib.h>
#include <string.h>

void
lb_cfg_set_route(lb_policy_cfg_t *cfg, const char *key, double n)
{
    ngx_uint_t i;

    for (i = 0; i < cfg->route_count; i++) {
        if (strcmp(cfg->routes[i].method_path, key) == 0) {
            cfg->routes[i].n = n;
            return;
        }
    }

    if (cfg->route_count < LB_MAX_ROUTES) {
        snprintf(cfg->routes[cfg->route_count].method_path, LB_ROUTE_KEY_MAX, "%s", key);
        cfg->routes[cfg->route_count].n = n;
        cfg->route_count++;
    }
}

void
lb_cfg_recompute_bounds(lb_policy_cfg_t *cfg)
{
    ngx_uint_t i;
    double     lo = cfg->default_n;
    double     hi = cfg->default_n;

    for (i = 0; i < cfg->route_count; i++) {
        if (cfg->routes[i].n < lo) {
            lo = cfg->routes[i].n;
        }
        if (cfg->routes[i].n > hi) {
            hi = cfg->routes[i].n;
        }
    }

    cfg->min_cfg_n = lo;
    cfg->max_cfg_n = hi;
}

void
lb_cfg_set_defaults(lb_policy_cfg_t *cfg)
{
    memset(cfg, 0, sizeof(*cfg));
    cfg->default_n = 1.0;

    lb_cfg_set_route(cfg, "GET /health",     1.0);
    lb_cfg_set_route(cfg, "GET /posts/:id",  1.0);
    lb_cfg_set_route(cfg, "POST /posts",     2.0);
    lb_cfg_set_route(cfg, "POST /posts/:id", 4.0);
    lb_cfg_set_route(cfg, "GET /feed",      10.0);
    lb_cfg_recompute_bounds(cfg);

    cfg->min_healthy_samples = 30;
    cfg->min_spread_cov = 0.5;
    cfg->zero_span_cov = 1.0;

    cfg->min_alpha_ms = 0.0;
    cfg->max_alpha_ms = 2000.0;
    cfg->min_beta = 0.0;
    cfg->max_beta = 500.0;

    cfg->window_interval_ms = 10000;
    cfg->window_max_reqs = 50;
    cfg->ring_capacity = 256;

    cfg->nudge_gamma = 0.15;
    cfg->min_fit_samples = 10;

    cfg->max_predicted_cost_ms = 12.0;
    cfg->min_threshold_ms = 8.0;
    cfg->max_threshold_ms = 20.0;
    cfg->reject_streak_limit = 10;
    cfg->threshold_step_ms = 1.0;
    cfg->max_flight = 8;
    cfg->min_flight = 1;
    cfg->reject_status_code = NGX_HTTP_TOO_MANY_REQUESTS; /* 429 */
    cfg->reject_during_cold_start = 0;
    cfg->telemetry_log = 1;
    cfg->max_streak = 10;
    cfg->rr_fallback_reject_share = 0.0;
}

const char *
lb_cfg_path(void)
{
    const char *p = getenv("LB_CONFIG_PATH");
    return (p && p[0]) ? p : LB_DEFAULT_CFG_PATH;
}

static void
normalize_path(const ngx_str_t *uri, char *out, size_t sz)
{
    size_t  len = uri->len;
    u_char *p = uri->data;
    u_char *q = ngx_strlchr(p, p + len, '?');

    if (q) {
        len = (size_t) (q - p);
    }
    while (len > 1 && p[len - 1] == '/') {
        len--;
    }
    if (len >= sz) {
        len = sz - 1;
    }

    ngx_memcpy(out, p, len);
    out[len] = '\0';

    if (strncmp(out, "/posts/", 7) == 0 && out[7] != '\0' && strchr(out + 7, '/') == NULL) {
        snprintf(out, sz, "/posts/:id");
    }
}

double
lb_cfg_resolve_n(ngx_http_request_t *r, const lb_policy_cfg_t *cfg)
{
    char       norm[256];
    char       key[280];
    ngx_uint_t i;

    normalize_path(&r->uri, norm, sizeof(norm));
    snprintf(key, sizeof(key), "%.*s %s", (int) r->method_name.len, r->method_name.data, norm);

    for (i = 0; i < cfg->route_count; i++) {
        if (strcmp(key, cfg->routes[i].method_path) == 0) {
            return cfg->routes[i].n;
        }
    }
    return cfg->default_n;
}

ngx_uint_t
lb_cfg_resolve_route_idx(ngx_http_request_t *r)
{
    char norm[256];
    char key[280];

    normalize_path(&r->uri, norm, sizeof(norm));
    snprintf(key, sizeof(key), "%.*s %s", (int) r->method_name.len, r->method_name.data, norm);

    if (strcmp(key, "GET /health") == 0) {
        return 0;
    }
    if (strcmp(key, "GET /posts/:id") == 0) {
        return 1;
    }
    if (strcmp(key, "GET /feed") == 0) {
        return 2;
    }
    if (strcmp(key, "POST /posts") == 0) {
        return 3;
    }
    if (strcmp(key, "POST /posts/:id") == 0) {
        return 4;
    }
    return 5;
}