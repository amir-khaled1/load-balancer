#include "lb_json.h"
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *
ws(const char *p)
{
    while (*p && isspace((unsigned char) *p)) p++;
    return p;
}

static const char *
read_str(const char *p, char *dst, size_t sz)
{
    size_t n = 0;
    p = ws(p);
    if (*p++ != '"') return NULL;

    while (*p && *p != '"') {
        if (*p == '\\' && p[1]) p++;
        if (n + 1 < sz) dst[n++] = *p;
        p++;
    }
    if (*p != '"') return NULL;
    dst[n] = '\0';
    return p + 1;
}

static const char *
read_num(const char *p, double *out)
{
    char *end = NULL;
    p = ws(p);
    *out = strtod(p, &end);
    return (end == p) ? NULL : end;
}

static const char *
skip_any(const char *p)
{
    int depth = 0, str = 0, esc = 0;
    p = ws(p);
    while (*p) {
        if (str) {
            if (esc) {
                esc = 0;
            } else if (*p == '\\') {
                esc = 1;
            } else if (*p == '"') {
                str = 0;
            }
        } else {
            if (*p == '"') {
                str = 1;
            } else if (*p == '{' || *p == '[') {
                depth++;
            } else if (*p == '}' || *p == ']') {
                if (depth == 0) return p;
                depth--;
            } else if (*p == ',' && depth == 0) {
                return p;
            }
        }
        p++;
    }
    return p;
}

static void
apply_param(lb_policy_cfg_t *cfg, const char *sec, const char *k, double v)
{
    if (!strcmp(sec, "cold_start")) {
        if (!strcmp(k, "min_healthy_samples")) cfg->min_healthy_samples = (ngx_uint_t) v;
        else if (!strcmp(k, "min_spread_coverage")) cfg->min_spread_cov = v;
        else if (!strcmp(k, "default_spread_coverage_when_zero_span")) cfg->zero_span_cov = v;
        else if (!strcmp(k, "min_alpha_ms")) cfg->min_alpha_ms = v;
        else if (!strcmp(k, "max_alpha_ms")) cfg->max_alpha_ms = v;
        else if (!strcmp(k, "min_beta_ms_per_unit")) cfg->min_beta = v;
        else if (!strcmp(k, "max_beta_ms_per_unit")) cfg->max_beta = v;
        else if (!strcmp(k, "reject_during_cold_start")) cfg->reject_during_cold_start = (v != 0.0) ? 1 : 0;
    } else if (!strcmp(sec, "window")) {
        if (!strcmp(k, "interval_seconds")) cfg->window_interval_ms = (ngx_msec_t) (v * 1000.0);
        else if (!strcmp(k, "max_requests")) cfg->window_max_reqs = (ngx_uint_t) v;
        else if (!strcmp(k, "ring_buffer_capacity")) cfg->ring_capacity = (ngx_uint_t) v;
    } else if (!strcmp(sec, "baseline_update")) {
        if (!strcmp(k, "nudge_factor_gamma")) cfg->nudge_gamma = v;
        else if (!strcmp(k, "min_samples_to_fit")) cfg->min_fit_samples = (ngx_uint_t) v;
    } else if (!strcmp(sec, "throttle") || !strcmp(sec, "throttling")) {
        if (!strcmp(k, "max_predicted_cost_ms")) cfg->max_predicted_cost_ms = v;
        else if (!strcmp(k, "min_threshold_ms")) cfg->min_threshold_ms = v;
        else if (!strcmp(k, "max_threshold_ms")) cfg->max_threshold_ms = v;
        else if (!strcmp(k, "reject_streak_limit")) cfg->reject_streak_limit = (v >= 0.0) ? (ngx_uint_t) v : 0;
        else if (!strcmp(k, "threshold_step_ms")) cfg->threshold_step_ms = (v > 0.0) ? v : 0.0;
        else if (!strcmp(k, "max_flight")) cfg->max_flight = (v >= 0.0) ? (ngx_uint_t) v : 0;
        else if (!strcmp(k, "min_flight")) cfg->min_flight = (v >= 0.0) ? (ngx_uint_t) v : 0;
        else if (!strcmp(k, "reject_status_code")) {
            ngx_uint_t code = (ngx_uint_t) v;
            if (code == NGX_HTTP_TOO_MANY_REQUESTS || code == NGX_HTTP_SERVICE_UNAVAILABLE) {
                cfg->reject_status_code = code;
            }
        } else if (!strcmp(k, "reject_during_cold_start")) {
            cfg->reject_during_cold_start = (v != 0.0) ? 1 : 0;
        } else if (!strcmp(k, "telemetry_log")) {
            cfg->telemetry_log = (v != 0.0) ? 1 : 0;
        } else if (!strcmp(k, "max_streak")) {
            cfg->max_streak = (v >= 0.0) ? (ngx_uint_t) v : 0;
        } else if (!strcmp(k, "rr_fallback_reject_share")) {
            if (v < 0.0) {
                cfg->rr_fallback_reject_share = 0.0;
            } else if (v > 1.0) {
                cfg->rr_fallback_reject_share = 1.0;
            } else {
                cfg->rr_fallback_reject_share = v;
            }
        }
    }
}

