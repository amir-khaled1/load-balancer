#include <ngx_config.h>
#include <ngx_core.h>
#include <ngx_http.h>
#include "lb_shm.h"

typedef struct {
    ngx_shm_zone_t *shm_zone;
    ngx_event_t     timer;
} lb_main_conf_t;

typedef struct {
    double     n;
    ngx_uint_t chosen_backend;
    ngx_uint_t has_chosen_backend;
    ngx_uint_t inflight_held;
    time_t     start_sec;
    ngx_msec_t start_msec;
} lb_req_ctx_t;

typedef struct {
    ngx_event_get_peer_pt   original_get_peer;
    ngx_event_free_peer_pt  original_free_peer;
    void                   *original_data;
    ngx_http_request_t     *r;
} lb_peer_data_t;

extern ngx_module_t ngx_http_baseline_lb_module;
static lb_shm_state_t *g_shm = NULL;

static lb_req_ctx_t *
lb_get_or_create_ctx(ngx_http_request_t *r, const lb_policy_cfg_t *cfg)
{
    lb_req_ctx_t *ctx = ngx_http_get_module_ctx(r, ngx_http_baseline_lb_module);

    if (!ctx) {
        ngx_time_t *tp = ngx_timeofday();
        ctx = ngx_pcalloc(r->pool, sizeof(lb_req_ctx_t));
        if (!ctx) {
            return NULL;
        }
        ctx->n = cfg ? lb_cfg_resolve_n(r, cfg) : 1.0;
        if (tp) {
            ctx->start_sec = tp->sec;
            ctx->start_msec = tp->msec;
        } else {
            ctx->start_sec = r->start_sec;
            ctx->start_msec = r->start_msec;
        }
        ngx_http_set_ctx(r, ctx, ngx_http_baseline_lb_module);
    }
    return ctx;
}

static void
lb_release_inflight_if_held(lb_req_ctx_t *ctx)
{
    lb_shm_state_t *st = g_shm;

    if (!st || !ctx || !ctx->inflight_held || ctx->chosen_backend >= st->num_backends) {
        return;
    }

    ngx_shmtx_lock(&st->mtx);
    if (ctx->inflight_held && ctx->chosen_backend < st->num_backends) {
        if (st->backends[ctx->chosen_backend].in_flight > 0) {
            st->backends[ctx->chosen_backend].in_flight--;
        }
        ctx->inflight_held = 0;
    }
    ngx_shmtx_unlock(&st->mtx);
}

static void
lb_record_done(ngx_uint_t b_idx, double n, double lat_ms, ngx_uint_t healthy, ngx_log_t *log)
{
    lb_shm_state_t *st = g_shm;
    lb_backend_t   *b;
    ngx_msec_t      now = (ngx_msec_t) ngx_current_msec;

    if (!st || b_idx >= st->num_backends) {
        return;
    }

    ngx_shmtx_lock(&st->mtx);
    b = &st->backends[b_idx];
    lb_model_push_sample(b, &st->cfg, n, lat_ms, healthy, now);
    if (b->window_reqs >= st->cfg.window_max_reqs ||
        (now - b->last_eval_ms) >= st->cfg.window_interval_ms)
    {
        lb_model_evaluate(b, &st->cfg, now, log, b_idx);
    }
    ngx_shmtx_unlock(&st->mtx);
}

