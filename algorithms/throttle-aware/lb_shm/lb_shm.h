#ifndef LB_SHM_H
#define LB_SHM_H

#include "lb_config.h"
#include "lb_json.h"
#include "lb_model.h"

#define LB_MAX_BACKENDS 16
#define LB_ROUTE_STREAK_SLOTS 6 /* 0..4: 5 known routes, 5: fallback/other */

typedef struct {
    ngx_shmtx_sh_t  lock;
    ngx_shmtx_t     mtx;
    lb_policy_cfg_t cfg;
    double          eff_max_predicted_cost_ms;
    ngx_uint_t      route_reject_streaks[LB_ROUTE_STREAK_SLOTS];
    ngx_uint_t      window_rejects;
    ngx_msec_t      last_thresh_eval_ms;
    ngx_msec_t      thresh_cooldown_until_ms;
    ngx_uint_t      num_backends;
    ngx_uint_t      rr_cursor;
    ngx_uint_t      rejected_total;
    ngx_uint_t      streak_backend;
    ngx_uint_t      streak_count;
    lb_backend_t    backends[LB_MAX_BACKENDS];
    ngx_uint_t      rr_window_active;
    ngx_uint_t      rr_fallback_pending;
} lb_shm_state_t;

ngx_int_t lb_shm_init_zone(ngx_shm_zone_t *shm_zone, void *data);
ngx_int_t lb_shm_register_peer(lb_shm_state_t *st, const u_char *name_data, size_t name_len,
                               ngx_log_t *log, ngx_uint_t *out_idx);
ngx_int_t lb_shm_find_peer(const lb_shm_state_t *st, const u_char *name_data, size_t name_len,
                           ngx_uint_t *out_idx);

#endif