static const char *
read_bool(const char *p, double *out)
{
    p = ws(p);
    if (strncmp(p, "true", 4) == 0 && !isalnum((unsigned char) p[4]) && p[4] != '_') {
        *out = 1.0;
        return p + 4;
    }
    if (strncmp(p, "false", 5) == 0 && !isalnum((unsigned char) p[5]) && p[5] != '_') {
        *out = 0.0;
        return p + 5;
    }
    return NULL;
}

static const char *
parse_kv_object(lb_policy_cfg_t *cfg, const char *sec, const char *p)
{
    char   k[128];
    double v = 0.0;

    p = ws(p);
    if (*p++ != '{') return NULL;
    if (!sec) cfg->route_count = 0;

    while (*p) {
        p = ws(p);
        if (*p == '}') return p + 1;
        p = read_str(p, k, sizeof(k));
        if (!p || *(p = ws(p)) != ':') return NULL;
        p = ws(p + 1);

        if (*p == '{' || *p == '[' || *p == '"') {
            p = skip_any(p);
        } else {
            const char *bp = sec ? read_bool(p, &v) : NULL;
            if (bp) {
                p = bp;
                apply_param(cfg, sec, k, v);
            } else {
                p = read_num(p, &v);
                if (!p) {
                    fprintf(stderr, "lb_json_load: invalid value for key '%s' in section '%s'\n",
                            k, sec ? sec : "routes");
                    return NULL;
                }
                if (!sec) lb_cfg_set_route(cfg, k, v);
                else apply_param(cfg, sec, k, v);
            }
        }

        p = ws(p);
        if (*p == ',') p++;
        else if (*p == '}') return p + 1;
        else return NULL;
    }
    return NULL;
}

static char *
read_whole_file(const char *path)
{
    FILE  *fp = fopen(path, "rb");
    long   sz;
    char  *buf;
    size_t n;

    if (!fp) return NULL;
    if (fseek(fp, 0, SEEK_END) != 0 || (sz = ftell(fp)) <= 0 || sz > 1048576) {
        fclose(fp);
        return NULL;
    }
    rewind(fp);
    buf = malloc((size_t) sz + 1);
    if (!buf) {
        fclose(fp);
        return NULL;
    }
    n = fread(buf, 1, (size_t) sz, fp);
    fclose(fp);
    buf[n] = '\0';
    return buf;
}

ngx_int_t
lb_json_load(lb_policy_cfg_t *cfg, const char *path)
{
    char       *buf;
    const char *p;
    char        k[128];

    lb_cfg_set_defaults(cfg);
    if (!path || !path[0]) path = lb_cfg_path();

    buf = read_whole_file(path);
    if (!buf) return NGX_DECLINED;

    p = ws(buf);
    if (*p++ != '{') {
        fprintf(stderr, "lb_json_load: expected '{' at root of %s\n", path);
        free(buf);
        return NGX_ERROR;
    }

    while (*p) {
        p = ws(p);
        if (*p == '}') break;
        p = read_str(p, k, sizeof(k));
        if (!p || *(p = ws(p)) != ':') {
            fprintf(stderr, "lb_json_load: invalid key or missing ':' in %s\n", path);
            free(buf);
            return NGX_ERROR;
        }
        p = ws(p + 1);

        if (!strcmp(k, "routes")) p = parse_kv_object(cfg, NULL, p);
        else if (!strcmp(k, "default_route_n")) p = read_num(p, &cfg->default_n);
        else if (!strcmp(k, "max_predicted_cost_ms")) p = read_num(p, &cfg->max_predicted_cost_ms);
        else if (!strcmp(k, "cold_start") || !strcmp(k, "window") ||
                 !strcmp(k, "baseline_update") || !strcmp(k, "throttle") ||
                 !strcmp(k, "throttling"))
            p = parse_kv_object(cfg, k, p);
        else p = skip_any(p);

        if (!p) {
            fprintf(stderr, "lb_json_load: failed while parsing '%s' in %s\n", k, path);
            free(buf);
            return NGX_ERROR;
        }
        p = ws(p);
        if (*p == ',') p++;
        else if (*p == '}') break;
        else {
            fprintf(stderr, "lb_json_load: expected ',' or '}' after '%s' in %s\n", k, path);
            free(buf);
            return NGX_ERROR;
        }
    }

    free(buf);
    lb_cfg_recompute_bounds(cfg);
    return NGX_OK;
}