static ngx_int_t
lb_access_handler(ngx_http_request_t *r)
{
    lb_shm_state_t *st = g_shm;
    lb_req_ctx_t   *ctx;
    ngx_uint_t      i, any_ready = 0;
    double          best_cost = 1e18, cost;

    if (!st || r->main != r) {
        return NGX_DECLINED;
    }

    ctx = lb_get_or_create_ctx(r, &st->cfg);
    if (!ctx) {
        return NGX_HTTP_INTERNAL_SERVER_ERROR;
    }

    ngx_shmtx_lock(&st->mtx);
    if (st->num_backends > 0 && st->cfg.max_predicted_cost_ms > 0.0) {
        for (i = 0; i < st->num_backends; i++) {
            const lb_backend_t *b = &st->backends[i];
            if (!b->healthy_peer) {
                continue;
            }
            if (b->cold_start_done || st->cfg.reject_during_cold_start) {
                any_ready = 1;
                cost = lb_model_effective_cost_ms(b, &st->cfg, ctx->n);
                if (cost < best_cost) {
                    best_cost = cost;
                }
            }
        }

        if (any_ready && best_cost > st->cfg.max_predicted_cost_ms) {
            ngx_uint_t status = st->cfg.reject_status_code
                                ? st->cfg.reject_status_code
                                : NGX_HTTP_TOO_MANY_REQUESTS;
            st->rejected_total++;
            if (st->cfg.telemetry_log) {
                ngx_log_error(NGX_LOG_WARN, r->connection->log, 0,
                              "lb_telemetry: rejected uri=%V n=%.2f best_cost_ms=%.2f threshold_ms=%.2f status=%ui total_rejected=%ui",
                              &r->uri, ctx->n, best_cost, st->cfg.max_predicted_cost_ms,
                              status, st->rejected_total);
            }
            ngx_shmtx_unlock(&st->mtx);
            return status;
        }
    }
    ngx_shmtx_unlock(&st->mtx);

    return NGX_DECLINED;
}

static ngx_int_t
lb_get_peer(ngx_peer_connection_t *pc, void *data)
{
    lb_peer_data_t *lpd = data;
    lb_shm_state_t *st = g_shm;
    lb_req_ctx_t   *ctx;
    ngx_int_t       rc;
    ngx_uint_t      idx = 0, i, found = 0;
    double          best_cost = 1e18, cost;

    ctx = lb_get_or_create_ctx(lpd->r, st ? &st->cfg : NULL);
    lb_release_inflight_if_held(ctx);

    if (st) {
        ngx_shmtx_lock(&st->mtx);
        for (i = 0; i < st->num_backends; i++) {
            const lb_backend_t *b = &st->backends[i];
            if (!b->healthy_peer) {
                continue;
            }
            if (b->cold_start_done && b->has_baseline) {
                cost = lb_model_effective_cost_ms(b, &st->cfg, ctx ? ctx->n : 1.0);
                if (!found || cost < best_cost) {
                    best_cost = cost;
                    idx = i;
                    found = 1;
                }
            }
        }

        if (found && ctx) {
            ctx->chosen_backend = idx;
            ctx->has_chosen_backend = 1;
            st->backends[idx].in_flight++;
            ctx->inflight_held = 1;
            if (st->cfg.telemetry_log) {
                ngx_log_error(NGX_LOG_NOTICE, lpd->r->connection->log, 0,
                              "lb_telemetry: route uri=%V n=%.2f -> backend[%ui] (%s) eff_cost_ms=%.2f in_flight=%ui",
                              &lpd->r->uri, ctx->n, idx, st->backends[idx].peer_id,
                              best_cost, st->backends[idx].in_flight);
            }
        } else if (st->num_backends > 0) {
            idx = st->rr_cursor % st->num_backends;
            st->rr_cursor = (st->rr_cursor + 1) % st->num_backends;
            if (ctx) {
                ctx->chosen_backend = idx;
                ctx->has_chosen_backend = 1;
                st->backends[idx].in_flight++;
                ctx->inflight_held = 1;
            }
        }
        ngx_shmtx_unlock(&st->mtx);
    }

    rc = lpd->original_get_peer(pc, lpd->original_data);
    if (rc == NGX_OK && st && pc->name && pc->name->data && pc->name->len > 0) {
        ngx_uint_t matched_idx;
        ngx_shmtx_lock(&st->mtx);
        if (ctx && ctx->inflight_held && ctx->chosen_backend < st->num_backends &&
            st->backends[ctx->chosen_backend].in_flight > 0)
        {
            st->backends[ctx->chosen_backend].in_flight--;
            ctx->inflight_held = 0;
        }
        if (lb_shm_register_peer(st, pc->name->data, pc->name->len,
                                 lpd->r->connection->log, &matched_idx) == NGX_OK)
        {
            st->backends[matched_idx].in_flight++;
            if (ctx) {
                ctx->chosen_backend = matched_idx;
                ctx->has_chosen_backend = 1;
                ctx->inflight_held = 1;
            }
        }
        ngx_shmtx_unlock(&st->mtx);
    }

    return rc;
}

