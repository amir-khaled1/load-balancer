#include "lb_shm.h"
#include <string.h>

ngx_int_t
lb_shm_init_zone(ngx_shm_zone_t *shm_zone, void *data)
{
    ngx_slab_pool_t *pool;
    lb_shm_state_t  *st;
    ngx_msec_t       now = (ngx_msec_t) ngx_current_msec;

    if (data) {
        shm_zone->data = data;
        return NGX_OK;
    }

    pool = (ngx_slab_pool_t *) shm_zone->shm.addr;
    st = ngx_slab_alloc(pool, sizeof(lb_shm_state_t));
    if (!st) {
        return NGX_ERROR;
    }

    ngx_memzero(st, sizeof(lb_shm_state_t));
    if (lb_json_load(&st->cfg, NULL) == NGX_ERROR) {
        return NGX_ERROR;
    }

#if (NGX_HAVE_ATOMIC_OPS)
    if (ngx_shmtx_create(&st->mtx, &st->lock, shm_zone->shm.name.data) != NGX_OK) {
        return NGX_ERROR;
    }
#endif

    double init_thresh = st->cfg.max_predicted_cost_ms;

    if (st->cfg.min_threshold_ms > 0.0 && init_thresh < st->cfg.min_threshold_ms) {
        init_thresh = st->cfg.min_threshold_ms;
    }
    if (st->cfg.max_threshold_ms > 0.0 && init_thresh > st->cfg.max_threshold_ms) {
        init_thresh = st->cfg.max_threshold_ms;
    }
    st->eff_max_predicted_cost_ms = init_thresh;

    ngx_memzero(st->route_reject_streaks, sizeof(st->route_reject_streaks));
    st->window_rejects = 0;
    st->last_thresh_eval_ms = now;
    st->thresh_cooldown_until_ms = 0;
    st->num_backends = 0;
    st->rr_cursor = 0;
    st->rejected_total = 0;

    shm_zone->data = st;
    return NGX_OK;
}

static ngx_int_t
peer_name_eq(const lb_backend_t *b, const u_char *name_data, size_t name_len)
{
    size_t b_len = strlen(b->peer_id);
    if (b_len != name_len) {
        return 0;
    }
    return strncmp(b->peer_id, (const char *) name_data, name_len) == 0;
}

ngx_int_t
lb_shm_find_peer(const lb_shm_state_t *st, const u_char *name_data, size_t name_len,
                 ngx_uint_t *out_idx)
{
    ngx_uint_t i;

    if (!st || !name_data || name_len == 0) {
        return NGX_DECLINED;
    }

    for (i = 0; i < st->num_backends; i++) {
        if (peer_name_eq(&st->backends[i], name_data, name_len)) {
            if (out_idx) {
                *out_idx = i;
            }
            return NGX_OK;
        }
    }
    return NGX_DECLINED;
}

ngx_int_t
lb_shm_register_peer(lb_shm_state_t *st, const u_char *name_data, size_t name_len,
                     ngx_log_t *log, ngx_uint_t *out_idx)
{
    ngx_uint_t   idx;
    size_t       copy_len;
    lb_backend_t *b;
    ngx_msec_t   now = (ngx_msec_t) ngx_current_msec;

    if (!st || !name_data || name_len == 0) {
        return NGX_ERROR;
    }

    if (lb_shm_find_peer(st, name_data, name_len, &idx) == NGX_OK) {
        if (out_idx) {
            *out_idx = idx;
        }
        return NGX_OK;
    }

    if (st->num_backends >= LB_MAX_BACKENDS) {
        return NGX_ERROR;
    }

    idx = st->num_backends;
    b = &st->backends[idx];
    ngx_memzero(b, sizeof(*b));

    copy_len = (name_len < sizeof(b->peer_id) - 1) ? name_len : (sizeof(b->peer_id) - 1);
    ngx_memcpy(b->peer_id, name_data, copy_len);
    b->peer_id[copy_len] = '\0';

    b->name.data = (u_char *) b->peer_id;
    b->name.len = copy_len;
    b->last_eval_ms = now;
    b->healthy_peer = 1;

    st->num_backends++;
    if (out_idx) {
        *out_idx = idx;
    }

    if (log && st->cfg.telemetry_log) {
        ngx_log_error(NGX_LOG_NOTICE, log, 0,
                      "lb_telemetry: registered backend[%ui] peer=%s",
                      idx, b->peer_id);
    }

    return NGX_OK;
}