static void
lb_free_peer(ngx_peer_connection_t *pc, void *data, ngx_uint_t state)
{
    lb_peer_data_t *lpd = data;
    lb_req_ctx_t   *ctx = ngx_http_get_module_ctx(lpd->r, ngx_http_baseline_lb_module);

    lb_release_inflight_if_held(ctx);
    lpd->original_free_peer(pc, lpd->original_data, state);
}

static ngx_int_t
lb_init_peer(ngx_http_request_t *r, ngx_http_upstream_srv_conf_t *us)
{
    lb_peer_data_t               *lpd;
    lb_shm_state_t               *st = g_shm;
    ngx_http_upstream_rr_peers_t *peers;
    ngx_http_upstream_rr_peer_t  *peer;

    if (st && us->peer.data) {
        peers = us->peer.data;
        ngx_shmtx_lock(&st->mtx);
        for (peer = peers->peer; peer; peer = peer->next) {
            if (peer->name.data && peer->name.len > 0) {
                (void) lb_shm_register_peer(st, peer->name.data, peer->name.len,
                                            r->connection->log, NULL);
            }
        }
        ngx_shmtx_unlock(&st->mtx);
    }

    if (ngx_http_upstream_init_round_robin_peer(r, us) != NGX_OK) {
        return NGX_ERROR;
    }

    lpd = ngx_pcalloc(r->pool, sizeof(lb_peer_data_t));
    if (!lpd) {
        return NGX_ERROR;
    }

    lpd->original_get_peer = r->upstream->peer.get;
    lpd->original_free_peer = r->upstream->peer.free;
    lpd->original_data = r->upstream->peer.data;
    lpd->r = r;

    r->upstream->peer.get = lb_get_peer;
    r->upstream->peer.free = lb_free_peer;
    r->upstream->peer.data = lpd;

    return NGX_OK;
}

static ngx_int_t
lb_upstream_init_main_conf_hook(ngx_conf_t *cf, ngx_http_upstream_srv_conf_t *us)
{
    if (us->peer.init_upstream) {
        return us->peer.init_upstream(cf, us);
    }
    return ngx_http_upstream_init_round_robin(cf, us);
}

static ngx_int_t
lb_log_handler(ngx_http_request_t *r)
{
    lb_shm_state_t *st = g_shm;
    lb_req_ctx_t   *ctx;
    ngx_time_t     *tp;
    time_t          s_sec;
    ngx_msec_t      s_msec;
    double          elapsed_ms;
    double          lat_ms;
    double          n;
    ngx_uint_t      healthy;
    ngx_uint_t      status;
    ngx_uint_t      b_idx = 0;

    if (!st || r->main != r) {
        return NGX_DECLINED;
    }

    ctx = ngx_http_get_module_ctx(r, ngx_http_baseline_lb_module);
    lb_release_inflight_if_held(ctx);

    tp = ngx_timeofday();
    s_sec = ctx ? ctx->start_sec : r->start_sec;
    s_msec = ctx ? ctx->start_msec : r->start_msec;

    if (tp) {
        elapsed_ms = ((double) (tp->sec - s_sec) * 1000.0)
                   + ((double) tp->msec - (double) s_msec);
    } else {
        elapsed_ms = (double) ((ngx_msec_t) ngx_current_msec
                     - ((ngx_msec_t) r->start_sec * 1000 + (ngx_msec_t) r->start_msec));
    }
    lat_ms = (elapsed_ms > 0.0) ? elapsed_ms : 0.0;

    n = ctx ? ctx->n : lb_cfg_resolve_n(r, &st->cfg);

    if (ctx && ctx->has_chosen_backend && ctx->chosen_backend < st->num_backends) {
        b_idx = ctx->chosen_backend;
    } else if (r->upstream && r->upstream->peer.name && r->upstream->peer.name->data) {
        ngx_uint_t found_idx = 0;
        ngx_shmtx_lock(&st->mtx);
        if (lb_shm_find_peer(st, r->upstream->peer.name->data, r->upstream->peer.name->len,
                             &found_idx) == NGX_OK)
        {
            b_idx = found_idx;
        }
        ngx_shmtx_unlock(&st->mtx);
    }

    status = r->headers_out.status
             ? r->headers_out.status
             : (r->err_status ? r->err_status : 200);
    healthy = (status < 500) ? 1 : 0;

    lb_record_done(b_idx, n, lat_ms, healthy, r->connection->log);
    return NGX_DECLINED;
}

static void
lb_on_timer(ngx_event_t *ev)
{
    lb_main_conf_t *mcf = ev->data;
    lb_shm_state_t *st = g_shm;
    ngx_msec_t      now = (ngx_msec_t) ngx_current_msec;
    ngx_uint_t      i;

    if (ngx_quit || ngx_terminate || ngx_exiting) {
        return;
    }

    if (st) {
        ngx_shmtx_lock(&st->mtx);
        for (i = 0; i < st->num_backends; i++) {
            if ((now - st->backends[i].last_eval_ms) >= st->cfg.window_interval_ms) {
                lb_model_evaluate(&st->backends[i], &st->cfg, now, ev->log, i);
            }
        }
        ngx_shmtx_unlock(&st->mtx);
    }
    ngx_add_timer(&mcf->timer, 1000);
}

static ngx_int_t
lb_post_conf(ngx_conf_t *cf)
{
    ngx_http_handler_pt           *h;
    ngx_http_core_main_conf_t     *cmcf;
    ngx_http_upstream_main_conf_t *umcf;
    ngx_http_upstream_srv_conf_t **uscfp;
    ngx_uint_t                     i;

    cmcf = ngx_http_conf_get_module_main_conf(cf, ngx_http_core_module);
    if (!cmcf) {
        return NGX_ERROR;
    }

    h = ngx_array_push(&cmcf->phases[NGX_HTTP_ACCESS_PHASE].handlers);
    if (!h) {
        return NGX_ERROR;
    }
    *h = lb_access_handler;

    h = ngx_array_push(&cmcf->phases[NGX_HTTP_LOG_PHASE].handlers);
    if (!h) {
        return NGX_ERROR;
    }
    *h = lb_log_handler;

    umcf = ngx_http_conf_get_module_main_conf(cf, ngx_http_upstream_module);
    if (umcf) {
        uscfp = umcf->upstreams.elts;
        for (i = 0; i < umcf->upstreams.nelts; i++) {
            if (!uscfp[i]->peer.init_upstream) {
                uscfp[i]->peer.init_upstream = lb_upstream_init_main_conf_hook;
            }
            uscfp[i]->peer.init = lb_init_peer;
        }
    }

    return NGX_OK;
}

static ngx_int_t
lb_init_worker(ngx_cycle_t *cycle)
{
    lb_main_conf_t *mcf = ngx_http_cycle_get_module_main_conf(cycle, ngx_http_baseline_lb_module);

    if (!mcf || !mcf->shm_zone) {
        return NGX_OK;
    }
    g_shm = mcf->shm_zone->data;

    if (ngx_process == NGX_PROCESS_WORKER || ngx_process == NGX_PROCESS_SINGLE) {
        mcf->timer.handler = lb_on_timer;
        mcf->timer.data = mcf;
        mcf->timer.log = cycle->log;
        ngx_add_timer(&mcf->timer, 1000);
    }
    return NGX_OK;
}

static void *
lb_create_main_conf(ngx_conf_t *cf)
{
    lb_main_conf_t *mcf = ngx_pcalloc(cf->pool, sizeof(lb_main_conf_t));
    ngx_str_t       name = ngx_string("baseline_lb_shm");

    if (!mcf) {
        return NULL;
    }
    mcf->shm_zone = ngx_shared_memory_add(cf, &name, 1024 * 1024, &ngx_http_baseline_lb_module);
    if (!mcf->shm_zone) {
        return NULL;
    }
    mcf->shm_zone->init = lb_shm_init_zone;
    return mcf;
}

static ngx_http_module_t lb_module_ctx = {
    NULL,
    lb_post_conf,
    lb_create_main_conf,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL
};

ngx_module_t ngx_http_baseline_lb_module = {
    NGX_MODULE_V1,
    &lb_module_ctx,
    NULL,
    NGX_HTTP_MODULE,
    NULL,
    NULL,
    lb_init_worker,
    NULL,
    NULL,
    NULL,
    NULL,
    NGX_MODULE_V1_PADDING
};